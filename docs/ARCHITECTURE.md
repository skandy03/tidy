# tidy 架构总览

tidy = **Flutter 手机客户端 + 自托管 NAS 后端**。数据（SQLite 库 + 图片三档目录 + 图书缓存）全部存在用户自己的服务器上，手机只保留可控上限的缓存。客户端改造自开源项目 NestBack（数据从本地 Drift/SQLite 改为 REST API 访问远端）。当前客户端版本 v1.15.0；服务端 schema v12（v1.15.0 含 schema v11→v12 迁移，新增 `items.deleted_at` / `quantity_logs.actor_id` / `house_memberships.is_default` / `items.price` 整数分 + `currency`；v1.13.0 含 schema v10→v11 迁移，新增 `house_ai_config.tz_offset_minutes` 家庭可信配额日界；v1.12.0 含 schema v9→v10 迁移，新增 `item_documents` / `house_barcode_config` 两表与 `spaces.is_box/box_no` 两列，旧库自动备份 `tidy.db.pre-v10-*.bak` 后迁移；v1.11.8 曾做 v8→v9 迁移，v1.11.0 曾做 v7→v8 迁移）。客户端 / 服务端版本与 schema 对应见 `docs/RELEASE_STATE.md`。

## 分层架构

```
┌──────────────────────────┐
│  Flutter App (app/)      │  改造自 NestBack (AGPL-3.0 上游，见 THIRD_PARTY_NOTICES.md)
│  pages / providers /     │  UI + 状态 + 本地通知；AI Key 本机优先、家庭公用回退
│  api/ (REST 封装)        │  图片：image_picker → FlutterImageCompress 压缩后上传
│  pages/**/ *_sections/   │  v1.9.12：4 个巨石页面拆 25 个 part（同库 part + mixin on State）
└───────────┬──────────────┘
            │ REST (JSON)  Authorization: Bearer <JWT>
            │ CachedNetworkImage 带 httpHeaders 拉缩略图/详情图
            ▼
┌──────────────────────────────────────────────────┐
│  FastAPI server (server/app/)  Docker, uvicorn 1 worker, 端口 8000
│                                                  │
│  main.py ── CORS 白名单(环境变量) ── lifespan      │
│     │                                            │
│  routers/（auth/houses/spaces/items/stats/       │
│  categories/tags/attributes/notifications/       │  ← 校验、权限、业务语义
│  images/documents/barcode/export/books/          │
│  maintenance/codes/ai/inventory/loans）           │
│     │                                            │
│  schemas.py（Pydantic 请求/响应）                 │
│     │                                            │
│  deps.py（get_db 会话 / get_current_user JWT）   │
│     │                                            │
│  models.py（SQLAlchemy 2.0 ORM，26 张表/schema v12）│
│  migrations.py（create_all + user_version 迁移） │
│  auth.py（bcrypt + PyJWT HS256）                 │
│  images_utils.py（文件名安全 / 三档清理）         │
└───────────┬──────────────────────────────────────┘
            │ SQLAlchemy Engine (WAL / busy_timeout=5000 / foreign_keys=ON)
            ▼
┌──────────────────────┐   ┌────────────────────────────────┐
│  SQLite tidy.db      │   │  文件系统（同一 /app/data 卷）  │
│  26 张表 (v12)       │   │  images/<uuid>.webp 原图      │
└──────────────────────┘   │  medium/<uuid>_m.webp 1080px   │
                           │  thumbs/<uuid>_t.webp 200px    │
                           │  documents/<uuid>.<ext> 附件    │
                           │  .secret_key  JWT 密钥         │
                           └────────────────────────────────┘
```

mermaid 版：

```mermaid
flowchart LR
    A[Flutter App\nNestBack UI 改造] -->|REST + JWT| B[FastAPI routers]
    B --> C[SQLAlchemy 2.0 ORM]
    C --> D[(SQLite tidy.db\nWAL)]
    B --> E[images_utils / Pillow]
    E --> F[images/ medium/ thumbs/\n三档图片文件]
    B --> H[documents 原样直存]
    H --> I[documents/\n附件：jpg/png/webp/pdf，不重编码]
    B --> G[auth.py\nbcrypt + PyJWT]
    G --> D
```

## 图片处理管线

```
手机拍照/选图 (image_picker)
  → FlutterImageCompress 客户端压缩（JPEG；物品图 1200px q70，空间图 800px q70）
  → POST /api/images/upload (multipart, ≤10MB)
  → 服务端 Pillow:
      1. ImageOps.exif_transpose(img)   # 方向兜底，防 90° 裂图
      2. img.convert("RGB")             # 透明通道丢弃
      3. 原图落盘 images/<uuid>.webp (WebP q88，兼容历史 .jpg)
      4. thumbnail LANCZOS 1080px → medium/<uuid>_m.webp (q75, method=4)
      5. thumbnail LANCZOS 200px  → thumbs/<uuid>_t.webp (q70, method=4)
  → 返回三档文件名，客户端把 original 文件名存入 item/space 的 image_file
  → 列表页加载 thumbs/、详情页加载 medium/（CachedNetworkImage + Bearer 头，走 flutter_cache_manager 本地缓存）
```

v1.9.1 起「系统设置 → 保留拍摄信息」可让**原图档**保留上传字节（详情图 / 缩略图仍强制剥离），默认关闭；当前 App 上传前会压缩，真机原图通常已无 EXIF。

文件名由**服务端 uuid4 生成**；读取接口校验文件名不含路径成分（`/`、`\`、`..`），防目录穿越。

## 文档附件与 GC 管线（v1.12.0）

附件与物品图片完全分离：`POST /api/items/{id}/documents` 按魔数白名单（JPEG/PNG/WebP/PDF）校验后直接 `path.write_bytes(data)` 落盘 `DATA_DIR/documents/<uuid>.<ext>`，**不经过 Pillow、不压缩、不重编码、不剥 EXIF**，上传与落盘字节 SHA-256 一致。单文件 ≤20MB、每件物品 ≤3 个；`display_name` 可自定义，下载通过 `FileResponse(filename=...)` 自动生成 RFC 5987 中文文件名头。

GC（`image_gc.py`）同时扫描三档图片目录与 `documents/`，引用集含 `item_documents.filename`；软删进回收站、删空间均不动附件，仅 `DELETE /api/items/{id}?permanent=true` 清理行与磁盘文件。导出 v4 的 `TABLES` 扩至 17 张（含 `item_documents`），zip 打包 `documents/`，解压预算升至 800MB / 4000 条；`house_barcode_config` 与 `house_ai_config` 含 Key 永不进导出包。

## 商品扫码双路数据流（v1.12.0）

```
扫码 → Client 双路开关（本机 / 服务器，默认双勾）
  ├─ 本机线路优先：BarcodeService.queryBarcodeWithFallback
  │    主国内源 → 备国内源 → OFF 四库 → UPCitemdb（角标 本机·…）
  └─ 未命中或异常 → POST /api/barcode/proxy {house_id, barcode}
       服务端三级链：主国内源 → 备国内源 → OFF 四库 → UPCitemdb
       源配置来自 house_barcode_config（读端点 Key 脱敏为 ******，屋主可写）
       FailureLimiter(5 次/300s)：仅上游异常/未配置计失败（角标 服务端·…）
```

纯客户端只读快照（`SnapshotReportService`）不占服务端路由与表：两档 Scope（全家庭 / 单空间含子树），文本或 PDF 经 `SharePlus` 分享，不含附件、标签、条码、用户名、邮箱与服务端地址。

## 图书本机兜底与热敏直印（v1.12.2，纯客户端）

两条链路都只在客户端落地，**服务端零改动、schema 仍 v10**：

```
图书 ISBN 扫码 → BooksApi.lookup(isbn)（主服务，带 X-Book-Config）
  ├─ 命中 / found=false → 直接返回（明确查无不重复打外部源）
  └─ BookSvcUnavailable 或 lookup==null 且开关 bookLocalFallback=true
       → BookLocalFallbackService.lookup(String isbn)（不收配置、不读 Key）
           豆瓣 m.douban.com/rexxar → OpenLibrary /api/books，10s 总预算、命中即停
           两源均失败 → null → 维持「查书服务未连接，可手动填写」
```

`BookLocalFallbackService` 接口只暴露 ISBN，请求头不含 `X-Book-Config`，任何 Key 都不进本机代码；`cover_book.dart` 对 `doubanio.com` 封面补 `Referer: https://m.douban.com/` 且绝不外泄 token。开关与设置备份（`bookLocalFallback`，默认开）同走 `SettingsProvider` / `SettingsBackupService`。

```
热敏直印（打印中心「58mm 热敏（直印）」档 / 单张标签页直印按钮）
  → ThermalLabelCard（384×340 dots、200 dots QR、白底黑字）
  → 1-bit 二值化（pixel 0/255）→ EscPosRasterEncoder（自实现 GS v 0）
  → BleThermalTransport（flutter_blue_plus，分包 ≤180B + 20ms 间隔）
  → 58mm BLE 打印机；配对 MAC 仅存 PrefsStore（本机）
```

未配对时提示并可切回系统打印；A4 / 60×50 / 50×30 / 自定义四档的 PDF 排版与通用打印路径保持不变。`esc_pos_utils_plus` 未引入，ESC/POS 编码由纯 Dart 实现并有单测覆盖。

## 关键设计决策

**为什么图片存文件系统而不是数据库**
SQLite 单文件存 BLOB 会让库体积暴涨、备份变慢、WAL 压力大；文件系统天然支持按目录备份/同步（NAS 常见手段），且三档尺寸各自独立落盘，客户端按场景只拉小图。代价是 DB 与文件的一致性需要应用层维护（见下条），已由孤儿图片 GC 兜底：App「我的 → 图片清理」可手动预览/执行，服务端定时扫描默认关闭（24h 宽限期）。

**uuid 文件名与客户端缓存的关系**
服务端 uuid4 命名 + 内容永不变更（同图永远同名）：Flutter `CachedNetworkImage`/`flutter_cache_manager` 以 URL 为缓存键，URL 稳定意味着缓存命中率最大化，且不会出现"同名新内容"的缓存脏读。换图 = 换文件名（新 uuid），旧文件在物理删除时按引用计数清理。

**软删除 + 引用计数**
- `DELETE /api/items/{id}` 默认把物品移入回收站空间（数据零丢失，用户可反悔）；`?permanent=true` 才物理删。
- 物理删时对 `image_file` 做引用计数：**复制/拆分物品会共享同一个图片文件**，只有当没有其他物品引用该文件时才删除三档文件。
- 删空间：物品移入回收站而不是删物品；删家庭才是真正的级联物理删（spaces 级联 + items 全删 + 图片清理）。

**原子数量接口**
`POST /api/items/{id}/quantity` 把"数量加减"放在服务端单事务内做，而不是客户端读-改-写。多端并发（两台手机同时 +1/-1）不会丢失更新。减到 0 的业务语义（移入垃圾桶、重置为 1）也集中在服务端，保证所有端行为一致。

**借出不改库存数量（v1.11.0）**
借出/归还不写 `quantity_logs`、不直接改 `items.quantity`——`items.quantity` 是「在库」口径，借出是「离开」状态；可用量由服务端实时计算（`items.quantity` − 活跃借出量）。这样借出/归还不会污染消耗统计流水，也不会与手动数量调整产生竞态；盘点确认时借出中物品计入 `skipped`（不占 found）。

**首用户注册制 + 邀请制加入**
家庭自用模型：`users` 表为空时开放注册，第一个注册的用户即管理员；之后公开注册接口一律 403，新用户必须凭家庭邀请码走 `POST /api/auth/join` 或由已登录用户 `POST /api/houses/join` 加入（v6 起）。避免公网 / NAS 场景下被陌生人注册出垃圾账号；多用户协作已落地，见 `docs/FAMILY_SHARING.md`。

**SECRET_KEY 持久化**
JWT 用 HS256 签名，密钥若每次启动随机生成，容器一重启所有端 token 全部失效（全家被踢下线）。因此 docker-entrypoint.sh 首启生成 `secrets.token_hex(32)` 写入数据卷 `.secret_key`（chmod 600），之后每次启动读取复用；也可用环境变量 `SECRET_KEY` 显式指定。密钥变更 = 全员重新登录。

**单 worker uvicorn**
SQLite 单写者模型，`--workers 1` + WAL + busy_timeout 足够家庭规模并发，避免多进程写锁竞争。

## 与上游 NestBack 的差异

NestBack（本地版）架构 → tidy（自托管版）改造：

| 维度 | NestBack 上游 | tidy |
| --- | --- | --- |
| 数据存储 | Drift (SQLite) 存**手机本地** | REST API → FastAPI → SQLite 存 **NAS** |
| 图片 | 本地文件 | 服务端三档存储（原图/1080px/200px），带鉴权拉取 |
| 用户体系 | 无 | JWT 30 天 + bcrypt + 首用户注册制；之后凭家庭邀请码加入 |
| 家庭协作 | 无 | 6 位邀请码 / 二维码（v1.13.12 起）、屋主 / 成员 / 查看三级角色、家庭动态留痕与一键撤销（v6） |
| 盘点与借出 | 无 | 分工盘点（快照分派 + 三态确认，进度按快照算）+ 借出归还（逐行明细 + 事件流水，借出不改库存数量、可用量服务端算）（v8） |
| 家庭 AI 配额 | 无 | 服务端按家庭统计每日 AI 调用（HTTP 200 计数），屋主可设上限，超限 429；用量与配额随 ai-config 端点读写（v9） |
| 数量增减 | 客户端本地操作 | 服务端原子接口，减 0 自动进垃圾桶 |
| 分类/标签/属性 | 按 house 或全局（v17 语义） | 服务端全局唯一，多端共享 |
| 通知 | 本地通知 + 本地记录 | 本地触发 + 服务端 app_notifications（多端已读一致） |
| AI 配置 | 本地 | 本机自填 Key 优先；家庭公用 Key 存服务端 `house_ai_config`，代理转发、Key 永不下发（v7） |
| 数据迁移/备份 | 手机本地 | /api/export、/api/import（幂等 + dry_run）、/app/data 单卷备份（scripts/backup.sh） |

保留的 NestBack 兼容点：uuid 主键客户端生成；`items.tags` 逗号拼接冗余串；`custom_attributes` 复用存 warranty 标记；AiProviders/AiModels 两张表不上服务端。

## 容器与部署拓扑

```
宿主 NAS (amd64/arm64)
└── Docker 容器 tidy（python:3.12-slim）
    ├── ENTRYPOINT docker-entrypoint.sh   # SECRET_KEY 首启生成 → exec uvicorn
    ├── HEALTHCHECK → http://127.0.0.1:8000/api/health (30s/5s/15s/3)
    ├── 监听 8000 → 宿主映射 8630
    └── 卷挂载 /app/data ←→ NAS 绝对路径目录（全量数据）
```

镜像 `ghcr.io/skandy03/tidy:latest`（多架构 amd64+arm64）。部署细节见 `docs/DEPLOY.md`。
