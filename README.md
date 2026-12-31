<div align="center">

<img src="app/assets/logo_brand.png" width="120" alt="简物 Tidy App 图标" />

# 简物 Tidy

> **万物至简，生活 Tidy**

</div>

家庭收纳管理应用：Flutter 客户端（简物）+ 自托管 NAS 后端。数据（数据库 + 图片 + 物品文档附件）全部存在你自己的 NAS/Docker 服务器上，手机端只保留可控上限的缩略图缓存，换机、卸载、多设备都不丢数据。

> **当前版本**：客户端 **v1.15.4**（`1.15.4+127`）· 服务端 **v1.15.4** / schema **v12**（26 张表）
> v1.13.6 起服务端与 APK 需同步升级（v1.13.1~v1.13.5 为纯客户端升级）；发版台账见 [docs/RELEASE_STATE.md](docs/RELEASE_STATE.md)。
> **v1.15.0 双端同步升级提示**：本版有数据库迁移（schema v11→v12），NAS 先 `sh deploy.sh upgrade` 自动迁移并备份 `tidy.db.pre-v12-*.bak`，再装新 APK；`min_client_version` 已升 `1.15.0`，旧 APK 连 v12 服务端会被引导升级（不硬拒）。
>
> **⚠️ v1.14.0 换签重要提示**：v1.14.0 起 APK 启用持久化正式 keystore 签名，与 v1.13.15 及更早版本的签名证书不同。**从 v1.13.15 或更早版本升级到首个正式签名版，必须卸载重装一次**（本机设置 / 模板 / 服务器地址会被清空），**升级前请务必在旧版「设置 → 备份与迁移」导出设置备份**，装好新包后再导入。此后同签名覆盖升级即可，无需再卸载。

**快速导航**：[功能特性](#功能特性) · [快速部署](#快速部署nas-一条命令) · [备份与恢复](#备份与恢复) · [图书查询](#图书查询isbn-扫码录入) · [手机 App 安装](#手机-app-安装) · [文档](#文档) · [项目结构](#项目结构) · [已完成里程碑](#已完成里程碑)

> 时间口径：**边界层格式规范化（v1.10.0 已做）**——时间点字段统一 UTC 语义、对外输出 ISO 8601 UTC `Z`，日历日期（购买/过期等）按 `YYYY-MM-DD` 墙上时间不做换算，展示层按本地时区；**服务端内部 naive UTC 改造（未做，评估存档）**。此处「未做」仅指内部字段改造，v1.13.0 已因家庭 AI 配额可信日界做过 schema v10→v11 迁移（新增 `house_ai_config.tz_offset_minutes`）。详见 [docs/TIMEZONE_ASSESSMENT.md](docs/TIMEZONE_ASSESSMENT.md) 第 5 节。

> 基于 [wxnan/NestBack](https://github.com/wxnan/NestBack)（AGPL-3.0）改造并品牌化为 **简物 Tidy**：复用其 Flutter UI 与业务逻辑，把"数据存手机本地（Drift/SQLite）"改造为"数据存自托管后端（FastAPI + SQLite + Docker）"。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 功能特性

### 收纳与日常

- 🏠 **房子 / 空间 / 物品三级收纳结构**：空间支持嵌套层级，删空间时物品自动进回收站
- 🔢 **数量原子增减**：服务端事务处理，多端并发不丢更新；数量减到 0 自动移入垃圾桶
- ♻️ **回收站 / 软删除**：删除先进回收站，物理删除时按引用计数清理图片文件
- 🏷️ **分类 / 标签 / 自定义属性**：属性可绑定分类，物品支持自定义属性键值
- 🔔 **通知提醒**：保质期、每日巡检汇总（过期/保修/低库存/可选家庭动态/可选借出到期）、借出到期（到期前 2 天 + 当天）、备份提醒，由手机本地通知触发

### 家庭协作与盘点

- 👨‍👩‍👧 **家庭共享协作**（v1.8.0+）：6 位邀请码 / 二维码加入（v1.13.12 起，兼容存量 4 位码），屋主 / 成员 / 查看三级角色，服务端二次裁决权限；家庭动态留痕 90 天 / 2000 条并支持一键撤销；成员自助退出、屋主转移（密码二次确认）、家庭内昵称自助修改
- 📋 **分工盘点 + 借出归还**（v1.11.0+）：对一个空间发起轻量盘点并分派给成员，扫码 / 手输短码 / 清单勾选三条确认路径逐件三态确认，进度与差异按分派快照计算；物品可借出给家人或外人（逐行归还 / 部分归还 / 外部代还），借出不改库存数量、不写数量流水，可用量服务端实时算，借出到期有本地提醒
- 🔄 **跨家庭转移**（多家庭场景）：空间整树（含物品）、单个物品、首页多选批量三种方式把东西搬到另一个家庭；特殊空间（待整理/垃圾桶/回收站）不参与转移

### 图片、打印与附件

- 📷 **图片三档存储**：原图（客户端压缩至约 1200px/质量 70 后上传）+ 1080px WebP 详情图 + 200px WebP 缩略图；手机列表页只用 ~15KB 缩略图，流量与缓存都可控；可选保留原图 EXIF（v1.9.1，默认关闭，详情/缩略图始终剥离；v1.13.14：透明图统一白底合成、动图仅首帧、WebP 不保留 EXIF，上传响应如实回报）
- 🖨️ **二维码标签与打印中心**：空间 / 物品 4 位短码 + 深链二维码，A4 / 60×50 / 50×30 / 自定义四档纸张自动排版分页
- 🗑️ **孤儿图片清理**（v1.9.7+）：全量懒加载预览 + 搜索筛选 + 真缩略图看大图，孤儿图分区与清理入口仅屋主可见
- 📎 **物品文档附件**（v1.12.0）：JPEG / PNG / WebP / PDF 原样直存（不压缩、不重编码、不剥 EXIF），自定义展示名、≤20MB、每件 ≤3 个；下载保留中文名
- 📦 **搬家箱**（v1.12.0）：空间标记搬家箱、自动生成 `BX-XXXX` 箱号、箱内清单、四档标签打印；取消标记保留箱号，跨家庭转移随箱保留
- 🔁 **周期维护 / 电池提醒**（v1.12.0）：四档周期 + 完成即重置 + 每日巡检汇总去重，动态属性存储不随详情保存丢失
- 🖨️ **58mm 热敏标签机直印**（v1.12.2 引入，v1.13.5 入口收起）：BLE 配对 + 自检标签 + ESC/POS `GS v 0` 自实现点阵编码，配对 MAC 仅存本机，A4 等四档与系统打印兜底不变。v1.13.5 将打印中心纸张档中的 58mm 平铺项与单张标签页直印按钮收起为默认折叠的「标签机直印（尚未真机验证）」入口，配对面板同步标注「尚未完成真机验证」「失败时请改用系统打印」（**尚未完成真机联调，BLE 实机稳定性未验证，入口保留**）

### 智能识别与录入

- 🤖 **AI 识图 / AI 助手**：「本机自填 Key / 家庭公用 Key（v1.9.0，存服务端不下发）」两级；**两者均未配置即未配置**（仓库不再内置任何厂商 Key，识图 / 聊天需自行填 Key）。识图编辑合并裁剪 / 旋转 / 移除。
  - **失败自动换源（v1.11.1）**：聊天 / 识图 / 订单截图抽取 / 书籍封面描述四个 AI 调用点在设置页按「聊天线路 / 识图线路」两组勾选（各含本机 + 家庭，默认双勾）+ 全局「失败自动换源」开关控制，失败时自动尝试下一候选（来源本机 / 家庭可见）。
  - **显式候选链（v1.11.2 / v1.11.4）**：聊天 / 识图各一张最多 3 项有序列表（每项 = 线路 + 模型纯下拉，可混合本机 / 家庭），按启用线路过滤、失效自动跳过补位、空链回退旧逻辑；入口徽章按候选链线路构成显示本机 / 家庭 / 混合；模型下拉改两行菜单项（友好名 ≤2 行 + 提供商 · modelId + 类型角标，完整模型名不再截断）。
  - **家庭 AI 日配额（v1.11.8，v1.13.0 语义加固）**：屋主可设上限，**v1.13.0 起按家庭可信时区归零、转发前原子预占计数（上游失败 / 解析失败自动扣回）**，超限 429 立即停、不换源。
- 📦 **商品扫码三级链**（v1.11.3+，v1.11.4 层级修订）：扫码查询按「主源 → 国内备源 → **国际源总开关** → OFF 国际四库（food / beauty / product / petfood）→ 可选 UPCitemdb 兜底（默认关）」自动降级，命中即停、不合并。
  - **国际源为真父开关（v1.11.4）**：总开关关闭时 OFF 四库与 UPCitemdb 均不发请求（撤销 v1.11.3 v9 的「UPC 与四库互不依赖」语义），总开关开启时两子项仍可各自独立开关；商品名旁显示来源角标（`本机·apizero` / `本机·OFF` / `本机·美妆` / `本机·日用品` / `本机·宠物` / `本机·UPCitemdb`）。
  - **缓存与诊断**：扫码结果按源组合缓存（30 天命中 / 7 天未命中 / 500 条 LRU）；扫码设置页拆「商品扫码 / 图书扫码」两独立页，商品侧另有**全链路诊断**（四级独立全跑、逐行结果、不受命中即停限制）；**纯客户端、APK 单发，无服务端升级、无数据库迁移**。
- 🔀 **商品扫码服务端双路**（v1.12.0）：本机线路优先，未命中/异常自动转服务器三级链代理；家庭公用扫码源 Key 只存服务端、成员免配 Key；另提供纯客户端只读清单快照（文本 / PDF）
- 🧾 **订单导入**（v1.7.15+）：截图 AI 提取 / CSV / Excel 通用列映射 / 批量预览确认，提取可取消、草稿离开有保护、解压与条目数有预算上限
- 📖 **图书免 Key 本机兜底**（v1.12.2）：主服务不可达时按「豆瓣 → OpenLibrary」在本机查 ISBN-13（10 秒预算、命中即停），不带任何 Key 或配置头、不覆盖主服务「查无」结论，两源失败仍可正常手填；设置页开关默认开、进备份

### 账号与数据

- 🌐 **多服务器地址档案**：内网 / 公网多地址独立凭证，下拉快速切换；登录 / 注册 / 邀请码加入失败整组回滚，不留 401 脏状态
- 📦 **一键导出 / 导入**：JSON 全量 + 图片与文档 zip（**v5 / 18 表**，含库存数量流水表；v4 / v3 / v2 / v1 历史备份仍可导入），导入支持 dry_run 预览与幂等去重；家庭公用 AI Key 与扫码源 Key 不进导出包
- 🔐 **登录鉴权**：JWT（30 天）+ bcrypt；首用户注册制——users 表为空时开放注册，之后凭家庭邀请码加入（家庭自用模型）

## 快速部署（NAS 一条命令）

**数据目录路径**：各系统 Docker 根路径不同，下文示例统一用群晖路径演示，**其余系统把 `/volume1` 换成下表对应前缀即可**：

| NAS 系统 | 数据目录示例 |
| --- | --- |
| 群晖 DSM | `/volume1/docker/tidy` |
| 飞牛 fnOS | `/vol1/1000/docker/tidy` |
| 威联通 QTS | `/share/Container/tidy`（Container Station 数据目录） |
| 裸 Docker / 其他 Linux | `/opt/tidy` 或任意绝对路径 |

更多系统差异（Docker 安装方式、路径细节）见 [docs/DEPLOY.md](docs/DEPLOY.md)。

```bash
docker run -d \
  --name tidy \
  --restart unless-stopped \
  -p 8630:8000 \
  -v /volume1/docker/tidy:/app/data \
  ghcr.io/skandy03/tidy:latest
```

- `-v` 请用**绝对路径**（不要 `./data`，compose 相对路径挂载点是宿主机 compose 文件目录，容易踩坑）
- 端口 `8630` 可自行修改冒号左侧
- 启动后 `docker logs -f tidy` 看到 `migrate` 字样即完成建库；`docker ps` 显示 `healthy` 即就绪
- 浏览器打开 `http://<NAS_IP>:8630/api/health` 返回 `{"status":"ok"}` 即部署成功

首个用户：安装 App → 设置页填 `http://<NAS_IP>:8630` → 注册（首个注册的用户即管理员）→ 登录使用。

### docker-compose

```yaml
services:
  tidy:
    image: ghcr.io/skandy03/tidy:latest
    container_name: tidy
    restart: unless-stopped
    ports:
      - "8630:8000"
    volumes:
      - /volume1/docker/tidy:/app/data   # 群晖示例；飞牛 /vol1/1000/docker/tidy、威联通 /share/Container/tidy（见上表），务必绝对路径
    # environment:
    #   SECRET_KEY: 自定义密钥（不填则首启自动生成并持久化到 /app/data/.secret_key）
```

注意：compose 文件**不要写 `version:`**（新版 compose 已废弃该字段并告警）。

### GHCR 镜像拉取说明

tidy 仓库已设为 Public。GHCR 包可见性**独立于仓库**单独设置，两种方式任选：

1. **包改公开（推荐，NAS 免登录）**：GitHub → 你的头像 → Packages → `tidy` → Package settings → Change visibility → Public，之后可匿名 `docker pull`
2. **登录拉取**：若包仍为 Private，GitHub → Settings → Developer settings → Personal access tokens（勾 `read:packages`）→ NAS 上 `docker login ghcr.io -u <GitHub用户名>` 后正常 pull

国内网络拉不动 ghcr 的备选：本地能拉的机器 `docker pull` 后 `docker save -o tidy.tar ghcr.io/skandy03/tidy:latest`，拷到 NAS `docker load -i tidy.tar`。

**`manifest unknown` 排查顺序**（2026-12-09 实战教训）：

1. 先确认不是本地网络：`curl -sS "https://ghcr.io/token?scope=repository:skandy03/tidy:pull" | head -c 60` 能返回 JSON 即链路通
2. 链路通但仍 `manifest unknown` → 大概率镜像仓库侧断链（如清理 job 误删多架构镜像的子 manifest），到 GitHub 仓库 **Actions → build-image** 看最近一次 run 是否全绿（流水线含清理后 `verify-pullable` 匿名拉取终验，全绿即镜像可拉）
3. run 红了 → 从触发该 run 的 commit 重新触发 build-image（workflow_dispatch）即可自愈

## 远程访问（安全建议）

**不要把 8630 端口直接暴露到公网**：JWT 走 HTTP 明文传输；登录与邀请码校验已有进程内失败限流，但公网明文仍须避免。推荐：

- **Tailscale**（最简单）：NAS 与手机都装 Tailscale，App 里服务器地址填 Tailscale IP（`http://100.x.x.x:8630`），全链路 WireGuard 加密，零配置证书
- 或 NAS 反向代理（Nginx Proxy Manager / 群晖反向代理）上 HTTPS 证书，App 地址填 `https://` 域名

## 备份与恢复

`/app/data`（宿主机数据目录挂载点）即全量数据：`tidy.db`（SQLite WAL）+ `images/`（原图）/ `medium/`（1080px）/ `thumbs/`（200px）三档图片 + `documents/`（物品文档附件）+ `booksvc/`（图书缓存）+ `.secret_key`。**拷贝整个目录 = 完整备份**（漏拷 `documents/` 会丢物品附件）。

- **一键备份脚本（推荐）**：仓库自带 `scripts/backup.sh`——停容器 → 打包 → 起容器 → 自动轮转只留最近 14 份，可挂 cron 每日自动备份。脚本不随镜像分发，需先拷到 NAS，详细步骤（含群晖/飞牛路径）见 [docs/DEPLOY.md 备份与恢复节](docs/DEPLOY.md#备份与恢复)。
- **手动一次性备份**：先 `docker stop tidy` 再打包（运行中直接拷 SQLite 有损坏风险；程序自身也会在每次迁移前自动生成 `.bak`，保留 3 份）：
  ```bash
  docker stop tidy && tar czf tidy-backup-$(date +%F).tar.gz /volume1/docker/tidy && docker start tidy  # 路径按你的 NAS 系统换前缀（见「快速部署」路径表）
  ```
- **恢复**：解压到原目录 → `docker start tidy`。迁移到新 NAS 只需目录 + 重新 `docker run`。

更细的备份/恢复操作见 [docs/DEPLOY.md](docs/DEPLOY.md)。

## 图书查询（ISBN 扫码录入）

App 扫到 ISBN-13 条码时自动通过主服务查询图书信息（书名/作者/出版社/封面/简介），**需已登录**，接口在 `/api/books/*`（JWT 鉴权）。

- 数据源：豆瓣 → ShowAPI → isbn.work → 聚合数据 → Google Books → OpenLibrary 依次合并，8 秒总预算；单飞去重 + SQLite 缓存（命中 30 天 / 未命中 24 小时）+ 每日配额（默认 300）
- 缓存与封面在 `/app/data/booksvc/`（随数据卷一起备份）
- 数据源 Key 可在 App「我的 → 扫码设置」里逐项填写（经 `X-Book-Config` 请求头下发，留空沿用服务端），或在服务端用环境变量配置：

| 环境变量 | 说明 |
| --- | --- |
| `BOOKSVC_SHOWAPI_APPID` / `BOOKSVC_SHOWAPI_SECRET` | ShowAPI 1626-1 |
| `BOOKSVC_ISBNWORK_KEY` | isbn.work |
| `BOOKSVC_JUHE_KEY` | 聚合数据 726 |
| `BOOKSVC_GOOGLE_KEY` | Google Books（无 Key 时该源自动跳过） |
| `BOOKSVC_DAILY_LIMIT` | 每日外网查询配额（默认 300）；App「扫码设置 → 每日查询上限」保存后按请求下发并覆盖此值 |
| `BOOKSVC_OFFLINE` | 置 `1` 强制离线（CI/内网调试用） |

> 每日上限口径：新版 App 恒在 `X-Book-Config` 里携带 `limit`（默认 300，可在 App 内改），因此改动 `BOOKSVC_DAILY_LIMIT` 环境变量只影响旧版 App 或未带配置头的请求；自用请直接在 App 里改。

> 从独立 booksvc（8631）升级：把旧 compose 里的 Key 搬到主服务环境变量即可；8631 容器用你本地尚存的旧 compose 文件 down 掉退役（该文件已从仓库移除），旧缓存不迁移（自动重建）。

> **v1.12.2 图书本机免 Key 兜底**：主服务不可达或解析失败时，App 在本机按「豆瓣 → OpenLibrary」查 ISBN-13（10 秒总预算、命中即停），只访问免 Key 公共源、不下发任何 Key；主服务明确「查无」不重复打外部源，两源失败维持手填提示。开关在「图书扫码设置 → 本机免 Key 兜底查书」（默认开，进设置备份）。详见 [docs/USER_GUIDE.md](docs/USER_GUIDE.md) §十。

## 手机 App 安装

本仓库 CI 负责门禁与构建：

- **日常使用（推荐）**：GitHub **Releases** 页直接下载最新版本的 APK（约 40MB，arm64，自用可直装），无需登录 GitHub
- **手动触发**：Actions → build-apk（`workflow_dispatch`）选 `release` 构建自用安装包（仅 arm64、不混淆），或选 `debug` 出试验包；Artifacts 需登录下载且仅保留 90 天
- **每次 push**：自动跑 pytest + `flutter analyze` + test 门禁，**不再出包**；试验包走手动 dispatch（2026-12-12 起的额度治理策略）

版本变更见根目录 [`CHANGELOG.md`](CHANGELOG.md) 及 GitHub Releases。发版时须显式 dispatch `build-apk`（`build_mode=release` + `release_tag`），才会从 `CHANGELOG.md` 提取该版本段落、上传 `tidy-vX.Y.Z-arm64.apk` 并刷新 Release 说明；tag push 只触发 `build-image` 更新 GHCR 镜像，不产出 APK。

> **当前 APK**：`tidy-v1.15.4-arm64.apk`；配套镜像 `ghcr.io/skandy03/tidy:1.15.4` 与 `:latest`（v1.15.4 含服务端小修——回收站保留期止血与 AI 上游 DNS fail-closed，**NAS 需 `sh deploy.sh upgrade` 拉新镜像并重启后再装新 APK**；schema 仍 v12 无迁移；与 v1.14.0~v1.15.3 同正式签名可直接覆盖升级；从 v1.13.15 及更早版本升级请先导出设置备份再卸载重装一次）。

## 文档

| 文档 | 内容 |
| --- | --- |
| [docs/USER_GUIDE.md](docs/USER_GUIDE.md) | 用户使用指南（AI 来源 / 退出家庭 / 屋主转移 / 孤儿图 / 多服务器等） |
| [docs/DEPLOY.md](docs/DEPLOY.md) | 部署详解（compose 坑、镜像拉取、Tailscale、备份恢复） |
| [docs/API.md](docs/API.md) | REST API 参考 |
| [docs/DATABASE.md](docs/DATABASE.md) | 数据库表结构与数据目录布局 |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 架构设计与改造决策 |
| [docs/FAMILY_SHARING.md](docs/FAMILY_SHARING.md) | 家庭共享协作使用指南（邀请加入/角色/动态撤销/FAQ） |
| [docs/RELEASE_STATE.md](docs/RELEASE_STATE.md) | 发版台账（tag / commit / CI run / APK 资产 / 注意点，按版本倒序） |
| [docs/TIMEZONE_ASSESSMENT.md](docs/TIMEZONE_ASSESSMENT.md) | 服务端时间字段治理评估（边界层治理已落地、内部改造评估存档） |
| [docs/redesign-vision.md](docs/redesign-vision.md) | 视觉规范终稿（色板 / 排版 / 间距圆角 / 组件视觉规则 / 深色反白块清单 / 色板豁免），UI 改动以本文件为准 |
| [docs/BARCODE_SOURCES.md](docs/BARCODE_SOURCES.md) | 商品条码查询数据源参考（apizero 等上游额度与参数） |
| [docs/AI_PROVIDERS.md](docs/AI_PROVIDERS.md) | 大模型 API 提供商与内置模型清单（9 家，不含任何厂商 Key） |

### 🖼️ UI 预览（v1.15.0 Golden 真实页出图）

首页 / 空间 / 录入 / 统计 / 我的五个一级入口的浅色与深色预览（390×844，**真实页面渲染的浅/深设计稿，非真机截图**；真机复拍见并行批）见 [docs/images/](docs/images/)：[首页浅色](docs/images/home_light.png) · [空间浅色](docs/images/space_light.png) · [录入浅色](docs/images/entry_light.png) · [统计浅色](docs/images/stats_light.png) · [我的浅色](docs/images/profile_light.png)（同名 `_dark.png` 为深色版）。

首页场景矩阵（v1.15.0 G19，各含浅/深）：[全 0 折叠](docs/images/scene_home_zero_light.png) · [无借出三格](docs/images/scene_home_noloan_light.png) · [价格模式](docs/images/scene_home_price_light.png) · [空态](docs/images/scene_home_empty_light.png)。

### 🤖 AI 部署助手提示词

把下面这段连同你的实际情况（NAS 型号/系统、是否装过 Docker）发给任意 AI，即可获得手把手部署引导：

```
我在家用 NAS 上自托管了一个叫 tidy 的家庭收纳应用，后端是单个 Docker 容器
（镜像 ghcr.io/skandy03/tidy:latest，多架构 amd64/arm64），
容器内监听 8000，数据全部存在容器 /app/data 目录（SQLite 库 tidy.db + images/medium/thumbs 三档图片目录 + documents 物品文档附件 + booksvc 图书缓存 + .secret_key），
推荐宿主端口映射 8630:8000，数据卷必须用绝对路径挂载到 /app/data。
首次启动自动建库并生成 SECRET_KEY 持久化到 /app/data/.secret_key（重启不掉登录）。
健康检查：GET /api/health 返回 {"status":"ok"}；docker ps 应显示 healthy。
手机 App 从 GitHub Releases 下载 APK 安装（Actions Artifacts 仅手动构建/试验包），App 内填服务器地址
（局域网 http://IP:8630 或 Tailscale IP），首用户注册制（第一个注册的用户即管理员）。
备份方式：优先用仓库 scripts/backup.sh（停容器→打包→起容器→轮转 14 份）；手动则停容器后打包整个数据目录；恢复即解压回原目录再启动。
请根据我的 NAS 系统给出完整部署步骤，并帮我检查数据卷路径、端口占用和远程访问方案。
```

### 客户端技术栈与本地构建

| 模块 | 选型 |
|:-----|:-----|
| 框架 | Flutter 3.50.2（与 CI pin 版本一致） |
| 状态管理 | Provider |
| 网络层 | 自研 API 客户端（`http`）+ 统一错误处理 |
| 图表 | FL Chart |
| 手势交互 | flutter_slidable |
| 扫码/二维码 | Mobile Scanner (ML Kit) / qr_flutter |
| 本地通知 | flutter_local_notifications + timezone |
| 图片 | image_picker / flutter_image_compress / cached_network_image |
| 导入导出 | csv + archive |

本地开发 `flutter run`；出自用 release 包 `flutter build apk --release --target-platform android-arm64`。依赖以 `app/pubspec.lock` 为准入库，构建用 `flutter pub get --enforce-lockfile`。

## 项目结构

```
tidy/
├── app/                     # Flutter 客户端（基于 NestBack 改造，REST API 数据源）
│   └── lib/pages/           # 页面按职责分节：item/detail_sections(8) / add/form_sections(6) /
│                            #   space/space_sections(5) / home/home_sections(7)，同库 part + mixin on State
├── server/                  # FastAPI + SQLAlchemy + SQLite 后端（schema v12，26 张表）
│   ├── app/
│   │   ├── main.py          #   应用入口（CORS / lifespan 迁移 / 路由注册）
│   │   ├── models / schemas / auth / deps / migrations / image_gc
│   │   ├── routers/         #   19 个路由模块（含 ai 家庭代理 / codes 短码 / books 图书 / stats 消耗 / maintenance GC / inventory 盘点 / loans 借出）
│   │   └── booksvc/         #   图书查询子系统（isbn 解析 / 多源 sources / 封面 / SQLite 缓存）
│   └── tests/               #   pytest 全链路测试（双时区门禁）
├── docs/                    #   USER_GUIDE / DEPLOY / API / DATABASE / ARCHITECTURE /
│                            #   FAMILY_SHARING / RELEASE_STATE / TIMEZONE_ASSESSMENT / redesign-vision
├── scripts/                 #   backup.sh 备份轮转 / deploy.sh 运维速查 / release.py 发版脚本
├── docker-entrypoint.sh     #   SECRET_KEY 首启生成 → exec uvicorn
├── Dockerfile               # python:3.12-slim，HEALTHCHECK，单 worker
├── docker-compose.yml
├── CHANGELOG.md             #   版本变更说明（发版硬同步）
└── .github/workflows/       # build-image（tag 触发，GHCR 多架构+冒烟+latest 提升）
                             # build-apk（push 门禁；release/debug 手动 dispatch 出包）
```

## Roadmap

### 已完成里程碑

只列功能级里程碑；每个版本的细节见 [`CHANGELOG.md`](CHANGELOG.md)，发版记录见 [docs/RELEASE_STATE.md](docs/RELEASE_STATE.md)。

- [x] 家庭共享协作（v1.8.0 起）：邀请码 / 二维码加入、三级角色服务端裁决、动态留痕与撤销；含成员自助退出、屋主转移、家庭内昵称（服务端含数据库 v6 迁移，服务端与 APK 需同步升级）
- [x] 三级收纳结构 + 短码扫码 + 打印中心：房子 / 空间 / 物品三级、空间嵌套层级；单张二维码标签与打印中心四档纸张排版；商品扫码三级链与多源回落（v1.11.3）
- [x] 服务端 AI 与家庭公用 Key（v1.9.0 起）：Key 存服务端不下发、家人免配 Key 可用 AI；多源自动换源与显式候选链（服务端 v7 迁移，服务端与 APK 需同步升级）
- [x] 图片三档存储与隐私（v1.9.1 起）：原图 WebP 重编码 / EXIF 默认剥离（可选保留）；孤儿图 GC 与屋主只读预览（v1.9.7）
- [x] 时间字段规范化（v1.10.0）：时间点统一 UTC 语义与 ISO 8601 `Z` 输出，日历日期按墙上时间；备份 v2 双读兼容，CI 双时区门禁
- [x] 分工盘点 + 借出归还（v1.11.0）：空间盘点分派与三态确认、借出逐行归还与到期提醒；服务端与 APK 需同步升级，schema v7→v8 自动迁移并备份
- [x] 文档附件 + 搬家箱 + 扫码双路 + 周期维护（v1.12.0）：原样直存附件、搬家箱号与标签、服务端扫码代理、纯客户端只读快照、周期维护提醒；服务端与 APK 需同步升级，schema v9→v10 自动迁移并备份
- [x] 家庭 AI 日配额本地日界（v1.12.1）：按客户端时区偏移自然日归零，服务端与 APK 双端升级、无迁移
- [x] 图书本机免 Key 兜底 + 58mm 热敏标签机直印（v1.12.2）：纯客户端，服务端零改动、schema 当时仍 v10，NAS 无需升级（58mm 热敏入口已于 v1.13.5 收起并标注未真机验证）
- [x] 服务端 AI 配额可信日界与写锁加固（v1.13.0）：配额按家庭可信时区归零、转发前原子预占与失败扣回、写事务串行化，schema v10→v11 自动迁移，服务端与 APK 需同步升级
- [x] 首个正式签名版 + 服务端 P0 安全闸（v1.14.0）：持久化正式 keystore 与 CI 固定签名、出站 HTTP 已验 IP 绑定防 SSRF/DNS Rebinding、邀请码原子占码与幂等请求体哈希、回收站不自动销账、主题层九类槽位收口与 Golden UI 预览批，schema 仍 v11
- [x] 纯客户端视觉体验专项：品牌母题与空态、打印标签角标与 20mm 校准、登录页品牌回位与 iOS 显示名统一、卡片密度双档、深色占位底与分类身份色再校、录入共享轴转场与 Hero、highContrast 与 1.3× Golden 14 张、空间顶部容器 chip 切换与完整位置路径（v1.15.3）：schema 仍 v12、`min_client_version` 仍 `1.15.0`，NAS 无需迁移
- [x] 安全可靠性收尾 + 视觉体验专项：回收站保留期止血与 AI 上游 DNS fail-closed（服务端小修）、真机反馈 8 项、外部评审 A2~A6/A8~A9、色板收尾与死表清理、启动屏深色补全、筛选 chip 水波纹与扫码触觉、FAB 留白 token、金额展示收口（v1.15.4）：schema 仍 v12、`min_client_version` 仍 `1.15.0`，**NAS 需拉新镜像重启**
- [x] 零迁移小修版：回滚 E-2 依赖 hash 锁与基础镜像 pin digest，回到 v1.15.0 浮动依赖模式；保留 E-8 结构化日志与真机 UI-1~8（v1.15.2）：schema 仍 v12、`min_client_version` 仍 `1.15.0`，NAS 无需迁移

- [x] 零迁移小修版：依赖 hash lock + 基础镜像 pin digest、结构化日志与请求 ID/安全事件留痕、真机 UI 八项（顶栏与全库 Dialog 主题钉色、设置搜索栏独立、录入图标统一、提醒标签收敛、服务器按钮一行、家庭动态概览置顶、待购清单模式语义显式）（v1.15.1）：schema 仍 v12、`min_client_version` 仍 `1.15.0`，NAS 无需迁移

- [x] 服务端可靠性收尾 + schema v12 迁移与体验专项（v1.15.0）：XLSX 预算前置 / 成员写锁 / AI 配额 fail-closed + 预占日扣回 / 标签同事务清洗；`deleted_at` / `quantity_logs.actor_id` / `house_memberships.is_default` / `items.price` 整数分 + `currency`（schema v11→v12 自动迁移并备份，服务端与 APK 必须同步升级）；客户端过期口径统一、离开保护、切档重载、升级引导、V1~V8 体验、真实页 Golden 18 张与品牌视觉专项

### 后续评估

- [ ] 服务端内部 naive UTC 改造（边界层 v1.10.0 已治理、内部改造暂缓）：用户可感知偏差已在 v1.8.4 显示侧修正；内部改 naive UTC 需双读过渡与迁移演练，评估存档见 [docs/TIMEZONE_ASSESSMENT.md](docs/TIMEZONE_ASSESSMENT.md)

## 许可证

[AGPL-3.0](LICENSE)（因客户端基于 AGPL-3.0 的 NestBack 修改）。自用不分发不触发开源义务；如分发或对外提供网络服务，需按 AGPL-3.0 开源。第三方组件声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
