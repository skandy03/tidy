# booksvc — 简物独立查书服务

为 ISBN 扫码录入图书提供的**独立** FastAPI 服务。与主 `server/` 完全解耦：不 import 主服务、不读 `tidy.db`、不改根 `Dockerfile` / `docker-compose.yml` / 两个原 workflow。本目录只在 `feature/booksvc-server` 分支存在。

当前镜像：`ghcr.io/skandy03/tidy-booksvc:book-0.1.0`（多架构 amd64 + arm64），CI 见 `.github/workflows/build-booksvc-image.yml`。

## 它做什么

扫到 ISBN-13 → 依次查多个数据源 → 合并字段 → 缓存 → 下载封面到本地。总耗时预算 8 秒（HTTP 客户端 15 秒兜底在 App 侧）。

数据源顺序（前 5 个按配置的 key 决定是否启用，没配就跳过）：

| 顺序 | 源 | 启用条件 | 说明 |
| --- | --- | --- | --- |
| 1 | 豆瓣 rexxar | 默认启用 | 主源，带 `Referer: https://m.douban.com/book/`；封面无 Referer 会 418 |
| 2 | ShowAPI 1626-1 | `BOOKSVC_SHOWAPI_APPID` + `BOOKSVC_SHOWAPI_SECRET` | 万维易源 |
| 3 | isbn.work | `BOOKSVC_ISBNWORK_KEY` | |
| 4 | 聚合数据 726 | `BOOKSVC_JUHE_KEY` | `error_code == 0` 才算成功 |
| 5 | Google Books | `BOOKSVC_GOOGLE_KEY` | 无 key 必 429，所以留空即完全跳过 |
| 6 | OpenLibrary | 默认启用 | `jscmd=data` + `/isbn/{isbn}.json`，国内直连常失败，可配代理 |

命中条件：有 `title` 且来源数 ≥ 2 时提前结束链，否则继续查到预算耗尽。

## 接口

| 端点 | 说明 |
| --- | --- |
| `GET /api/health` | `{"status":"ok","offline":false}`。多出的 `offline` 字段用于 CI 区分主服务（主服务只有 `status`） |
| `GET /api/lookup?isbn=9787536692930&refresh=0` | ISBN-13 查书；接受带 `-` 的输入，ISBN-10 自动转 13；校验失败 400 |
| `GET /api/search?q=三体&limit=20` | 按书名搜索候选（仅豆瓣），`limit` 1–50 |
| `GET /api/subject/{id}` | 按豆瓣 subject id 取详情（"按书名重查"用） |
| `GET /covers/{name}.jpg` | 本地缓存封面；文件名是生成时写的白名单 UUID，路径穿越返回 404 |

`refresh` 为空串、`0`、`false`、`no`、`off` 都视为不刷新；其它值强制重查（仍受每日配额约束）。

### 响应字段（与 App 的契约）

`lookup` / `subject` 命中：

```json
{
  "found": true,
  "isbn": "9787536692930",
  "title": "三体",
  "authors": ["刘慈欣"],
  "publisher": "", "publish_date": "", "pages": "", "price": "", "intro": "",
  "cover": "/covers/<uuid>.jpg",
  "sources": ["douban"],
  "cached": false,
  "category": "书籍"
}
```

- `authors` 始终是数组，`category` 固定 `书籍`，App 按这两个约定回填。
- `cover` **只放相对路径**；第三方绝对地址只在 `/api/search` 的 `cover_url` 里，供候选缩略图展示（豆瓣图需要 Referer）。App 用自己配置的 `bookSvcUrl` 拼接 `cover`。
- 未命中：`{"found":false,"isbn":"...","reason":"offline|quota|not_found","category":"书籍","cached":false}`。
- 超时 / 5xx / 429 不会污染 24 小时否定缓存；只有确定不存在的书才写否定缓存。命中缓存 TTL 30 天，未命中 24 小时。

## 环境变量

全部在 `app/config.py` 一处读取（合并日可整体替换）。

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `BOOKSVC_DATA_DIR` | `./data` | SQLite（`booksvc.db`）+ `covers/` 都在此；容器内 `/app/data` |
| `BOOKSVC_OFFLINE` | `0` | `1` 表示不发起外网请求，CI smoke 用 |
| `BOOKSVC_DAILY_LIMIT` | `300` | 每日查询上限，按 UTC 日计数，超出直接返回 `reason:"quota"` |
| `BOOKSVC_SHOWAPI_APPID` / `BOOKSVC_SHOWAPI_SECRET` | 空 | 留空则跳过 ShowAPI |
| `BOOKSVC_ISBNWORK_KEY` | 空 | 留空则跳过 isbn.work |
| `BOOKSVC_JUHE_KEY` | 空 | 留空则跳过聚合 726 |
| `BOOKSVC_GOOGLE_KEY` | 空 | 无 key 必 429，留空则跳过 Google |

## 本地运行

```bash
cd booksvc
python -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
BOOKSVC_DATA_DIR=./data BOOKSVC_OFFLINE=1 uvicorn app.main:app --host 0.0.0.0 --port 8631 --workers 1
```

离线模式下 `GET /api/lookup?isbn=9787536692930` 会返回 `{"found":false,"reason":"offline"}`，可用于不联网验证接口契约。

**必须单 worker**：single-flight 去重和每日配额是进程内内存状态（`asyncio.Lock`），多 worker 会各算各的。DB 操作通过 `asyncio.to_thread` 落到 sqlite3，不阻塞事件循环。

## NAS 部署

本服务与主服务 `tidy` 是**两个独立容器**，可以同时跑在同一台 NAS 上：主服务 `8630`（有 JWT），查书服务 `8631`（无鉴权、仅内网）。部署、升级、备份都互不干扰。

### 一条命令（docker run）

```bash
docker run -d \
  --name tidy-booksvc \
  --restart unless-stopped \
  -p 8631:8000 \
  -v /volume1/docker/tidy-booksvc:/app/data \
  ghcr.io/skandy03/tidy-booksvc:book-0.1.0
```

- `-v` 用**绝对路径**（不要 `./data`），数据目录与主服务的 `/volume1/docker/tidy` 分开。
- 镜像 tag `book-0.1.0` 与 CI 的 `TAG` 一致；想跟随最新可改 `:latest`（CI 每次也推 latest）。
- 容器内监听 `8000`，宿主映射 `8631`；容器启动会自动建库并生成 `covers/`。

### docker-compose

仓库根的 `docker-compose.booksvc.yml`（在仓库根执行，不要进 `booksvc/`）：

```yaml
name: tidy-booksvc

services:
  booksvc:
    image: ghcr.io/skandy03/tidy-booksvc:book-0.1.0
    # build: ./booksvc       # 本地构建时取消注释
    container_name: tidy-booksvc
    restart: unless-stopped
    ports:
      - "8631:8000"
    environment:
      - TZ=Asia/Shanghai
      - BOOKSVC_DATA_DIR=/app/data
      # - BOOKSVC_SHOWAPI_APPID=
      # - BOOKSVC_SHOWAPI_SECRET=
      # - BOOKSVC_ISBNWORK_KEY=
      # - BOOKSVC_JUHE_KEY=
      # - BOOKSVC_GOOGLE_KEY=
      # - BOOKSVC_DAILY_LIMIT=300
      # - BOOKSVC_OFFLINE=0
    volumes:
      - /vol1/1000/docker/tidy-booksvc:/app/data
```

```bash
# 私有仓库的 GHCR 包需先登录（见下一节），或在 GitHub 上把包改为 Public
docker login ghcr.io -u <GitHub用户名>

docker compose -p tidy-booksvc -f docker-compose.booksvc.yml up -d
docker logs -f tidy-booksvc
```

注意：
- compose 文件**不要写 `version:`**（新版已废弃并告警）。
- 群晖 DSM 的 Compose v1 不认顶层 `name:`：删掉该文件第 4 行，改用 `docker-compose -p tidy-booksvc -f docker-compose.booksvc.yml up -d`。
- 升级镜像：`docker compose -p tidy-booksvc -f docker-compose.booksvc.yml pull && ... up -d`，或用 `docker run` 方式先 `docker pull` 再重建容器。

### GHCR 镜像拉取

本仓库是私有仓库，GHCR 包默认也是**私有**。两种方式任选：

1. **登录拉取**：GitHub → Settings → Developer settings → Personal access tokens（勾 `read:packages`）→ NAS 上 `docker login ghcr.io -u <GitHub用户名>` 后正常 pull。
2. **包改公开**：GitHub → 头像 → Packages → `tidy-booksvc` → Package settings → Change visibility → Public（仓库本身可仍保持私有）。

国内网络拉不动 ghcr 的备选：本地能拉的机器 `docker pull` 后 `docker save -o tidy-booksvc.tar ghcr.io/skandy03/tidy-booksvc:book-0.1.0`，拷到 NAS `docker load -i tidy-booksvc.tar`。

### 远程访问（安全建议）

**不要把 8631 暴露公网**：本服务无鉴权、无防爆破限流。推荐：

- **Tailscale**（最简单）：NAS 与手机都装 Tailscale，App 里查书服务地址填 `http://100.x.x.x:8631`。
- 或 NAS 反向代理 + HTTPS 证书，地址填 `https://` 域名。

### 验证部署

```bash
# 1) 健康检查（应返回 {"status":"ok","offline":false}）
curl http://<NAS_IP>:8631/api/health

# 2) 查一本书（应返回 found:true、title、authors 数组）
curl 'http://<NAS_IP>:8631/api/lookup?isbn=9787536692930'

# 3) 非法 ISBN 应返回 400
curl -s -o /dev/null -w '%{http_code}\n' 'http://<NAS_IP>:8631/api/lookup?isbn=9787536692931'

# 4) 按书名搜索（应返回 items 数组）
curl 'http://<NAS_IP>:8631/api/search?q=%E4%B8%89%E4%BD%93&limit=5'
```

如果国内网络导致豆瓣/OpenLibrary 都超时，先确认是否能出网；调试时可临时加 `-e BOOKSVC_OFFLINE=1` 起一个实例验证接口契约（此时 lookup 返回 `reason:"offline"`）。

### 备份与恢复

数据目录（`/app/data` 的宿主挂载点）即全量数据：`booksvc.db`（SQLite，含缓存与配额）+ `covers/`（本地封面）。**拷贝整个目录 = 完整备份**。

```bash
# 备份（运行中直接拷 SQLite 有损坏风险，先停容器）
docker stop tidy-booksvc && \
tar czf tidy-booksvc-backup-$(date +%F).tar.gz /volume1/docker/tidy-booksvc && \
docker start tidy-booksvc

# 恢复：解压回原目录再启动容器
tar xzf tidy-booksvc-backup-YYYY-MM-DD.tar.gz -C /
docker start tidy-booksvc
```

注意：缓存与配额都在 `booksvc.db` 里，删库会导致 30 天缓存和当日配额计数重置（下次查询重新联网）。

### 配置数据源 Key（可选）

默认只用豆瓣 + OpenLibrary（国内都可能超时）。要启用更多源，在 compose 的 `environment` 里取消对应注释并填值，然后 `up -d` 重建容器：

| Key | 对应源 |
| --- | --- |
| `BOOKSVC_SHOWAPI_APPID` + `BOOKSVC_SHOWAPI_SECRET` | ShowAPI 1626-1 |
| `BOOKSVC_ISBNWORK_KEY` | isbn.work |
| `BOOKSVC_JUHE_KEY` | 聚合数据 726 |
| `BOOKSVC_GOOGLE_KEY` | Google Books（无 key 必 429，所以必须填） |

OpenLibrary 若在国内部署机不可达，需要给容器配代理（本服务不内置代理配置，由运行环境提供）。

### 在 App 里配置数据源（推荐，无需登录 NAS）

App 的「我的 → 扫码设置 → 查书服务（实验）」里可勾选启用哪些数据源，并直接填写各源 Key。App 查书时把配置放进请求头 `X-Book-Config`（一个 JSON，示例见下），服务端**按本次请求**只走被勾选且有 Key 的源：

```json
{
  "enabled": {"douban": true, "showapi": false, "isbnwork": true, "juhe": true, "google": false, "openlibrary": true},
  "keys": {"showapi_appid": "", "showapi_secret": "", "isbnwork_key": "...", "juhe_key": "...", "google_key": ""}
}
```

- 请求头缺省或 JSON 非法时回退到上面的环境变量配置（旧客户端、旧部署不受影响）。
- **Key 留空 = 沿用服务端环境变量**：App 默认全勾选但 Key 全空，因此升级后行为与之前一致（服务端 compose 里配的 Key 继续生效）；只有填了值的 Key 才覆盖服务端。想清空服务端 Key 需到 NAS 改 compose。
- 缓存按「启用的源组合」隔离：勾选不同源不会互相命中旧缓存；同一组合改动 Key 后如需强制重查，App 会用 `refresh=1`。
- 豆瓣 / OpenLibrary 无 Key；ShowAPI 需 appid + secret；isbn.work / 聚合 / Google 各一个 Key。Google 无 Key 时即使勾选也会跳过（必 429）。
- 设置里的 Key 会随 App 设置备份导出（与商品 API Key 同样处理，不导登录 token）。

## CI

`.github/workflows/build-booksvc-image.yml`：

- 触发：`feature/booksvc-server` 分支 push `booksvc/**` 或该 workflow 文件；也支持手动 `workflow_dispatch`。合并日把分支行改成 `main`（MERGE-HOOK-1）。
- `context: ./booksvc` + `file: booksvc/Dockerfile`（`file:` 由 build-push-action 按**仓库根**解析，写成 `Dockerfile` 会误用主服务根 Dockerfile 而失败）。
- `permissions: contents:read, packages:write`，镜像 push 到 GHCR。
- `smoke` job 拉镜像、用 `BOOKSVC_OFFLINE=1` 起在宿主 `18631`，断言 `health` 含 `offline`、`isbn` 非法返回 400、离线查询 `reason:"offline"`、空 `refresh` 返回 200。

## 当前状态

- 分支 `feature/booksvc-server`，本地与远端一致（远端 `75ba7a6`）。
- CI：镜像构建 + smoke 已通过（含本次请求头配置改造）。
- 全仓未改 `server/**` 与根 Docker/compose/原 workflow；`main` 保持 `41df653` 不变。

## 已知限制 / 本版不做

- 无鉴权；仅内网或 Tailscale 使用。
- 不提供 AI 字段抽取；查不到时由 App 提示"按书名重查"或跳到已有的 AI 描述录入页手填。
- 封面只存一份本地文件，不复用主服务的三档图片管线；合并时需要在 `routers/books.py` 适配层决定走本地 `FileResponse` 还是主服务图片端点。
- 客户端的默认 `bookSvcUrl` 为空，未配置时扫码会显式提示，不会静默降级到商品条码 API。
