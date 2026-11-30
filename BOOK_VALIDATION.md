# 简物 Book — 扫码查书验证版

本文件只存在于 `feature/booksvc-app` 分支，说明这个独立验证版 App 的安装、配置、使用边界与将来合并回 `main` 的接缝。主仓库 README 描述的是正式版（简物），两者请勿混用。

## 这是什么

一个与现装正式版**并存安装**的验证版 App，专门验证 ISBN 扫码录入图书的链路。

| 项 | 正式版（main） | 本验证版 |
| --- | --- | --- |
| 包名 | `com.tidy.app` | `com.tidy.app.book` |
| 名称 | 简物 | 简物 Book |
| 版本 | 1.2.7+23 | 1.2.8+24（CI `--build-name 1.2.8 --build-number 24`） |
| 查书服务 | 无 | 需单独配置 `bookSvcUrl`（默认空） |
| 数据 | 各自独立（不同包名 = 不同 SharedPreferences 和数据库文件） | 同左 |

身份切换靠**构建时环境变量**，不是改源码：`TIDY_APP_ID_SUFFIX=.book`、`TIDY_APP_LABEL=简物 Book`，由 `app/android/app/build.gradle.kts` 读取。不传这两个变量时，构建结果仍是 `com.tidy.app` / 「简物」——合并日直接停传即可，不需要改 gradle。iOS 遗留的身份文件（Info.plist、pbxproj）本分支**故意没有动**，避免制造无关冲突。

`app/pubspec.yaml` 仍是 `1.2.7+23`；版本号只在 CI 构建命令里覆盖，分支期不改 pubspec。

## 下载与安装

- prerelease：`https://github.com/skandy03/tidy/releases/tag/v1.2.8-booksvc`
- 文件：`tidy-v1.2.8-booksvc-arm64.apk`（arm64-v8a，约 39 MB，debug 签名，自用可直装）
- 也可在 Actions 的 `build-booksvc-apk` 工作流里下载 artifact `tidy-booksvc-apk`。

直接安装即可，不会覆盖现装的「简物」。首次启动是全新数据（不共享正式版的家庭/物品）。

## 配置查书服务

1. 先在 NAS 部署独立服务 `booksvc`（见服务端分支的 `booksvc/README.md` 或仓库根 `docker-compose.booksvc.yml`），监听宿主 **8631**。
2. App 内进入 **我的 → 扫码设置 → 查书服务（实验）**，填 `http://<NAS_IP>:8631`，点「测试」。
   - 显示「已连接：书名」/「已连接（离线模式）」即通；
   - 「未连接：请检查地址与端口 8631」说明地址或端口不对；
   - 地址留空则扫码**不会**查书，也不会静默落到商品条码 API。
3. 该地址与正式的**主服务地址（8630）是两个独立配置**：`bookSvcUrl` 只管查书，`serverUrl` 仍是简物数据后端。
4. 同一卡片下方可**勾选启用哪些数据源**并填各源 Key（ShowAPI 需 AppId+Secret；isbn.work / 聚合 / Google 各一个 Key；豆瓣 / OpenLibrary 无 Key），点「保存数据源设置」。查书时通过请求头 `X-Book-Config` 传给服务端，服务端只走被勾选且有 Key 的源。**Key 留空表示沿用 NAS 服务端 compose 里配的 Key**——升级后无需立刻改 NAS 配置；只有填了值才覆盖。默认全勾选、Key 全空，行为与改造前一致。

## 扫码查书的链路

1. 首页「添加」页进扫码；扫到 EAN-13 / ISBN-13 后先做校验（去 `-`/空格，ISBN-10 转 13，mod-10 校验位）。无效码提示「不是有效的 ISBN-13」并**复位扫描状态**，可继续扫。
2. ISBN 分支在商品 API 门控**之前**处理——否则 `isBarcodeConfigured` 对 apizero 恒为 true，书会被当商品发出去。
3. 调 `BooksApi(BookHttpTransport(baseUrl), sourceConfig: settingsProvider.bookSourceConfig).lookup(isbn)`，15 秒超时；服务不可达时提示「查书服务未连接，可手动填写」，并把 ISBN 原样带进表单，不阻断录入。
4. 命中后回填：书名、作者（数组 join '、'）、出版社进自定义属性，价格、简介（截断 200 字）、封面（独立 `coverUrl`，不写进备注），分类固定「书籍」。
5. 查不到时表单底部出现两个按钮：
   - **按书名重查**：输书名 → `/api/search` 选候选 → `/api/subject/{id}` 取详情；候选缩略图是豆瓣绝对地址，需要 Referer；条形码字段保持原 ISBN。
   - **AI 描述录入**：把书名复制到剪贴板，跳到已有的 `AiChatPage` 手填（本版**不做**服务端 AI 字段抽取）。
6. 封面下载带超时且 `await` 完成后再上传，失败不影响其他字段保存。

## 备份与恢复

`settings_backup_service.dart` 现在额外导出/导入：

- 顶层 `serverUrl`（主服务地址）
- `barcode.bookSvcUrl`（查书服务地址）
- `barcode.bookSourceConfig`（数据源开关与 Key 的 JSON）

**不导出登录 token**，但**查书数据源 Key 与商品 API Key 会随设置备份导出**（这是查书配置的一部分，方便换机迁移）；AI 提供商的 Key 仍按原逻辑导出。导入后登录态仍需重新输入。`data['version']` 仍是 `1`，导入全部用 `containsKey` 守卫：旧备份缺这些键就跳过，新备份给旧版 App 导入则多出的键被忽略——双向兼容。

## 已知限制

- 验证版无鉴权依赖，但查书服务 8631 本身也无鉴权，**不要暴露公网**；建议只在局域网或 Tailscale 内用。
- 数据源里 Google 必须带 key（无 key 必 429），OpenLibrary 国内直连常失败；两者默认勾选，无 Key 时服务端自动跳过，可配代理。
- 数据源开关按 App 设置逐请求生效；缓存按「启用的源组合」隔离，改 Key 后强制重查用 `refresh=1`。
- 每日查询上限默认 300 次（`BOOKSVC_DAILY_LIMIT`），超出返回 `reason:"quota"`。
- 本分支不改 `server/**`、根 `Dockerfile` / `docker-compose.yml` / 原两个 workflow、`app/pubspec.yaml`；`main` 全程保持 `41df653`。

## 合并回 main 的接缝（预留）

设计目标：合并日只换配置/注入，不改业务源码。

| 接缝 | 分支内形态 | 合并日切换 |
| --- | --- | --- |
| 传输层 | `BookTransport` 抽象 + `BookHttpTransport`（独立 8631） | 注入 `BookMainTransport(ApiClient.instance)`（走主服务 8630 + JWT）；`api_client.dart` 零改动 |
| 编译开关 | `book_config.dart` 的 `kUseBookService = true` | 设 false，并改提示文案常量 |
| 入口门控 | `add_tab.dart` / `item_form_page.dart` 用 `isBarcodeConfigured || bookSvcUrl非空` | 按正式版策略调整 |
| 查书地址 | `book_svc_url`（SharedPreferences） | 默认值改为走主服务，或保留空值但由主服务注入 |
| Android 身份 | env `TIDY_APP_ID_SUFFIX` / `TIDY_APP_LABEL` | 停止传 env，回到 `com.tidy.app` / 「简物」 |
| CI | `build-booksvc-apk.yml` 独立 workflow、artifact `tidy-booksvc-apk` | 触发行 `feature/booksvc-app` → `main`（MERGE-HOOK-2/3），或并入原 `build-apk.yml` |
| 服务端 | 独立 `booksvc/` + 独立镜像 | 由服务端分支决定：保持独立服务，或加 `routers/books.py` 适配层挂进主服务（需处理鉴权、表名、图片端点） |

合并三处硬提醒（详见规划文件）：①两个新 workflow 的触发分支行必须改；②不要把 booksvc 镜像并进 `build-image.yml`（会覆盖正式镜像且 smoke 查不出）；③`bookSvcUrl` 默认空 + `isBarcodeConfigured` 恒 true，若不改会出现"ISBN 静默降级成商品条码"。

## 当前状态

- 分支 `feature/booksvc-app`，本地与远端一致（远端 `b3e1744`）。
- CI 已通过：`flutter analyze` 无错误，验证版 release APK 构建成功；prerelease `v1.2.8-booksvc` 已上传含数据源开关与 Key 配置的 APK。
- `main` 保持 `41df653`，不含本分支任何改动。
