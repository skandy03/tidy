# tidy REST API 参考

适用版本：schema **v7**（镜像版本 tag 见 GitHub Releases；服务端 `/api/health` 返回实际版本）。所有路径均以 `/api` 为前缀，JSON 请求/响应（除登录与图片上传外）。完整可交互文档由服务端自动生成：`http://<NAS_IP>:8630/docs`（Swagger UI）。

> 镜像 tag 自 S0-B2 起不再固定为 `0.1.0`：正式发版由版本 tag 驱动，镜像 tag = 去掉 `v` 的发布版本号（如 `1.9.9`）；仅手动 dispatch 触发时回退到 `main.py` 的 `version` 字段。

## 认证

除 `GET /api/health`、注册（`POST /api/auth/register`）、登录（`POST /api/auth/login`）外，**所有端点都需要 JWT**。登录/注册后拿到 token，后续请求带上：

```
Authorization: Bearer <access_token>
```

- token 由 HS256 签名，`sub` 为用户 id，有效期 **30 天**（`TOKEN_EXPIRE_DAYS = 30`）。
- 密码使用 bcrypt 哈希存储。
- SECRET_KEY 来源优先级：环境变量 `SECRET_KEY` > `${TIDY_DATA_DIR:-/app/data}/.secret_key`（容器首启自动生成）> 本地开发随机（重启失效）。密钥变化会使所有已发 token 失效。

### 认证错误码（HTTP 401）

| detail | 场景 |
| --- | --- |
| `未登录` | 请求未携带 Authorization 头 |
| `登录已过期，请重新登录` | token 过期 / 签名无效 / 格式错误（PyJWT 校验失败统一返回此文案） |
| `用户不存在` | token 合法但 `sub` 对应的用户已被删除 |

响应头带 `WWW-Authenticate: Bearer`。其他常见错误码：`400` 参数/校验错误、`403` 注册已关闭、`404` 资源不存在、`413` 上传超限。

## 首用户注册制

`POST /api/auth/register` 仅当 `users` 表为空时放行（第一个注册的用户即管理员）。之后一律返回 `403 {"detail": "系统已初始化，注册已关闭"}`。后续新增账号需在服务器侧处理（家庭自用模型）。

---

## meta

| 方法 | 路径 | 认证 | 说明 |
| --- | --- | --- | --- |
| GET | `/api/health` | 否 | 健康检查，返回 `{"status": "ok"}`。容器 HEALTHCHECK 即打此端点。 |

## auth（认证）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/auth/register` | 首用户注册，返回 `201` + `TokenOut` |
| POST | `/api/auth/login` | 登录，返回 `TokenOut` |
| GET | `/api/auth/me` | 当前用户信息 |

**POST /api/auth/register**（`application/json`）

```json
{ "username": "admin", "password": "secret123", "email": "a@b.c", "nickname": "阿明" }
```

- `username`：2~50 字符（否则 `400`）；`password`：至少 6 位（否则 `400`）；`email`/`nickname` 可选，nickname 缺省取 username。
- 成功 `201`：`{"access_token": "...", "token_type": "bearer"}`

**POST /api/auth/login** — 注意是 **OAuth2 form-data**（`application/x-www-form-urlencoded`），不是 JSON：

```
username=admin&password=secret123
```

- 用户名或密码错误：`401 {"detail": "用户名或密码错误"}`
- 成功：`{"access_token": "...", "token_type": "bearer"}`

**GET /api/auth/me** → `{"id", "username", "email", "nickname", "created_at"}`

## houses（家庭）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses` | 列出全部家庭（按 created_at 升序） |
| POST | `/api/houses` | 创建家庭，`201`。**自动创建 pending/trash/recycle 三个特殊空间**（待整理 / 垃圾桶 / 回收站） |
| GET | `/api/houses/{house_id}` | 单个家庭 |
| PUT | `/api/houses/{house_id}` | 改名 / 设默认 |
| DELETE | `/api/houses/{house_id}` | **物理删除**（非软删）：其下 spaces 级联删除、items 全部删除，并清理涉及的图片三档文件 |

请求体（POST/PUT）：`{"name": "我的家", "is_default": false}`；`name` 去首尾空白后不能为空。设 `is_default: true` 时其他家庭的默认标记被清除。

响应：`{"id", "name", "is_default", "created_at", "updated_at"}`

### v6 新增：家庭成员 / 邀请 / 屋主转移（家庭私有）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses/{house_id}/members` | 列出家庭成员 |
| POST | `/api/houses/{house_id}/invites` | 创建邀请码 |
| GET | `/api/houses/{house_id}/invites/{code}` | 邀请码详情（加入前预览） |
| DELETE | `/api/houses/{house_id}/invites/{code}` | 撤销邀请 |
| DELETE | `/api/houses/{house_id}/leave` | 当前用户自助退出家庭 |
| POST | `/api/houses/{house_id}/transfer-owner` | 屋主转移（仅当前屋主） |
| GET | `/api/houses/{house_id}/activity` | 家庭动态流水 |

成员/邀请/退出/转移均为 **v6 起新增**，`house_memberships` / `house_invites` / `house_activity_logs` 三表支撑。配套的邀请码入口在 auth/houses 两处：`POST /api/auth/join`（凭邀请码注册首个账号，**无需登录**）、`POST /api/houses/{house_id}/join`（已登录用户凭邀请码加入家庭）。

### v7 新增：家庭 AI 配置（Key 只存服务端）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses/{house_id}/ai-config` | 读取家庭 AI 配置（成员可读，Key 掩码） |
| PUT | `/api/houses/{house_id}/ai-config` | 写入配置（仅屋主） |
| POST | `/api/houses/{house_id}/ai-config/test` | 用当前配置试连（仅屋主） |
| POST | `/api/ai/proxy` | 家庭 AI 代理转发（成员可用，服务端持 Key） |

家庭 AI 的 providers/models/默认模型以 JSON blob 存在 `house_ai_config.config_json`，**含 api_key 的原文只在服务端**；GET 返回时对 Key 掩码。该表**不进 `/api/export` 导出包**（防止 Key 随备份外泄）。

## spaces（空间，树形）

空间是平铺存储 + `parent_id` 组树；顶级空间（房间）`parent_id = null`。`type` 取值：`room / container / sub_container / pending / trash / recycle`，后三种为特殊空间。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/spaces?house_id=&parent_id=` | 列表查询，两个过滤参数均可省略。返回平铺列表，客户端自行组树 |
| POST | `/api/spaces` | 创建空间，`201` |
| PUT | `/api/spaces/{space_id}` | 更新（改名/图标/父空间等） |
| POST | `/api/spaces/{space_id}/move-house` | **跨家庭整树转移**（v1.7.21）：子树空间 + 其中物品一并换 `house_id` |
| DELETE | `/api/spaces/{space_id}` | 删除空间及其全部后代空间 |

**POST /api/spaces** 请求体：

```json
{
  "house_id": "必填",
  "name": "客厅柜子",
  "type": "container",
  "icon": null,
  "image_file": null,
  "parent_id": null,
  "position": null,
  "default_category_id": null
}
```

校验：家庭不存在 → `404`；`type` 是特殊类型 → `400 不能手动创建特殊空间`；名称为空 → `400`；`parent_id` 无效或跨家庭 → `400 父空间无效`。

**PUT /api/spaces/{space_id}** 特殊行为：

- 特殊空间不可改类型、任何空间不可改为特殊类型（均 `400`）。
- 移动父空间时有**防成环校验**：不能把自己挂到自己（或自己的后代）下面，返回 `400 不能移动到自己的子空间下`。

**DELETE /api/spaces/{space_id}** 特殊行为：

- 特殊空间不可删除（`400 特殊空间不可删除`）。
- 后代空间**级联删除**；其中的物品**自动移入该家庭的回收站空间**（不丢数据），物品本身保留。

**POST /api/spaces/{space_id}/move-house**（v1.7.21）请求体：

```json
{ "house_id": "目标家庭 id" }
```

- 整树转移：目标空间及其**全部后代空间**与**子树内全部物品**的 `house_id` 一并改为目标家庭（`space_id`/`parent_id` 结构不动）。
- 校验：空间不存在 → `404`；目标家庭不存在 → `404 目标家庭不存在`；该空间在当前家庭 → `400 空间已属于该家庭`；特殊空间（待整理/垃圾桶/回收站）→ `400 特殊空间不支持跨家庭转移`；祖先链或子树内含特殊空间 → `400 子树内含特殊空间，不支持跨家庭转移`。
- 物品的 `default_category_id` 保持不变（分类为 v17 全局唯一语义，跨家庭依然有效）。
- 响应：`{"spaces": 转移空间数, "items": 转移物品数}`。

## items（物品）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/items?house_id=&space_id=` | 列表（按 created_at 倒序），过滤参数可省略 |
| GET | `/api/items/attributes?house_id=` | **批量读取属性**：一次带回全部物品的扩展属性（`house_id` 可省略） |
| GET | `/api/items/{item_id}` | 单个物品 |
| POST | `/api/items` | 创建物品，`201` |
| PUT | `/api/items/{item_id}` | 全字段覆盖更新 |
| POST | `/api/items/{item_id}/quantity` | **原子数量增减** |
| POST | `/api/items/{item_id}/move` | 移动物品到目标空间 |
| PUT | `/api/items/{item_id}/attributes` | 整体替换物品自定义属性 |
| GET | `/api/items/{item_id}/attributes` | 读取物品自定义属性 |
| DELETE | `/api/items/{item_id}?permanent=false` | 默认软删进回收站；`permanent=true` 物理删除 |

**POST /api/items** 关键字段（完整字段见 `schemas.ItemIn`）：

```json
{
  "id": "可选，客户端生成 uuid 时传入；不传服务端生成",
  "house_id": "必填",
  "space_id": "必填，空间不存在返回 404",
  "name": "必填，去空白后不能为空",
  "quantity": 1,
  "unit": "个",
  "price": null,
  "expire_date": null,
  "shelf_life": null,
  "category": null, "category_id": null, "subcategory_id": null,
  "tags": "逗号拼接字符串（对齐客户端逻辑）",
  "image_file": "服务端上传接口返回的 original 文件名",
  "min_stock": null, "barcode": null, "brand": null, "color": null,
  "storage_method": null, "opened_date": null, "purchase_date": null,
  "warranty_months": null, "production_date": null, "note": null,
  "custom_attributes": null,
  "creator_id": "可选，缺省取当前用户 id"
}
```

注意：`house_id` 只做存储，服务端不校验其存在性（仅校验 `space_id`）。

**PUT /api/items/{item_id}**：对 name/quantity/unit/price/日期/分类/标签/图片/备注等全部业务字段做整体覆盖（last-write-wins，以客户端 `updated_at` 判新的约定由调用方保证）；`space_id` 非空时更新；服务端自动记 `modifier_id`。`space_id` 更新前校验**目标空间必须属于该物品当前家庭**，跨家庭 → `400 目标空间不属于该物品所在家庭`（跨家庭移动只走 `/move` 端点，v1.7.21 起强制）。

**POST /api/items/{item_id}/quantity** 请求体 `{"delta": -1}`：

- `delta = 0` → `400 delta 不能为 0`。
- 服务端单事务内计算 `quantity + delta`，**防多端并发丢失更新**。
- **负向增减且结果 ≤ 0 时**：物品自动移入该家庭的垃圾桶空间（trash），且 `quantity` 重置为 `1`（对齐 NestBack 语义）。垃圾桶空间缺失时只重置数量。

**POST /api/items/{item_id}/move** 请求体 `{"space_id": "目标空间", "house_id": "可选"}`：目标空间不存在 → `404`。物品 `house_id` 会随目标空间所属家庭更新（支持跨家庭移动）。

**PUT /api/items/{item_id}/attributes** 请求体：

```json
{ "attributes": [ { "attribute_id": "...", "value": "..." } ] }
```

整体替换（先删后插，对齐客户端模式）。两个接口响应均为 `[{"item_id", "attribute_id", "value"}]`。

**DELETE /api/items/{item_id}?permanent=true** 特殊行为：

- 默认（`permanent=false`）：**软删除**——把物品 `space_id` 改为该家庭回收站空间的 id，数据不删。
- `permanent=true`：**物理删除**（`item_attributes` 级联删除），并做图片**引用计数检查**：若还有其他物品复用同一 `image_file`（复制/拆分物品场景），则不清文件；引用为 0 时删除 `images/`、`medium/`、`thumbs/` 三档文件。

## categories / subcategories（分类）

分类为 v17 语义：**name 全局唯一**（不再按家庭隔离），`house_id` 字段仅记录不隔离。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/categories` | 按 sort_order, created_at 排序 |
| POST | `/api/categories` | `{"name", "icon"?, "sort_order"?}`，重名 `400 分类已存在` |
| PUT | `/api/categories/{category_id}` | 同上，校验重名时排除自身 |
| DELETE | `/api/categories/{category_id}` | 级联：删除其 subcategories 与 category_attributes 绑定；引用该分类的物品 `category_id/subcategory_id` 置 null（物品冗余的 `category` 名称字符串保留） |
| GET | `/api/subcategories?category_id=` | 二级分类列表 |
| POST | `/api/subcategories` | `{"category_id", "name", "sort_order"?}`；分类不存在 `404`；（category_id, name）重复 `400` |
| DELETE | `/api/subcategories/{subcategory_id}` | 引用物品的 `subcategory_id` 置 null |

## tags（标签）

同样为 v17 语义：`name` 全局唯一。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/tags` | 列表 |
| POST | `/api/tags` | `{"name", "sort_order"?}`，重名 `400` |
| PUT | `/api/tags/{tag_id}` | 更新 |
| DELETE | `/api/tags/{tag_id}` | 只删记录。`items.tags` 是逗号拼接冗余串，串内残留由客户端下次编辑时自清 |

## attributes（自定义属性）与分类绑定

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/attributes` | 列表 |
| POST | `/api/attributes` | `{"name", "type"="text", "hint"?, "options"?, "required"=false, "sort_order"?}`；`options` 为 JSON 数组字符串；`type` 如 text/number/date/select；重名 `400` |
| PUT | `/api/attributes/{attribute_id}` | 更新 |
| DELETE | `/api/attributes/{attribute_id}` | 级联删除 category_attributes 绑定与 item_attributes 值 |
| GET | `/api/attributes/bind/{category_id}` | 该分类绑定的属性列表（按绑定 sort_order） |
| PUT | `/api/attributes/bind/{category_id}` | **整体替换**该分类的属性绑定 |

**PUT /api/attributes/bind/{category_id}** 请求体 `{"category_id": "...", "attribute_ids": ["id1", "id2"]}`——按数组顺序写绑定 sort_order；注意路径参数才是生效的 category_id，body 中 `category_id` 字段服务端未使用。

## notifications（应用通知）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/notifications?unread_only=false` | 列表（created_at 倒序）；`unread_only=true` 只看未读 |
| POST | `/api/notifications` | `{"title", "body", "type"="expire", "item_id"?}`，`201` |
| PUT | `/api/notifications/{notification_id}/read` | 标记单条已读 |
| PUT | `/api/notifications/read-all` | 全部标记已读，`204` |
| DELETE | `/api/notifications/{notification_id}` | 删除单条 |

`item_id` 为纯字符串引用（无外键，对齐原设计）。

## images（图片）

三档存储：`images/<uuid>.webp` 原图、`medium/<uuid>_m.webp` 1080px 详情、`thumbs/<uuid>_t.webp` 200px 缩略图（**全档位统一 WebP**；历史数据仍可能是 `.jpg` 原图，读取时按 stem 兼容）。文件名由**服务端 uuid4 生成**，客户端只存返回的文件名。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/images/upload` | multipart 字段 `file`，`201` |
| GET | `/api/images/original/{filename}` | 原图（webp/jpeg/png 按扩展名判断） |
| GET | `/api/images/medium/{filename}` | 1080px WebP |
| GET | `/api/images/thumb/{filename}` | 200px WebP |

**POST /api/images/upload** 特殊行为：

- 大小上限 **10MB**，超限 `413 图片超过 10MB`；空文件 `400`。
- 服务端 Pillow 处理：`exif_transpose` 方向兜底（防 90° 裂图）→ 转 RGB → 原图存 WebP q88；再以 LANCZOS 缩放生成 medium 1080px WebP q75 与 thumbs 200px WebP q70。**重编码天然剥离 EXIF/GPS 隐私**。历史 `.jpg` 原图保留兼容：派生图缺失时按 stem 查找新旧后缀并从原图懒生成。
- 无法识别的图片 → `400 无法识别的图片文件`。
- 响应：`{"original": "<uuid>.jpg", "medium": "<uuid>_m.webp", "thumb": "<uuid>_t.webp"}`

读取端点**带鉴权**（Flutter 端 CachedNetworkImage 通过 `httpHeaders` 传 Bearer）。文件名含 `/`、`\`、`..` 等 → `400 非法文件名`；文件不存在 → `404 图片不存在`。

## export / import（全量导出导入）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/export?include_images=false` | 全量数据导出 |
| POST | `/api/import?dry_run=true` | 数据导入，**默认只预检** |

**GET /api/export**

- `include_images=false`（默认）：返回 `tidy-export.json`——`{"schema_version": 1, "exported_at", "tables": {...}}`（datetime 序列化为字符串）。
- **导出表范围**（`export.py` 的 `TABLES`）：houses / spaces / items / categories / subcategories / tags / attributes / category_attributes / item_attributes / app_notifications 共 10 张。**安全排除**：`users`（含密码哈希与头像）、`house_ai_config`（含明文 AI Key）、house_memberships / house_invites / house_activity_logs / quantity_logs 均不进导出包——**Key 与凭据不随备份外泄**。
- `include_images=true`：返回 `tidy-export.zip`——`manifest.json` + `images/`、`medium/`、`thumbs/` 三个目录全部文件。

**POST /api/import**

- 上传 JSON 文件或 zip（含 `manifest.json`）；大小上限 **200MB**（`413`）；空文件 / 解析失败 / 缺 `tables` 字段 → `400`。
- `dry_run=true`（默认）：走完整导入流程后 **rollback**，不写任何数据，**图片也不落盘**，只返回"会发生什么"；要真写必须**显式**传 `dry_run=false`。App 的「导入预览」走此模式。
- 整个导入是**一个事务**，任何错误整体回滚（`400 导入失败已回滚：...`）。
- **幂等**：houses/spaces/items 等 10 张表按主键识别已存在的记录（复用不重建），重复导入不会翻倍；复合主键表（如 `item_attributes`）缺任一主键列的行计入 `skipped`，不插入。
- zip 导入时图片按**去掉目录前缀后**的文件名白名单（`[\w.\-]+`）校验并落盘到对应三档目录；非法名字跳过。
- 响应：`{"ok": true, "dry_run", "file", "format": "json|zip", "created": {表: 数}, "reused": {表: 数}, "skipped": {表: 数}, "totals": {表: 数}, "images_written": 数}`（`dry_run=true` 时 `images_written` 是"将会写入"的数量）。

## maintenance（图片 GC）

均需 Bearer JWT，且**仅屋主可用**（owner-only）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/maintenance/image-gc/preview?grace_hours=24` | 预览孤儿文件，不删除 |
| POST | `/api/maintenance/image-gc/run?grace_hours=24` | 手动执行清理（不可撤销） |
| GET | `/api/maintenance/image-gc/image?name=&tier=thumb\|medium` | 读取孤儿图缩略图/中图（**owner-only**，name 必须在当前孤儿清单内，否则 `404`） |

- `grace_hours` 默认 24，范围 `1~720`，越界 → `422`。
- 只处理三档目录中超过宽限期、且 `items` / `spaces` / `users.avatar_file` 都不引用的 `uuid[_m|_t]` 图片；其他文件一律跳过。**S0-B1 起用户头像计入引用集，不会被误清理。**
- 响应：`dry_run, grace_hours, scanned{kind:n}, orphan_count, orphan_bytes, skipped_non_uuid, skipped_recent, orphans[], deleted_count, deleted_bytes`；`orphans[]` 每项含 `name / kind / bytes / path`。
- 服务端定时扫描默认关闭，可用 `TIDY_GC_ENABLED=true` 开启；详见 `docs/DEPLOY.md`。
- 导出与清理并发时，个别图片可能刚好消失：`/api/export?include_images=true` 会静默跳过不可读文件，备份 zip 可能缺图。

## stats（消耗统计）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/stats/consumption?house_id=&days=30&tz_offset_minutes=0` | 按客户端日历日聚合近 N 天消耗，`days` 1~365（越界 422） |

- `tz_offset_minutes`：客户端本地时区偏移（东八区 = 480）。`created_at` 存 UTC，日界与分组按该偏移折算，消除「服务器 UTC、用户东八区」的日期错位。
- 无消耗的日期补 0（客户端可直接画图）。响应：`[{"date": "YYYY-MM-DD", "consumed": 当日消耗数量, "changes": 当日消耗次数}]`。

## books（图书查询，ISBN 扫码）

数据源链、缓存与配额说明见 [README](../README.md#图书查询isbn-扫码录入)。除 `GET /api/books/health` 外均需 JWT；数据源 Key 经 `X-Book-Config` 请求头下发（留空沿用服务端环境变量）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/books/health` | 无鉴权健康检查，仅返回 `{"offline": bool}`（CI smoke 与 NAS 探活用） |
| GET | `/api/books/lookup?isbn=&refresh=0` | ISBN-13 查书（书名/作者/出版社/封面/简介），多源合并 + 缓存；非法 ISBN `400 invalid ISBN-13`；`refresh=1` 跳过缓存 |
| GET | `/api/books/search?q=&limit=20` | 关键词搜书 |
| GET | `/api/books/subject/{subject_id}` | 书目详情，不存在 `404` |
| GET | `/api/books/covers/{name}` | 图书封面文件，不存在 `404` |

缓存与下载的封面落在数据卷 `booksvc/` 子目录（随数据卷一起备份，见 `docs/DATABASE.md`）。

## CORS 说明

服务端 CORS 对 `allow_origins=["*"]` 全开（自托管局域网场景的取舍，源码注释注明外网部署建议反代收紧）。纯 API + App 客户端场景影响有限，但浏览器直连时请知悉。
