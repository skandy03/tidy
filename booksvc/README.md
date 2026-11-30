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

在仓库根执行（不要进入 `booksvc/`）：

```bash
# 私有仓库的 GHCR 包需先登录，或在 GitHub 上把包改为 Public
docker login ghcr.io -u <GitHub用户名>

docker compose -p tidy-booksvc -f docker-compose.booksvc.yml up -d
docker logs -f tidy-booksvc
curl http://<NAS_IP>:8631/api/health
```

- 端口宿主 `8631` → 容器 `8000`，与主服务 `8630` 并存。
- 容器名 `tidy-booksvc`，数据卷 `/vol1/1000/docker/tidy-booksvc:/app/data`，与主服务 `/volume1/docker/tidy` 不共用。
- 群晖 Compose v1 不认顶层 `name:`：删掉该文件第 4 行，改用 `docker-compose -p tidy-booksvc -f docker-compose.booksvc.yml up -d`。
- **不要把 8631 暴露公网**：本服务没有鉴权（验证版设计如此）。

## CI

`.github/workflows/build-booksvc-image.yml`：

- 触发：`feature/booksvc-server` 分支 push `booksvc/**` 或该 workflow 文件；也支持手动 `workflow_dispatch`。合并日把分支行改成 `main`（MERGE-HOOK-1）。
- `context: ./booksvc` + `file: booksvc/Dockerfile`（`file:` 由 build-push-action 按**仓库根**解析，写成 `Dockerfile` 会误用主服务根 Dockerfile 而失败）。
- `permissions: contents:read, packages:write`，镜像 push 到 GHCR。
- `smoke` job 拉镜像、用 `BOOKSVC_OFFLINE=1` 起在宿主 `18631`，断言 `health` 含 `offline`、`isbn` 非法返回 400、离线查询 `reason:"offline"`、空 `refresh` 返回 200。

## 当前状态

- 分支 `feature/booksvc-server`，本地与远端一致（远端 `b5c4421`）。
- CI：镜像构建 + smoke 已通过。
- 全仓未改 `server/**` 与根 Docker/compose/原 workflow；`main` 保持 `41df653` 不变。

## 已知限制 / 本版不做

- 无鉴权；仅内网或 Tailscale 使用。
- 不提供 AI 字段抽取；查不到时由 App 提示"按书名重查"或跳到已有的 AI 描述录入页手填。
- 封面只存一份本地文件，不复用主服务的三档图片管线；合并时需要在 `routers/books.py` 适配层决定走本地 `FileResponse` 还是主服务图片端点。
- 客户端的默认 `bookSvcUrl` 为空，未配置时扫码会显式提示，不会静默降级到商品条码 API。
