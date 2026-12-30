# tidy 数据库说明

后端使用 **SQLite（WAL 模式）+ SQLAlchemy 2.0**，当前 **schema v12，共 26 张表**：`users` + 10 张 NestBack Drift schema v17 业务表（houses / spaces / items / categories / subcategories / tags / attributes / category_attributes / item_attributes / app_notifications；AiProviders / AiModels 留在客户端不上服务端）+ 服务端陆续新增的 `quantity_logs`（v4 流水）、`house_memberships` / `house_invites` / `house_activity_logs`（v6 家庭协作）、`house_ai_config`（v7 家庭 AI 配置）、`inventory_sessions` / `inventory_assignments` / `inventory_checks`（v8 分工盘点）、`item_loans` / `loan_lines` / `loan_events`（v8 借出归还）、`ai_daily_usage`（v9 家庭 AI 日用量）、`item_documents`（v10 物品文档附件）、`house_barcode_config`（v10 家庭公用扫码源配置）、`idempotency_keys`（v1.13.11 幂等键）。

## 连接与 PRAGMA 配置

见 `server/app/database.py`：

- 数据库文件：`<TIDY_DATA_DIR>/tidy.db`（容器内 `TIDY_DATA_DIR=/app/data`）。
- 每个新连接执行三条 PRAGMA：
  - `journal_mode=WAL` —— 读写并发友好，适合单 NAS 多端场景；
  - `foreign_keys=ON` —— SQLite 默认关闭外键，这里显式打开；
  - `busy_timeout=5000` —— 写锁等待 5 秒，缓解并发写冲突。
- 引擎参数 `check_same_thread=False`（FastAPI 线程池下多线程复用连接）。
- 会话 `autocommit=False, autoflush=False`。

## 数据目录结构

```
<TIDY_DATA_DIR>/            # Docker 内默认 /app/data（挂载 NAS 卷）
├── tidy.db                 # SQLite 主库
├── tidy.db-wal / .db-shm   # WAL 伴生文件（运行时存在）
├── tidy.db.pre-vN-<时间戳>.bak   # 迁移前自动备份（保留最近 3 份）
├── .secret_key             # JWT 签名密钥（容器首启生成，chmod 600）
├── booksvc/                # 图书查询缓存与下载的封面（随数据卷一起备份）
├── images/                 # 原图 <uuid>.webp（客户端压缩后上传，服务端转存 WebP q88；历史 .jpg 保留兼容）
├── medium/                 # 1080px WebP q75 详情图 <uuid>_m.webp
├── thumbs/                 # 200px WebP q70 缩略图 <uuid>_t.webp
└── documents/              # v1.12.0：物品附件原样直存 <uuid>.<ext>（jpg/png/webp/pdf，不重编码）
```

整个目录即全量数据：拷目录 = 完整备份。

## 表结构总览

所有表主键均为 `String(36)` 的 UUID（TEXT 存储），时间字段为 naive UTC datetime（ISO8601 输出）。多数业务表预留 `owner_id`（nullable），V1 单管理员不过滤，为多用户协作预留。

### 1. users（用户，服务端新增）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | String(36) PK | uuid |
| username | String(50) unique, index | 登录名，唯一 |
| email | String(255) unique, nullable | 可选 |
| hashed_password | String(255) | bcrypt 哈希 |
| nickname | String(50) nullable | 昵称，注册缺省取 username |
| avatar_file | String(200) nullable | **v7 新增**：服务端头像文件名 `<uuid>.webp`，指向 images/medium/thumbs 三档；已计入图片 GC 引用集，不会被清理 |
| token_version | Integer | **v6 新增**：退出家庭/改密时自增，作废旧 token |
| created_at | datetime | |

无外键。首用户注册制在应用层实现（users 表 count > 0 时关闭注册；v6 起新用户须凭家庭邀请码注册）。

### 2. houses（家庭）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | PK | |
| name | String(100) | |
| is_default | Boolean | 默认家庭标记（全局互斥由应用层维护） |
| owner_id / created_at / updated_at | | updated_at 由 onupdate 自动维护 |

关系：`spaces` 一对多，`cascade="all, delete-orphan"` + `passive_deletes=True`。

### 3. spaces（空间，树形）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | PK | |
| house_id | **FK → houses.id, ondelete CASCADE** | |
| name | String(100) | |
| icon | String(50) nullable | |
| image_file | String(200) nullable | 服务端图片文件名（NestBack: imagePath） |
| parent_id | String(36) nullable | 顶级（房间）为 NULL；**无外键约束**，树逻辑在应用层（防成环校验、后代级联删除均由路由代码实现） |
| type | String(20) | room / container / sub_container / pending / trash / recycle；后三类为特殊空间，应用层禁删禁改类型 |
| position | String(200) nullable | |
| default_category_id | String(36) nullable | |
| short_code | String(8) nullable | **v5 新增**：4 位 Crockford Base32 短码；`(house_id, short_code)` 联合唯一，扫码直达 |
| is_box | Boolean NOT NULL default 0 | **v10 新增**：搬家箱标记（旧 App 不带此键的 PUT 不清标记） |
| box_no | String(16) nullable | **v10 新增**：搬家箱号 `BX-` + 4 位 Crockford 字符，独立命名空间、软避让、**不建唯一索引**；取消标记时保留 |
| owner_id / created_at / updated_at | | |

索引：`idx_spaces_house(house_id)`、`idx_spaces_parent(parent_id)`。

### 4. items（物品，核心表）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | PK | 客户端可自带 uuid 创建 |
| house_id | String(36)（**无外键**） | 应用层不校验存在性 |
| space_id | String(36)（**无外键**） | 物品直接挂在空间上 |
| name | String(200) | |
| quantity | Integer, 默认 1 | 原子增减由服务端事务保证 |
| unit | String(20), 默认 "个" | |
| tracking_mode | String(20), 默认 "qty" | **v8 新增**：`qty` 按数量 / `serial` 逐件；serial 强制 `quantity=1`，借出与盘点按件跟踪 |
| price | Integer nullable | **v12 M4**：整数最小货币单位（**分**），防浮点误差；对外 API / 导出仍以「元」浮点表示（边界显式 ×100 / ÷100）。SQLite 不能改列类型，旧库浮点元值由迁移 ×100 四舍五入回填 |
| currency | String(8) nullable | **v12 M4**：ISO 4217 币种代码，NULL 视为 CNY |
| production_date / expire_date / opened_date / purchase_date | datetime nullable | |
| shelf_life | Integer nullable | 天 |
| category | String(100) nullable | 冗余名称字符串（删分类时保留） |
| category_id / subcategory_id | String(36) nullable | 无外键；删分类时置 null |
| tags | Text nullable | **逗号拼接冗余串**（对齐客户端逻辑），非关联表 |
| image_file | String(200) nullable | 三档图片共用同一个 uuid stem |
| note / custom_attributes | Text nullable | custom_attributes 沿用 NestBack（复用存 'warranty' 标记） |
| barcode / brand / color / storage_method | String nullable | |
| min_stock | Integer nullable | |
| warranty_months | Integer nullable | |
| original_space_id / original_house_id | String(36) nullable | **v3 新增**：物品进回收站时记录原位置，恢复时回原处 |
| short_code | String(8) nullable | **v5 新增**：同 spaces，`(house_id, short_code)` 联合唯一；跨家庭转移冲突时自动解绑 |
| creator_id | String(36) | 非空，缺省取当前用户 |
| modifier_id | String(36) nullable | 每次更新自动记 |
| owner_id / created_at / updated_at | | |
| deleted_at | datetime nullable | **v12 M1**：软删时间（进回收站/垃圾桶写入、恢复/移出清空），NULL=未删；**与 updated_at 解耦**——软删/恢复只写本列、不动 updated_at（CAS 乐观锁基准）。回收站保留期默认 30 天（`TIDY_RECYCLE_RETENTION_DAYS`，0=关闭），启动时惰性清理 |

索引：`idx_items_house(house_id)`、`idx_items_space(space_id)`。
关系：`attributes`（ItemAttribute）一对多，`cascade="all, delete-orphan"`。

### 5. categories（分类）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| house_id String(36) nullable | v17：仅记录不隔离（**幻影字段**：全局字典查询从不按它过滤，仅写入时顺带落列，旧数据可空） |
| name String(100) **unique** | v17：全局唯一 |
| description Text nullable | **v2 新增**：涵盖内容说明 |
| icon / sort_order / owner_id / created_at | |

### 6. subcategories（二级分类）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| category_id String(36) | 无外键，应用层维护 |
| name String(100) | 唯一约束 `uq_subcategory_cat_name(category_id, name)` |
| sort_order / owner_id / created_at | |

### 7. tags（标签）

`name String(100) unique`（v17 全局唯一），其余同 categories 模式（sort_order / owner_id / created_at）；`house_id` 同为仅记录不隔离的幻影字段。

### 8. attributes（自定义属性定义）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| house_id String(36) nullable | 幻影字段：v17 起仅记录不隔离（同 categories，查询从不按它过滤） |
| name String(100) unique | 全局唯一 |
| type String(20) | text / number / date / select 等 |
| hint String(200) nullable | |
| options Text nullable | JSON 数组字符串 |
| required Boolean 默认 False | |
| sort_order / owner_id / created_at / updated_at | |

> **v1.13.13 第 12 项（3-D.2）口径**：`categories` / `tags` / `attributes` 三张全局字典表的 `house_id` 都是**仅记录不隔离**的幻影字段——v17 起三表 `name` 全局唯一，全部查询与唯一约束都不按 `house_id` 过滤，旧库夹具里该列可能为 NULL。客户端与服务端文档都不得据此推断「按家庭隔离」。请求侧死字段清单与枚举白名单见 `docs/API.md`「请求侧死字段清单与枚举白名单」。

### 9. category_attributes（分类-属性绑定）

复合主键 `(category_id, attribute_id)` + `sort_order`。无外键约束；解绑/级联由应用层处理（删分类或删属性时同步清绑定）。

### 10. item_attributes（物品-属性值）

| 字段 | 说明 |
| --- | --- |
| item_id | **FK → items.id, ondelete CASCADE**，复合主键之一 |
| attribute_id | String(36)，复合主键之一，无外键 |
| value | Text nullable |

### 11. app_notifications（应用通知）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| title String(200) / body Text | |
| type String(20) 默认 "expire" | |
| item_id String(36) nullable | **无外键**（对齐原设计） |
| is_read Boolean 默认 False | 已读状态多端一致（上服务端的原因） |
| owner_id / created_at | |

### 12. quantity_logs（数量变更流水，v4 服务端新增）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| item_id String(36) | **无外键**（对齐 AppNotification 做法）；物品物理删除时一并清理 |
| house_id String(36) | |
| delta Integer | 本次变更量 |
| "before" / "after" Integer | 变更前后数量 |
| source String(20) 默认 "manual" | manual / barcode / ai / import |
| actor_id String(36) nullable | **v12 M2**：实际操作者 user_id（改量端点写当前用户）；历史行为 NULL 兼容 |
| created_at datetime | |

**只追加不修改**（流水语义）；索引 `idx_qty_logs_item(item_id)`、`idx_qty_logs_created(created_at)`，支撑消耗统计 `/api/stats/consumption`。

### 13. house_memberships（家庭成员，v6 新增）

| 字段 | 说明 |
| --- | --- |
| house_id / user_id String(36) | 复合主键 |
| role String(20) | `owner` / `editor` / `viewer`（屋主 / 成员 / 查看）；邀请码只能发 editor 或 viewer |
| is_default Boolean 默认 false | **v12 M3**：用户-家庭级默认标记（原 `houses.is_default` 是家庭级，多账号共属一家庭时共享歧义）；双读兼容一版：读 membership 优先、回退 `houses.is_default`，写路径双写 |
| joined_at datetime | 加入时间 |

屋主转移、自助退出、移除成员均改此表；权限撤销同时递增 `users.token_version` 让旧 JWT 失效。

### 14. house_invites（家庭邀请码，v6 新增）

| 字段 | 说明 |
| --- | --- |
| id String(36) / code String(8) | code 唯一，供 `POST /api/auth/join` 与 `POST /api/houses/join` 使用。**v1.13.12 第 1 项**：新码 6 位 Crockford Base32（存量 4 位码有效期内照常校验），列声明由 `String(4)` 放宽到 `String(8)` 仅作容量预留——SQLite 不强制 `VARCHAR` 长度，旧库**零迁移** |
| house_id String(36) | 所属家庭 |
| used_count / max_uses Integer | 使用次数 / 上限 |
| expires_at / created_at datetime | 过期与创建时间 |

并发安全：used_count 自增走条件 UPDATE，rowcount==1 才继续建号/入会。

### 15. house_activity_logs（家庭动态流水，v6 新增）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| house_id / actor_id String(36) | 家庭 / 操作者 |
| action String | 动作类型 |
| summary String | 摘要文本 |
| created_at datetime | |

只追加不修改；支撑 `GET /api/houses/{id}/activity` 家庭动态页。

### 16. house_ai_config（家庭 AI 配置，v7 新增）

| 字段 | 说明 |
| --- | --- |
| house_id String(36) PK | 一户一行，外键引用 houses(id)，ON DELETE CASCADE |
| config_json TEXT NOT NULL | JSON blob：providers（含 **api_key 原文**）/ models / 默认模型 |
| ai_daily_quota Integer nullable | **v9 新增**：家庭每日 AI 调用上限；`NULL` = 用环境变量 `AI_DAILY_QUOTA`（默认 100）、`0` = 不限、`>0` = 上限；仅屋主可写 |
| tz_offset_minutes Integer nullable | **v11 新增**：家庭 AI 配额可信日界时区偏移（分钟，`-840..840`；NULL=跟随客户端请求偏移）；屋主写 / 成员只读，`reset_family_tz_offset=true` 清回 NULL |
| updated_at datetime | 最后更新 |
| updated_by String(36) | 最后更新者 |

**安全约束**：api_key 原文只存本表，GET 时掩码返回；**本表不进 `/api/export` 导出包**，防止 Key 随备份外泄。仅屋主可写。

### 17. inventory_sessions（盘点任务，v8 新增，A 组）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| house_id String(36) | FK → houses.id，ON DELETE CASCADE |
| space_id String(36) | **无外键**（空间删除不销毁盘点历史，对齐 items.space_id）；一次盘点对一个空间，是「同空间最近 closed」差异查询的落点 |
| title String(200) | 盘点标题 |
| status String(20) 默认 "active" | active / closed |
| due_date String(10) nullable | 日历日期 `YYYY-MM-DD`（可空：不设到期则不参与逾期） |
| created_by / created_at | 发起人 / 时间 |
| closed_by / closed_at | 关闭人 / 时间（nullable） |
| note Text nullable | 备注 |

索引：`(house_id, status)`、`(house_id, space_id, status)`。

### 18. inventory_assignments（盘点分派快照，v8 新增，A 组）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| session_id String(36) | FK → inventory_sessions.id，ON DELETE CASCADE |
| house_id String(36) | |
| assignee_user_id String(36) | 被分派成员 |
| space_id String(36) | **无外键**（空间删除不销毁快照历史） |
| expected_item_ids Text | 创建分派那一刻的物品 id 快照（JSON 数组）；之后物品增删改移只影响实时表，**进度与差异一律按快照算** |
| total_count / found_count / missing_count Integer | 快照总数 / 已找到 / 缺失（服务端事务维护） |
| skipped_count Integer | **v8 新增**：借出中物品计入 skipped，不占 found_count |
| status String(20) 默认 "pending" | pending / done |
| started_at / completed_at datetime nullable | 开始 / 完成时间 |

唯一索引 `(session_id, assignee_user_id, space_id)` + `(session_id)`。

### 19. inventory_checks（盘点三态确认，v8 新增，A 组）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| assignment_id String(36) | FK → inventory_assignments.id，ON DELETE CASCADE |
| session_id String(36) | |
| item_id String(36) | **无外键**（快照物品删除后仍保留） |
| result String(20) | present / missing / skipped |
| checked_by / checked_at | 确认人 / 时间 |
| note Text nullable | 备注 |

唯一索引 `(assignment_id, item_id)`——重复扫码 upsert 覆盖，保留最后一次结果；另 `(assignment_id)`、`(item_id)`。

### 20. item_loans（借出主单，v8 新增，B 组）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| house_id String(36) | |
| item_id String(36) | **无外键**（物品删除业务取消，不删历史） |
| borrower_user_id String(36) nullable | 家庭成员借用人为其 id；外部借用人为空（名字快照到 `borrower_name_snapshot`） |
| borrower_name_snapshot String(100) | 借用人名字快照 |
| quantity Integer | 借出总数 |
| returned_quantity Integer 默认 0 | 汇总冗余（服务端事务维护） |
| loaned_at datetime | 借出时间 |
| due_date String(10) nullable | 日历日期 `YYYY-MM-DD`，**无 due_at** |
| returned_at datetime nullable | 全部归还时间 |
| loaned_by String(36) | 经办人 |
| status String(20) 默认 "active" | active / returned / cancelled |
| note Text nullable | 备注 |

索引：`(house_id, status, due_date)`、`(borrower_user_id, status)`。**借出/归还不写 `quantity_logs`、不直接改 `items.quantity`**；可用量由服务端实时计算。

### 21. loan_lines（借出明细行，v8 新增，B 组）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| loan_id String(36) | FK → item_loans.id，ON DELETE CASCADE |
| item_id String(36) | |
| quantity Integer | 本行数量（serial 型一行一件 quantity=1；qty 型一行一批） |
| returned_quantity Integer 默认 0 | 本行已还数量 |
| status String(20) 默认 "active" | active / returned / damaged / lost；qty 型部分归还出现混合结果时按结果拆行，单行只承载一种结果 |
| returned_at / returned_by | 归还时间 / 归还人（nullable） |
| note Text nullable | 备注 |

索引 `(loan_id)`。

### 22. loan_events（借出事件流水，v8 新增，B 组）

| 字段 | 说明 |
| --- | --- |
| id PK | |
| loan_id String(36) | FK → item_loans.id，ON DELETE CASCADE |
| line_id String(36) nullable | 事件关联行 |
| event_type String(20) | created / returned / extended / cancelled / lost |
| actor_user_id String(36) | 操作人 |
| quantity Integer 默认 0 | 本事件数量 |
| note Text nullable | 备注 |
| created_at datetime | 时间 |

索引 `(loan_id)`。**只追加不修改**（追责与回放）；借出/归还只记本表，不写 `quantity_logs`。

### 23. ai_daily_usage（家庭 AI 日用量，v9 新增）

| 字段 | 说明 |
| --- | --- |
| house_id String(36) | FK → houses.id，ON DELETE CASCADE；与 day 组成联合唯一索引 |
| day String(10) | `YYYY-MM-DD`：家庭可信时区自然日（v1.13.0，schema v11；家庭未配置时回落客户端 `tz_offset_minutes`，缺省/旧客户端为 UTC 自然日） |
| used Integer 默认 0 | 当日转发前原子预占的调用数（上游失败 / 解析失败扣回） |

唯一索引 `(house_id, day)`。读写口径：`POST /api/ai/proxy` 转发前条件 UPSERT 原子预占（`used < limit` 才 +1），失败 `_release_quota` 扣回，429 由预占 rowcount=0 触发并带 `X-Tidy-Rate-Reason: quota` 头；上限读 `house_ai_config.ai_daily_quota`。`GET /api/houses/{id}/ai-config` 回传 `ai_daily_used`（当日已用）。本表仅供配额判定，不进导出包。

### 24. item_documents（物品文档附件，v10 新增）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | PK | uuid，同时作为 `documents/<uuid>.<ext>` 落盘名 stem |
| item_id | **FK → items.id, ondelete CASCADE** | 所属物品 |
| house_id | String(36) | 冗余家庭归属，随物品/空间跨家庭移动同步 |
| filename | String(200) | 内部落盘文件名（不对外暴露） |
| original_name | String(255) | 上传原始文件名 |
| display_name | String(255) nullable | 用户自定义展示名；NULL/空串回落 `original_name`；下载头用此名 |
| mime | String(80) | 魔数白名单：jpeg / png / webp / pdf |
| size | Integer | 字节数，单文件 ≤ 20MB；每件物品 ≤ 3 个 |
| uploaded_by | String(36) | 上传用户 id |
| created_at | DateTime | 上传时间 |

附件**原样直存**（`path.write_bytes(data)`），不压缩、不重编码、不剥 EXIF；软删 / 删空间不动附件，仅 `DELETE /api/items/{id}?permanent=true` 清理行与磁盘文件。

### 25. house_barcode_config（家庭公用扫码源配置，v10 新增）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| house_id | **PK, FK → houses.id, ondelete CASCADE** | 一户一行 |
| config_json | Text | JSON blob（主/备国内源、国际四库/UPC 开关、4 个源 Key） |
| updated_at | DateTime | 更新时间 |
| updated_by | String(36) | 最后修改者 |

读端点所有 Key 脱敏为 `"******"`；**`house_barcode_config` 与 `house_ai_config` 均永不进导出包**。

### 26. idempotency_keys（幂等键，v1.13.11 新增）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | **PK** String(36) | UUID |
| user_id | String(36) | 调用者用户 id（幂等域维度之一） |
| endpoint | String(60) | 端点标识（含资源维度，如 `items.quantity:<item_id>`） |
| key | String(64) | 客户端 `Idempotency-Key`（去空白后 1~64 位可见 ASCII） |
| response_snapshot | Text | 首次响应的 JSON 快照（含状态码），重放直接回放 |
| created_at | DateTime | 写入时间；TTL 7 天，下次写入时顺手清理过期行 |

唯一约束 `uq_idem_user_ep_key (user_id, endpoint, key)`；索引 `idx_idem_created (created_at)`。表由 `create_all` 首启自动补建（旧库零迁移）；**不进导出包**。

## 外键与级联汇总

| 外键 | ondelete | 备注 |
| --- | --- | --- |
| spaces.house_id → houses.id | CASCADE | 删家庭级联删空间（DB 级） |
| item_attributes.item_id → items.id | CASCADE | 删物品级联删属性值（DB 级） |
| inventory_sessions.house_id → houses.id | CASCADE | 删家庭级联删盘点会话（DB 级） |
| inventory_assignments.session_id → inventory_sessions.id | CASCADE | 删会话级联删分派（DB 级） |
| inventory_checks.assignment_id → inventory_assignments.id | CASCADE | 删分派级联删确认（DB 级） |
| loan_lines.loan_id → item_loans.id | CASCADE | 删借出主单级联删明细行（DB 级） |
| loan_events.loan_id → item_loans.id | CASCADE | 删借出主单级联删事件流水（DB 级） |
| ai_daily_usage.house_id → houses.id | CASCADE | 删家庭级联删当日用量（DB 级） |
| house_barcode_config.house_id → houses.id | CASCADE | 删家庭级联删扫码源配置（DB 级） |
| house_memberships.house_id → houses.id | CASCADE | 删家庭级联删成员关系（DB 级） |
| house_memberships.user_id → users.id | CASCADE | 删用户级联删成员关系（DB 级） |
| house_invites.house_id → houses.id | CASCADE | 删家庭级联删邀请码（DB 级） |
| house_activity_logs.house_id → houses.id | CASCADE | 删家庭级联删动态日志（DB 级） |
| house_ai_config.house_id → houses.id | CASCADE | 删家庭级联删 AI 配置（DB 级） |

其余关联（items↔house/space、categories↔subcategories、绑定表等）**没有数据库级外键**，一致性全部由路由层代码维护（先查后改、批量置 null、级联 delete 语句等）。`PRAGMA foreign_keys=ON` 只影响上述十四条真实外键（`item_documents.item_id` 不建 DB 级 FK，由路由层维护）。

**边界（v1.13.12 第 13 项）**：DB 级外键只覆盖上表 14 条——`PRAGMA foreign_keys=ON` 生效时由 SQLite 在 `ondelete=CASCADE` 下完成级联，应用层不应重复删除；其余关联（`items`↔`house`/`space`、分类树、绑定表、借单/盘点/文档的引用列等）**没有任何 DB 级约束**，一致性一律由路由层显式维护（先查后改、批量置 null、级联 delete 语句），删父行前不清理就会留下孤儿行。新增表请二选一并写进本节：挂 FK（删父行交给 SQLite）或不挂 FK（路由层负责清理）。


## 迁移机制

见 `server/app/migrations.py`，启动时（FastAPI lifespan）自动执行：

1. `Base.metadata.create_all` —— 新库直接建全部表；旧库只补缺的表（create_all 幂等）。
2. 读 `PRAGMA user_version` 与代码内 `SCHEMA_VERSION`（当前为 **11**）比较：
   - 新库（user_version=0 且为空）：建表后直接写 `user_version = SCHEMA_VERSION`；
   - 旧库且版本落后：**先自动备份** `tidy.db.pre-vN-<时间戳>.bak`（保留最近 3 份，旧的删除），再按版本号顺序执行 `_migrations()` 中注册的迁移函数，最后写 user_version。已注册迁移：
     - v2：categories 加 `description` 列；
     - v3：items 加 `original_space_id` / `original_house_id` 回收站原位置列；
     - v4：新增 `quantity_logs` 数量流水表；
     - v5：spaces/items 加 `short_code` 列 + `(house_id, short_code)` 联合唯一索引；
     - v6：users 加 `token_version`，兜底建 `house_memberships` / `house_invites` / `house_activity_logs` 三表，幂等回填 owner membership；
     - v7：users 加 `avatar_file`，兜底建 `house_ai_config` 表；
     - v8：`items` 加 `tracking_mode`（默认 `qty`，回填存量行），兜底建 `inventory_sessions` / `inventory_assignments` / `inventory_checks` / `item_loans` / `loan_lines` / `loan_events` 六表；
     - v9：兜底建 `ai_daily_usage` 表（`(house_id, day)` 唯一索引）与 `house_ai_config` 加 `ai_daily_quota` 列（`INTEGER NULL`：`NULL` = 用环境变量 `AI_DAILY_QUOTA` 默认 100、`0` = 不限、`>0` = 上限）。备份文件名 `tidy.db.pre-v9-<时间戳>.bak`。
     - v10：兜底建 `item_documents` 表、`house_barcode_config` 表，给 `spaces` 加 `is_box`（布尔默认 0，存量行回填 0）与 `box_no`（nullable）两列。备份文件名 `tidy.db.pre-v10-<时间戳>.bak`；导出格式同步升 **v4**（`TABLES` 17 张，含 `item_documents`，不含两张含 Key 表；zip 打包 `documents/`，解压预算 800MB / 4000 条）。
     - v11：`house_ai_config` 加 `tz_offset_minutes` 列（`INTEGER NULL`：NULL=跟随客户端请求偏移，正值=UTC+，范围 -840..840）。备份文件名 `tidy.db.pre-v11-<时间戳>.bak`。
     - v12：四项**各独立幂等迁移函数**——`items.deleted_at`（软删时间，与 updated_at 解耦）、`quantity_logs.actor_id`（流水操作者，历史行 NULL 兼容）、`house_memberships.is_default`（+ 从 `houses.is_default=1` 回填 owner membership）、`items.price` 浮点元 → 整数分（`typeof(price) IN ('real','text')` 的行 `CAST(ROUND(price*100) AS INTEGER)` 回填，已转整数的行不再乘）+ `items.currency` 列。备份文件名 `tidy.db.pre-v12-<时间戳>.bak`。
3. 迁移日志以 `[migrate]` 前缀打印到 stdout，`docker logs tidy | grep migrate` 可查。

## 与 NestBack 客户端 schema 的差异

- 主键保持 TEXT uuid（客户端生成，服务端沿用），`POST /api/items` 允许客户端自带 id。
- `imagePath` → `image_file`（存服务端文件名，原图 `<uuid>.webp`；历史 `<uuid>.jpg` 仍可读取）。
- 分类/标签/属性由 NestBack v17 的语义延续：全局共享、name 唯一，不再按 house 隔离。
- 新增 `users` 表与各业务表 `owner_id` 预留列。
