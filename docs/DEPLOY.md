# tidy 部署指南

tidy 后端是单个 Docker 容器（镜像 `ghcr.io/skandy03/tidy:latest`，多架构 **amd64 + arm64**），数据全部落在挂载的数据卷里，无其他外部依赖。

## 前置条件

- 已安装 Docker 的 NAS / 服务器（群晖 Container Manager、威联通 Container Station、飞牛、裸 Docker 均可）。
- 确认 NAS CPU 架构：镜像提供 amd64 与 arm64 两个平台（`docker pull` 会自动匹配）。
- 一个用于存数据的宿主机目录。各系统常见 Docker 根路径（下文统一以群晖示例 `/volume1/docker/tidy` 演示，**其余系统把 `/volume1` 换成下表对应前缀即可**）：

  | NAS 系统 | 数据目录示例 |
  | --- | --- |
  | 群晖 DSM | `/volume1/docker/tidy` |
  | 飞牛 fnOS | `/vol1/1000/docker/tidy` |
  | 威联通 QTS | `/share/Container/tidy`（Container Station 数据目录） |
  | 裸 Docker / 其他 Linux | `/opt/tidy` 或任意绝对路径 |

## 一条命令部署（docker run）

```bash
docker run -d \
  --name tidy \
  --restart unless-stopped \
  -p 8630:8000 \
  -v /volume1/docker/tidy:/app/data \
  ghcr.io/skandy03/tidy:latest
```

要点：

- `-v` 必须用**绝对路径**，且挂载到容器内 **`/app/data`**（镜像内 `TIDY_DATA_DIR=/app/data`；`docker-compose.yml` 同样挂 `/app/data`）。不要挂到 `/data` 等其他路径，否则容器实际写在 `/app/data`（未挂载），数据不落盘。
- 端口 `8630:8000`：8630 是有意避开同机另一个应用（8620）的约定端口，冒号左侧可自行修改。
- `--restart unless-stopped`：NAS 重启后自动拉起。

启动验证：

```bash
docker logs -f tidy        # 看到 [migrate] 字样即建库完成
docker ps                  # STATUS 应显示 (healthy)
curl http://<NAS_IP>:8630/api/health   # 返回 {"status":"ok"}
```

容器内置 HEALTHCHECK：每 30s 访问一次 `/api/health`，超时 5s，启动宽限期 15s，失败 3 次标记 unhealthy。

## docker-compose 部署

```yaml
services:
  tidy:
    image: ghcr.io/skandy03/tidy:latest   # 本地构建时改为 build: .
    container_name: tidy
    restart: unless-stopped
    ports:
      - "8630:8000"
    environment:
      - TZ=Asia/Shanghai
      # SECRET_KEY 不用传：首启自动生成并持久化到数据卷 .secret_key
      - TIDY_DATA_DIR=/app/data
    volumes:
      - /volume1/docker/tidy:/app/data   # 生产用绝对路径！
```

注意点：

- **不要写 `version:`** 字段（新版 compose 已废弃并告警）。
- 卷路径写相对路径 `./data` 时，挂载点会落到 compose 文件所在目录的子目录，容易误以为数据丢了——务必用绝对路径。
- 可选环境变量：
  - `SECRET_KEY`：自定义 JWT 签名密钥（不填则首启自动生成 64 位 hex 并写入 `/app/data/.secret_key`，重启不失效）。
  - `TIDY_DATA_DIR`：容器内数据目录，默认 `/app/data`，一般不用改。
  - `TZ`：容器时区，默认 `Asia/Shanghai`。
  - `TIDY_GC_ENABLED`：孤儿图片定时清理开关，**默认关闭**（`false`）。设为 `true` 后每 `TIDY_GC_INTERVAL_HOURS` 小时扫一次，只删 24 小时以上无引用文件；建议开启前先做一次完整备份（见下方「备份与恢复」节）。App「我的 → 图片清理」可随时手动预览/执行，无需开定时。
  - `TIDY_GC_INTERVAL_HOURS`：定时间隔，默认 24（最小 1）。
  - `TIDY_GC_GRACE_HOURS`：文件宽限期，默认 24（最小 1）。
  - `TIDY_TRUST_PROXY` / `TIDY_TRUSTED_PROXIES`：**反代后面部署时必须配对**（v1.13.7）。`TIDY_TRUST_PROXY` 默认关闭（忽略 `X-Forwarded-For`，直接用连接 IP）；开启（`1/true/yes`）后仅信任 `TIDY_TRUSTED_PROXIES` 白名单（逗号分隔，默认 `127.0.0.1,::1`）内的代理传来的 `X-Forwarded-For`，从其右往左取首个不可信地址作为客户端 IP。未开反代/容器直连时保持默认，不要开启。
  - `TIDY_MAX_IMAGE_PIXELS`：上传图片解码像素上限，默认 `40000000`（40MP），超过返回 400（v1.13.7，防解压炸弹）。
  - `TIDY_DOCS_ENABLED`：`/docs` / `/redoc` / `/openapi.json` 开关，默认关闭（v1.13.8），仅显式设为 `1/true/yes` 时开放；公网部署请保持关闭。
  - v1.13.8 起服务端统一启用响应压缩 `GZipMiddleware(minimum_size=1024)`，反代层如已开启 gzip 可避免重复压缩。
  - `TIDY_CORS_ORIGINS`：浏览器跨域来源白名单（逗号分隔，如 `https://tidy.example.com`）；未配置时 `allow_origins=["*"]` 且 `allow_credentials=False`，配置后仅放行所列来源并开启 credentials。Flutter App 直连不是浏览器，无 CORS 预检，默认配置对 App 零影响。
  - `TIDY_ADMIN_USERNAMES`：实例管理员用户名白名单（逗号分隔，如 `alice,bob`），决定谁可以执行孤儿图 GC 与全局字典（分类/二级分类/标签/属性）写操作（v1.13.9）。**未配置时回退「注册时间最早且当前仍是任一家庭屋主」的用户**——单人自托管无需配置；多屋主/多家庭实例请显式配置，避免隐式权力落在非预期成员身上。启动日志会打印一行 `instance admin resolved: <用户名> (via env|fallback-earliest-owner)` 便于核对。特殊值 `*` 表示不校验管理员名单（仍需在任意家庭具备 editor+ 角色；仅限单用户/测试环境，公网部署请勿使用）。
  - `TIDY_AI_ALLOW_PRIVATE_NETWORK`：家庭 AI 上游地址 SSRF 闸的放行开关（v1.13.10 第 2 项），**默认关闭**——`base_url` 解析结果命中私网 / 回环 / 链路本地 / 保留地址一律拒绝（`400 接口地址不允许指向内网`）。**仅单机自托管本地 Ollama / LM Studio 等确需访问内网地址时才设 `1/true/yes/on`**；开启后 AI 请求可触达内网任意地址，公网或多租户部署请勿开启。
  - `AI_DAILY_QUOTA`：家庭 AI **每家庭每日**默认调用上限（全家共用一份配额），默认 100；0 = 不限。家庭可在 App 内单独覆盖（NULL 用此默认值、0 不限、>0 上限）。需 schema v9（v1.11.8+）；v1.13.0 起配额日界按家庭配置时区（`house_ai_config.tz_offset_minutes`，schema v11）计算，缺省跟随客户端请求偏移；转发前 `_reserve_quota` 原子预占、上游失败或解析失败 `_release_quota` 扣回，429 由预占 rowcount=0 触发。
  - `BOOKSVC_DATA_DIR`：图书查询缓存与封面目录，默认落在 `TIDY_DATA_DIR/booksvc`（即持久卷下的 `booksvc/`），一般不用改；独立部署才需要单独指定。
  - `BOOKSVC_OFFLINE`：离线模式开关，默认 `0`；设为 `1`/`true` 时只查本地缓存、不请求外部图书 API。
  - `BOOKSVC_DAILY_LIMIT`：图书查询每日上限，默认 300；0 = 不限。App 请求头（`X-Book-Config` 的 `limit`）只能**下调**——服务端取 `min(客户端值, 本变量)`（v1.13.11 第 13 项）；search / subject 同样计入该日配额，超限 `429`。
  - `TIDY_BARCODE_DAILY_LIMIT`：扫码代理（`POST /api/barcode/proxy`）每日上限，默认 **200**，非法/非正值回退默认（v1.13.11 第 13 项）；进程内按 UTC 自然日计数（单 worker 有效、重启清零），闸在打上游之前，超限 `429`。
  - `BOOKSVC_SHOWAPI_APPID` / `BOOKSVC_SHOWAPI_SECRET`：_showapi_ 图书 API 凭据（可选，不填则跳过该数据源）。
  - `BOOKSVC_ISBNWORK_KEY`：ISBNWork 数据源 Key（可选）。
  - `BOOKSVC_JUHE_KEY`：聚合数据图书 API Key（可选）。
  - `BOOKSVC_GOOGLE_KEY`：Google Books API Key（可选）。

> 上述 `BOOKSVC_*` 仅在使用图书查书功能时需要配置；不配也能正常用主服务（查书接口会返回无可用数据源）。家庭 AI 的 Key 在 App「家庭设置 → 家庭 AI」里配，不通过环境变量。

## 首次使用（注册首个用户）

1. 手机安装 App（GitHub Releases 页下载对应版本 APK，或 Actions → build-apk 工作流 → Artifacts 下载）。
2. App 设置页填服务器地址：局域网 `http://<NAS_IP>:8630`。
3. 注册账号：**首个注册的用户即管理员**。用户名 2~50 字符、密码至少 6 位。
4. 登录使用（JWT 有效期 30 天，过期后重新登录即可）。

**邀请码注册制规则（v6 起）**：`users` 表为空时可直接 `POST /api/auth/register` 注册首个账号（自动成为屋主）；此后新用户**必须凭家庭邀请码**走 `POST /api/auth/join` 注册，公开注册接口返回 403"系统已初始化"。已登录用户凭邀请码 `POST /api/houses/join` 加入家庭（body `{"invite_code"}`，邀请码自带家庭）。

> ⚠️ 不要通过「清空 users 表」来加账号——这会连带使 house_memberships / 邀请码 / AI 配置失去归属，且已发 JWT 的签名密钥仍在，易造成悬空数据。正确做法是在 App 内由屋主生成邀请码（「家庭管理 → 邀请成员」）。

## 远程访问（内网穿透/安全建议）

**不要把 8630 端口直接暴露到公网。** 原因：

- 服务端无 HTTPS，JWT 与密码以 HTTP 明文传输，公网链路可被窃听；
- 登录接口**已有**失败限流，但只是单进程内存计数（v1.13.6 按 IP、v1.13.7 增加账号维度：5 次失败锁 5 分钟，返回 `429` + `Retry-After: 300`；邀请码校验同样按 IP 锁定），重启即清零、多 worker 不共享——**不能当作公网防护**；
- CORS 默认仍为 `allow_origins=["*"]`（`allow_credentials=False`，v1.13.6 起不再与 credentials 同开），可用 `TIDY_CORS_ORIGINS` 收紧为来源白名单。

推荐两种方案：

1. **Tailscale（最简单，推荐）**：NAS 与手机都装 Tailscale 登录同一账号，App 里服务器地址填 Tailscale IP（`http://100.x.x.x:8630`）。全链路 WireGuard 加密、零配置证书、不改路由器。
2. **HTTPS 反向代理**：Nginx Proxy Manager / 群晖反向代理等挂上证书，App 地址填 `https://` 域名。注意反代需要支持 ≥20MB 的附件上传体（`client_max_body_size 25m` 及以上，并同步放宽反代请求体超时）。

> **v1.13.13 起客户端硬口径**：App 内置「公网禁明文」闸——`http://` 只允许局域网/本机地址（`10/8`、`172.16/12`、`192.168/16`、`127/8`、`169.254/16`、`100.64/10`、IPv6 `fc00::/7` / `fe80::/10` / `::1`，以及 `localhost` / `*.local`），公网域名或公网 IP 走 `http://` 会被客户端直接拒绝并提示「公网地址必须使用 HTTPS（仅局域网私网地址允许明文）」。**公网自托管必须走 HTTPS 反向代理**（即上文方案 2）；Tailscale 内网地址（`100.x.x.x`）不受影响。

## 备份与恢复

`/app/data`（即宿主机数据目录）就是全量数据：

```
tidy.db                  # SQLite 主库（WAL 模式，伴生 .db-wal/.db-shm）
tidy.db.pre-vN-*.bak     # 程序迁移前自动备份（保留最近 3 份）
.secret_key              # JWT 密钥（丢了则全员需重新登录）
images/ medium/ thumbs/  # 三档图片
documents/               # 物品文档附件（v1.12.0+ 原样直存）
booksvc/                 # 图书查询缓存与封面（v1.3.0+ 并入主服务）
```

> **⚠️ WAL 陷阱（v1.13.8）**：SQLite 开启 WAL 后，只拷 `tidy.db` 单文件会**静默丢掉**最近已提交但未 checkpoint 的数据；
> 必须整目录拷贝（含 `tidy.db-wal` / `tidy.db-shm`），或停机后先执行 `PRAGMA wal_checkpoint(TRUNCATE)` 再单文件拷贝。

**备份（推荐停容器后整体打包）**：

```bash
docker stop tidy
tar czf tidy-backup-$(date +%F).tar.gz /volume1/docker/tidy
docker start tidy
```

**一键备份脚本（推荐）**：嫌手敲麻烦可用仓库自带的 `scripts/backup.sh`——停容器 → 打包 → 起容器 → 自动轮转只留最近 14 份，可直接挂 cron。**脚本在仓库里、不随镜像分发，先把它拷到 NAS**（任选其一）：

```bash
# 方式一：NAS 能直连 GitHub 时直接下载（注意路径按你的 NAS 系统换前缀）
mkdir -p /volume1/docker/tidy-scripts
curl -fsSL https://raw.githubusercontent.com/skandy03/tidy/main/scripts/backup.sh \
  -o /volume1/docker/tidy-scripts/backup.sh

# 方式二：本机克隆仓库后 scp 上传
scp scripts/backup.sh user@NAS_IP:/volume1/docker/tidy-scripts/
```

使用与定时（保留份数第二个参数可调，默认 14）：

```bash
sh /volume1/docker/tidy-scripts/backup.sh /volume1/docker/tidy 14        # 手动跑一次
# cron（每天 03:30，路径与上面脚本实际放置位置一致即可）：
# 群晖：30 3 * * * sh /volume1/docker/tidy-scripts/backup.sh /volume1/docker/tidy 14
# 飞牛：30 3 * * * sh /vol1/1000/docker/tidy-scripts/backup.sh /vol1/1000/docker/tidy 14
```

备份文件落在数据目录同级 `tidy-backups/` 下（如 `/volume1/docker/tidy-backups/`），不会混进数据目录本身。群晖也可用「任务计划 → 计划的任务 → 用户定义的脚本」填上面 cron 行，效果等同。

运行中直接拷 SQLite 文件有损坏风险。若必须不停机热备，用 SQLite 在线备份 API（写入挂载卷，宿主可直接取回）：

```bash
docker exec tidy python -c "import sqlite3;s=sqlite3.connect('/app/data/tidy.db');d=sqlite3.connect('/app/data/tidy-hotbackup.db');s.backup(d);d.close();s.close()"
```

**验收**：执行后确认宿主数据目录里出现了 `tidy-hotbackup.db` 且大小与 `tidy.db` 相当——热备命令跑通与否以此文件为准，不要只看命令无报错。

**恢复**：解压回原目录 → `docker start tidy`。迁移到新 NAS = 拷贝整个目录 + 重新 `docker run`，无需任何额外步骤。

**自动备份说明**：程序在每次数据库版本迁移（schema 升级）前自动生成 `tidy.db.pre-v<N>-<时间戳>.bak`，自动保留最近 3 份。这是迁移兜底，**不能替代**你自己的定期备份（它只在迁移时产生，不含图片）。**v1.11.8 升级会从 schema v8 迁到 v9**（新增 `ai_daily_usage` 表、`house_ai_config.ai_daily_quota` 列），升级前自动留一份 `tidy.db.pre-v9-*.bak`；更早的 v1.11.0 升级曾从 v7 迁到 v8（新增盘点 / 借出 6 张表、`items.tracking_mode`）。v1.12.0 升级会从 schema v9 迁到 v10（新增 `item_documents` / `house_barcode_config` 两表、`spaces.is_box/box_no` 两列），升级前自动留 `tidy.db.pre-v10-*.bak`。v1.13.0 升级会从 schema v10 迁到 v11（`house_ai_config.tz_offset_minutes` 列），升级前自动留 `tidy.db.pre-v11-*.bak`。**v1.15.0 升级会从 schema v11 迁到 v12**（`items.deleted_at` / `quantity_logs.actor_id` / `house_memberships.is_default` / `items.price` 整数分 + `currency` 四项，各独立幂等），升级前自动留 `tidy.db.pre-v12-*.bak`；**本版必须 NAS 与 APK 同步升级**。**`documents/` 目录随 `/app/data` 卷一起备份**（附件原样直存，不重编码）；`/api/export` 备份包为 **v5**（`TABLES` 18 张含 `item_documents` 与 `quantity_logs`、zip 含 `documents/` 与三档派生图、解压预算 800MB / 12000 条），**v1 / v2 / v3 / v4 旧备份仍长期可导入**；`house_ai_config` 与 `house_barcode_config` 含 Key，均不进导出包。商品扫码服务端双路代理需要容器出口可达国内扫码源与 Open Food Facts / UPCitemdb（无法出网时客户端仍可走本机线路）。

## 镜像更新

```bash
docker pull ghcr.io/skandy03/tidy:latest
docker rm -f tidy
# 然后用原来的 docker run / docker compose up -d 重建容器
docker compose up -d   # compose 用户
```

数据在卷里，删容器不丢数据。新版本若包含数据库结构变更，启动日志会看到 `[migrate]` 记录（迁移前自动 .bak）。

**镜像版本 tag（S0-B2 起）**：正式发版的镜像除 `latest` 外还带**真实版本 tag（不带 `v`，如 `ghcr.io/skandy03/tidy:1.13.5`）**，可按需回退到指定版本——`docker pull ghcr.io/skandy03/tidy:1.13.0` 后改 compose 的 `image:` 指向该 tag 即可。旧版全部是 `0.1.0`、`latest` 互相覆盖，无法精准回滚；新机制修掉了这一点。tag-first 流水线：先推版本 tag → 真容器冒烟通过后才把同一 manifest 提升为 `latest`；手动 dispatch 触发的构建仍用 `main.py` 的 `version` 兜底。

### GHCR 镜像拉取说明

tidy 仓库已设为 Public；GHCR 包可见性**独立于仓库**单独设置，包仍为 Private 时匿名拉取会 403。两种解法任选：

1. **包改公开（推荐，NAS 免登录）**：GitHub → 个人头像 → Packages → `tidy` → Package settings → Change visibility → Public，之后可匿名 `docker pull`。
2. **登录拉取**：若包仍为 Private，GitHub → Settings → Developer settings → Personal access tokens（勾选 `read:packages`）→ NAS 上：

   ```bash
   docker login ghcr.io -u <GitHub用户名>
   # 密码输入 PAT
   docker pull ghcr.io/skandy03/tidy:latest
   ```

国内网络拉不动 ghcr 的备选见下方「镜像拉不动时」节。

## 镜像拉不动时（离线兜底）

国内网络直连 ghcr.io 经常超时/403，按顺序试：

1. **代理拉取**：能科学上网的机器 `docker pull ghcr.io/skandy03/tidy:latest`；
2. **离线导入**：该机器导出镜像拷到 NAS 加载：

   ```bash
   # 能拉的机器上
   docker pull ghcr.io/skandy03/tidy:latest
   docker save -o tidy.tar ghcr.io/skandy03/tidy:latest
   # 拷 tidy.tar 到 NAS 后
   docker load -i /tmp/tidy.tar
   docker compose up -d   # 或原 docker run 命令重建
   ```

3. **版本回退**：GHCR 保留历史 tag（如 `ghcr.io/skandy03/tidy:1.13.0`，**不带 `v`**），latest 出问题时可 pin 到上一个可用版本。

## 常用运维速查（scripts/deploy.sh）

```bash
sh scripts/deploy.sh status    # 容器状态 + 健康自检结果 + 数据目录占用
sh scripts/deploy.sh logs      # 跟踪日志
sh scripts/deploy.sh restart   # 重启
sh scripts/deploy.sh upgrade   # 升级：先备份 → 拉新 → 重建 → 等 healthy，失败自动回滚
```

**upgrade 安全网（S0-B3 起）**：执行顺序为 ① 调 `backup.sh` 备份数据目录（失败即中止、镜像不动）→ ② `docker pull` 新镜像 → ③ compose 重建 → ④ 轮询 healthy 最多 120s；**未达 healthy 自动把 latest 标回旧镜像并重建**，`docker logs` 留痕。`backup.sh` 另加 EXIT trap：tar 中途失败也会把停下的容器起回来，不会卡在 stopped。

> **⚠️ v1.8.0+ 客户端强前置**：家庭共享版本（v1.8.0 起）要求服务端数据库 schema v6。
> 服务端升级由本命令自动完成（迁移前自动备份 `tidy.db.pre-v<N>-*.bak`）；
> **新 APK 必须与服务端同时升级**——旧服务端（≤v5）配新 APK 时成员管理、邀请加入、
> 家庭动态等接口不可用。先 `upgrade` 服务端，再更新手机 APK。

> **⚠️ v1.9.0+ / schema v7 前置**：家庭 AI（Key 存服务端）与服务端头像需 schema v7（`users.avatar_file` + `house_ai_config`）。旧库升级自动跑 v5→v7 迁移并备份；**S0-B1 起头像文件已计入 GC 引用集，升级后不会被清理**。

> **⚠️ v1.9.7+ 服务端端点**：「我的 → 图片清理」的孤儿图全量预览与屋主只读图片端点由 v1.9.7 服务端提供（无 schema 变更）。旧服务端配新 APK 时该页会缺少屋主端点；跨版本升级（如从 v1.9.6 直接到 v1.9.12）请先执行 `sh deploy.sh upgrade`。

> **⚠️ v1.11.0+ / schema v8 前置**：家庭协作增强批（分工盘点 + 借出归还）需 schema v8（新增 6 张表：`inventory_sessions` / `inventory_assignments` / `inventory_checks` / `item_loans` / `loan_lines` / `loan_events`，`items` 加 `tracking_mode`）。旧库升级自动跑 v7→v8 迁移并**备份 `tidy.db.pre-v8-*.bak`**；**APK 与服务端必须同时升级**——旧服务端（≤v7）配新 APK 时盘点 / 借出接口不可用。

> **⚠️ v1.11.8+ / schema v9 前置**：家庭 AI 日配额需 schema v9（新增 `ai_daily_usage` 表、`house_ai_config.ai_daily_quota` 列）。旧库升级自动跑 v8→v9 迁移并**备份 `tidy.db.pre-v9-*.bak`**（保留最近 3 份，无需手工处理）；**APK 与服务端必须同时升级**——旧服务端（≤v8）配新 APK 时家庭 AI 配额与盘点 / 删除写锁修复不生效（接口仍兼容，但新功能不可用）。

> **⚠️ v1.12.0+ / schema v10 前置**：文档附件 / 搬家箱 / 家庭公用扫码源需 schema v10（新增 `item_documents` / `house_barcode_config` 两表、`spaces.is_box/box_no` 两列），旧库升级自动跑 v9→v10 迁移并**备份 `tidy.db.pre-v10-*.bak`**；**APK 与服务端需同时升级**——旧服务端（≤v9）配新 APK 时上述新功能接口不可用（附件区静默隐藏、扫码自动回落本机线路），旧 App（v1.11.9）配新服务端时旧版全字段 PUT 不清搬家箱标记。

> **v1.13.13 ~ v1.14.1 升级注意**：v1.13.13 补 CAS 写端点与动态审计（`409` 冲突口径、回收站只读闸）；v1.13.14 补统计全量、CSV 编码嗅探与 SharedPreferences 三作用域；v1.13.15 补 `extend_loan` 空值防御与统计排除回收站/垃圾桶；v1.14.0 起启用正式持久化 keystore 签名并新增服务端 P0 出站安全闸、邀请码原子占码、幂等 `body_hash`、回收站不自动销账（从 ≤v1.13.15 升级到 v1.14.0 需先导出设置备份再卸载重装一次，注意设置备份含明文 Key）；v1.14.1 补 `net_guard.py` fail-closed，与 v1.14.0 同签名可直接覆盖。五版均无数据库迁移（schema 仍 v11），但 **服务端与 APK 需同步升级**，NAS 依次 pull 对应镜像并重启。
> **当前版本 v1.15.0**：大版本「服务端安全可靠性收尾 + schema v12 迁移四项 + 客户端状态与视觉体验专项 + 品牌视觉 + 工程债转正」（XLSX 预算前置 / 成员写锁 / AI 配额 fail-closed + 预占日 / 标签同事务清洗；`items.deleted_at` / `quantity_logs.actor_id` / `house_memberships.is_default` / `items.price` 整数分；过期口径统一 / 离开保护 / 切档重载 / 升级引导 / 搜索历史 / V1~V8 / R17~R24 / P1-3 / Golden 18 张 / 品牌色板与自适应图标）。**本版有数据库迁移（schema v11→v12），NAS 与 APK 必须同步升级**：先 `sh deploy.sh upgrade`（自动迁移并备份 `tidy.db.pre-v12-*.bak`）并 pull `ghcr.io/skandy03/tidy:1.15.0`，再装新 APK；`min_client_version` 升 `1.15.0`，旧 APK 会被引导升级（不硬拒）。v1.14.0 起同正式签名，v1.14.3 → v1.15.0 可直接覆盖升级；从 v1.13.15 及更早版本升级仍需先导出设置备份再卸载重装一次。
> **历史版本 v1.13.12**：邀请码加长至 6 位并消除存在性预言机（四种失败统一文案 + IP/账号双维限速）、AI 配额预占前移与只读角色闸、图书封面下载守卫（5MB / 仅 https / 逐跳校验 / 魔数）、通知创建限流与家庭动态价格对 viewer 脱敏、物品/空间/家庭级 404 文案统一、契约清理与文档口径（三类 type 白名单），**服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11）**，部署镜像用 `ghcr.io/skandy03/tidy:1.13.12`。
> **正式 NAS 部署推荐固定版本 tag**（如 `ghcr.io/skandy03/tidy:1.15.0`，客户端当前 v1.15.0 **需同步升级服务端**），`:latest` 作为可选升级方式；固定 tag 可避免自动跟随镜像变化，且支持随时回退到已知可用版本。
> **历史版本 v1.13.11**：借出/数量语义与幂等收口（数量与借还幂等键、PUT 改数量借出下限闸、删空间/删家庭级联收口）、导入语义收口、用户名归一化、成员生命周期与审计、AI 配额时区钳制、客户端登出隔离与提醒对账、无障碍补全、扫码与图书资损收口（`TIDY_BARCODE_DAILY_LIMIT` / `BOOKSVC_DAILY_LIMIT` 下调口径），服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11，`idempotency_keys` 由 `create_all` 首启自动补建），部署镜像用 `ghcr.io/skandy03/tidy:1.13.11`。
> **历史版本 v1.13.10**：图片三档归属闸、AI 上游内网闸（`TIDY_AI_ALLOW_PRIVATE_NETWORK` 默认关闭）、特殊空间借出闸、减库存借出下限、跨家庭移动闸、写事务入口统一、附件落盘失败补偿、改密限速、`due_date` 真实日期校验、分类批量修复端点，服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11），部署镜像用 `ghcr.io/skandy03/tidy:1.13.10`。
> **历史版本 v1.13.9**：导入跨引用归属闸（含 T450/T438/T439 归属新变体）与实例管理员闸（`TIDY_ADMIN_USERNAMES` 优先、未配置回退最早注册屋主，且须 editor+）、`damaged` 归还同事务核销、异常映射细分（只读优先 503 + 409/503 warning 日志 + 配额 Retry-After 分型）、AI models 白名单补 `type`、`bind` 允许空列表、booksvc 负缓存修复、备份页零家庭恢复入口、每日汇总按时区版本号重排、CSV 公式转义、图片/文档字节路由可缓存与客户端 401 闩锁补全，**服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11）**，部署镜像用 `ghcr.io/skandy03/tidy:1.13.9`。
> **历史版本 v1.13.8**：v1.13.7 普通编辑 CAS 回归止血与二级分类 PUT 改名、越权链与提权链收口（H-1~H-5）、`ItemIn` 字段闸与 AI proxy 资损闸、分类名校验与附件 EXIF/nosniff、错误契约（422 剥 input、429 Retry-After、锁库 409/只读目录 503）与迁移事务/高版本库拒绝、备份恢复链 v5（含流水与派生图、WAL 整目录备份警示）、GZip 与 `/api/health` 版本契约、`/docs` 默认关闭、价格卡同步读缓存与 `lost` 归还库存核销，**服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11）**，部署镜像用 `ghcr.io/skandy03/tidy:1.13.8`。
> **历史版本 v1.13.7**：可信代理 IP 识别（`TIDY_TRUST_PROXY` / `TIDY_TRUSTED_PROXIES`）、账号维度登录限流与三入口密码策略统一、删家庭级联清理附件、图片/附件上传安全加固（40MP 像素上限、`.tmp` 原子发布、PDF 强制下载）、跨家庭空间转移借单/盘点边界、盘点裁决统一与批量查询、借还通知精确清理与延期提醒同步、客户端 CAS 冲突提示与家庭切换代次保护，服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11），部署镜像用 `ghcr.io/skandy03/tidy:1.13.7`。
> **历史版本 v1.13.6**：登录失败限流与 CORS 白名单（`TIDY_CORS_ORIGINS`）、自助改密与撤销全部会话、家庭动态 owner-only 删除、AI 429 结构化头（`X-Tidy-Rate-Reason: quota`），服务端与 APK 需同步升级；无数据库迁移（schema 仍 v11），部署镜像用 `ghcr.io/skandy03/tidy:1.13.6`。v1.13.1~v1.13.5 为纯客户端版，服务端仍 v1.13.0 / schema v11，可单独更新 APK。
> **历史版本 v1.13.0**：家庭 AI 配额可信日界时区（schema v11）+ 服务端并发 / 限流语义与 CI 注入修复 + 客户端安全与健壮性收尾，**服务端与 APK 需同时升级到 v1.13.0+，含 schema v10→v11 数据库迁移（旧库自动备份 `tidy.db.pre-v11-*.bak` 后迁移，无需手工处理）**；部署镜像用 `ghcr.io/skandy03/tidy:1.13.0`。备份仍为 v4（含 `documents/` 附件），v1 / v2 / v3 旧备份长期可导入；反代请放宽 `client_max_body_size 25m`。时间口径详见 [TIMEZONE_ASSESSMENT.md](TIMEZONE_ASSESSMENT.md) 第 5 节。更早版本升级路径见 [RELEASE_STATE.md](RELEASE_STATE.md)。
> **历史版本 v1.12.0**：文档附件（原样直存 / 自定义名 / 20MB / 每件 3 个）+ 搬家箱（标记 / 箱号 / 标签 / 整树转移保留）+ 商品扫码服务端双路 + 纯客户端只读快照 + 周期维护，**服务端与 APK 需同时升级到 v1.12.0+，含 schema v9→v10 数据库迁移（旧库自动备份 `tidy.db.pre-v10-*.bak` 后迁移，无需手工处理）**；部署镜像用 `ghcr.io/skandy03/tidy:1.12.0`。备份升 v4（含 `documents/` 附件），v1 / v2 / v3 旧备份长期可导入；反代请放宽 `client_max_body_size 25m`。时间口径详见 [TIMEZONE_ASSESSMENT.md](TIMEZONE_ASSESSMENT.md) 第 5 节。更早版本升级路径见 [RELEASE_STATE.md](RELEASE_STATE.md)。

> **历史版本 v1.11.8**：家庭 AI 日配额 + 盘点 / 删除写锁补强 + 延期下限时区化 + 客户端体验与视觉收尾，**服务端与 APK 需同时升级到 v1.11.8+，含 schema v8→v9 数据库迁移（旧库自动备份 `tidy.db.pre-v9-*.bak` 后迁移，无需手工处理）**；部署镜像用 `ghcr.io/skandy03/tidy:1.11.8`。旧 App（≥v1.8.4）仍可读取新服务端既有功能；备份升 v3（含盘点 / 借出 6 表），v1 / v2 旧备份长期可导入。时间口径详见 [TIMEZONE_ASSESSMENT.md](TIMEZONE_ASSESSMENT.md) 第 5 节。更早版本升级路径见 [RELEASE_STATE.md](RELEASE_STATE.md)。

## AI 部署助手提示词

把下面整段复制给任意 AI（Claude/ChatGPT 等），它即可引导你完成部署或排障：

```
你是家庭自托管应用「Tidy（简物）」的部署助手。该应用是 Flutter App + FastAPI 服务端 +
SQLite（/app/data 数据目录，含 tidy.db、三档图片目录与 booksvc 图书缓存），镜像 ghcr.io/skandy03/tidy:latest，
容器端口 8000，宿主建议映射 8630。完整文档见仓库 docs/DEPLOY.md。
请按以下规则协助：
1. 部署优先用 docker compose（仓库根有 docker-compose.yml，含 healthcheck），
   数据目录必须用绝对路径挂载到 /app/data（群晖 /volume1/... 威联通 /share/... 飞牛 /vol1/...）；
2. 首个用户通过 App 内「注册首个用户」流程创建，SECRET_KEY 无需手动设置（首启自动生成到
   /app/data/.secret_key，丢了这个文件全员需重新登录）；
3. 排障顺序：docker logs → 检查 /api/health（python urllib 自检，镜像无 curl）→
   检查数据目录权限与磁盘空间；
4. 备份用 scripts/backup.sh（停容器打包轮转 14 份），不停机热备用 SQLite backup API；
5. 镜像拉不动按 DEPLOY.md「镜像拉不动时」节处理（save/load 离线导入）。
用户的环境信息我会补充：NAS 型号、数据目录路径、当前报错。
```

## 常见问题排查

| 现象 | 排查 |
| --- | --- |
| `docker ps` 显示 unhealthy | `docker logs tidy` 看异常；确认 `/api/health` 能通 |
| App 连不上 | 确认地址含端口、手机与 NAS 同网段（或 Tailscale 已连）；`curl http://<NAS_IP>:8630/api/health` 验证 |
| 注册返回 403 | 已有用户（首用户注册制），属预期行为 |
| 重启后全员被踢下线 | `.secret_key` 丢失或 `SECRET_KEY` 环境变量变了；检查数据卷挂载是否正确 |
| 图片上传 413 | 超过 10MB 上限；经反代时还需调反代的请求体限制 |
