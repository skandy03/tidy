# booksvc

独立 ISBN 查书服务，与主 `server/` 完全解耦：不 import、不读主库、不改主服务配置。

## 本地运行

```bash
cd booksvc
python -m venv .venv && . .venv/bin/activate
pip install -r requirements.txt
BOOKSVC_DATA_DIR=./data BOOKSVC_OFFLINE=1 uvicorn app.main:app --port 8631 --workers 1
```

## 接口

- `GET /api/health` → `{"status":"ok","offline":false}`
- `GET /api/lookup?isbn=9787536692930&refresh=0`
- `GET /api/search?q=三体&limit=20`
- `GET /api/subject/{id}`
- `GET /covers/{uuid}.jpg`

`cover` 为相对路径，客户端用自己的 `bookSvcUrl` 拼接；`search` 的 `cover_url` 是第三方绝对地址。

## 环境变量

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `BOOKSVC_DATA_DIR` | `./data` | 容器内 `/app/data`，SQLite + covers 都在这里 |
| `BOOKSVC_OFFLINE` | `0` | `1` 时不发起外网请求（CI smoke） |
| `BOOKSVC_DAILY_LIMIT` | `300` | 每日查询上限 |
| `BOOKSVC_SHOWAPI_APPID` / `BOOKSVC_SHOWAPI_SECRET` | 空 | 留空跳过 ShowAPI |
| `BOOKSVC_ISBNWORK_KEY` | 空 | 留空跳过 isbn.work |
| `BOOKSVC_JUHE_KEY` | 空 | 留空跳过聚合 726 |
| `BOOKSVC_GOOGLE_KEY` | 空 | 无 key 必 429，留空跳过 Google |

数据源顺序：豆瓣 → ShowAPI → isbn.work → 聚合 → Google → OpenLibrary，总预算 8s。

## 注意

- `--workers 1`：多 worker 会让 single-flight 与配额各算各的。
- 8631 端口不要暴露公网：本服务无鉴权。
- 群晖 Compose v1 不认顶层 `name:`，删除该行并用 `-p tidy-booksvc`。
