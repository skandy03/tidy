# tidy REST API 参考

适用版本：当前客户端 v1.15.1，服务端 schema **v12**（tag 与构建记录见 `docs/RELEASE_STATE.md`；v1.13.8 起 `/api/health` 返回 `version`/`schema_version`/`min_client_version`，`/docs` 与 `/openapi.json` 默认关闭，需 `TIDY_DOCS_ENABLED=1` 开启）。所有路径均以 `/api` 为前缀；除登录（OAuth2 form）、图片/导入上传（multipart）与文件下载（二进制）外为 JSON。完整可交互文档由服务端自动生成：`http://<NAS_IP>:8630/docs`（Swagger UI，需显式开启）。

> 镜像 tag 自 S0-B2 起不再固定为 `0.1.0`：正式发版由版本 tag 驱动，镜像 tag = 去掉 `v` 的发布版本号（如 `1.10.0`）；仅手动 dispatch 触发时回退到 `main.py` 的 `version` 字段。tag-first 流水线：版本 tag 经真容器冒烟通过后才提升为 `latest`。

> **时间字段口径（v1.10.0 起）**：所有时间点字段（`created_at`/`updated_at`/`joined_at`/`expires_at`/`used_at` 等）输出 ISO 8601 UTC `Z`（如 `2026-12-16T08:30:00.123456Z`）；日历日期字段（`purchase_date`/`production_date`/`expire_date`/`opened_date`）保持 `YYYY-MM-DD`，不做时区换算。CAS 的 `expected_updated_at` 兼容 naive / `Z` / `±hh:mm` 三种输入。详见 [TIMEZONE_ASSESSMENT.md](TIMEZONE_ASSESSMENT.md) 第 5 节。

## 认证

公开端点：`GET /api/health`、`GET /api/auth/status`、`GET /api/books/health`，以及注册 / 登录 / 邀请码注册（`POST /api/auth/register`、`POST /api/auth/login`、`POST /api/auth/join`）。**其余所有端点都需要 JWT**。注册 / 登录 / 加入成功后拿到 token，后续请求带上：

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

响应头带 `WWW-Authenticate: Bearer`。v1.13.8 起所有响应带 `X-Content-Type-Options: nosniff` / `X-Frame-Options: DENY` / `Referrer-Policy: no-referrer`；`Cache-Control` 默认 `no-store`，v1.13.9 起图片三档（`/api/images/{original,medium,thumb}/…`）与文档下载（`GET /api/documents/{id}`）改 `private, max-age=86400, immutable`；v1.13.13 第 10 项（B6）把图片三档收紧为 `private, max-age=60`（废图缓存不再长期驻留），文档下载维持 `86400, immutable`；`429` 登录/邀请码类补 `Retry-After: 300`，v1.13.9 起 AI 配额类 `Retry-After` 指向家庭本地次日 0 点；`422` 只回 `loc`+`msg`（剥 `input` 防密码/Key 回显）；锁库映射 `409 {"detail": "数据库繁忙，请稍后重试"}`、只读目录映射 `503`。其他常见错误码：`400` 参数/校验错误、`403` 注册已关闭 / 角色无编辑或屋主权限、`404` 统一文案 `资源不存在或无权访问`（非成员也按 404 处理，不透露家庭存在性）、`409` CAS 冲突（`expected_updated_at` 不匹配）、资源已存在或名称冲突（v1.13.13 第 11 项：重复 id / 同名 / 短码撞车）或数据库繁忙、`413` 上传超限、`422` 参数范围越界。客户端请求统一带 `X-Tidy-Client-Version`。

## 首用户注册制

`POST /api/auth/register` 仅当 `users` 表为空时放行（第一个注册的用户即管理员）。之后一律返回 `403 {"detail": "系统已初始化，注册已关闭"}`。后续新增账号走邀请制（v6 起）：未登录用户凭码 `POST /api/auth/join`（建号 + 入家庭一步完成），已登录用户凭码 `POST /api/houses/join`（body `{"invite_code"}`；邀请码自带家庭、路径不带 house_id）。邀请码由屋主在家庭页生成；校验失败按 IP 限速（5 次锁定 5 分钟）。**v1.13.11 用户名归一化（第 7 项）**：注册与邀请码注册先 strip 再判长度与唯一性，唯一性/登录查找精确匹配优先、未命中按 casefold 兜底，撞归一化重名 → `400 用户名已被使用`。

---

## meta

| 方法 | 路径 | 认证 | 说明 |
| --- | --- | --- | --- |
| GET / HEAD | `/api/health` | 否 | 健康检查，返回 `{"status": "ok", "version": "1.15.1", "schema_version": 12, "min_client_version": "1.15.0"}`。容器 HEALTHCHECK 与 HEAD 型监控均可打此端点。 |

## auth（认证）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/auth/status` | 公开：系统是否已初始化，`{"initialized": bool}`（App 连接页三入口依据） |
| POST | `/api/auth/register` | 首用户注册，返回 `201` + `TokenOut` |
| POST | `/api/auth/login` | 登录，返回 `TokenOut` |
| POST | `/api/auth/join` | 邀请码注册（建号 + 入家庭），无需登录，返回 `201` + `TokenOut` |
| GET | `/api/auth/me` | 当前用户信息 |
| PUT | `/api/auth/me/avatar` | v7：设置服务端头像，`{"original": "<upload 返回的 original 文件名>"}` |
| DELETE | `/api/auth/me/avatar` | v7：清空头像，回退首字母 |
| PUT | `/api/auth/password` | v1.13.6：自助改密，`{"old_password", "new_password"}`；成功后旧 token 立刻失效 |
| POST | `/api/auth/revoke-all` | v1.13.6：撤销本用户全部会话（bump `token_version`） |

**POST /api/auth/register**（`application/json`）

```json
{ "username": "admin", "password": "secret123", "email": "a@b.c", "nickname": "阿明" }
```

- `username`：2~50 字符（否则 `400`）；`password`：至少 6 位且不超过 72 UTF-8 字节（bcrypt 上限，否则 `400`）；`email`/`nickname` 可选，nickname 缺省取 username。
- 成功 `201`：`{"access_token": "...", "token_type": "bearer"}`

**POST /api/auth/login** — 注意是 **OAuth2 form-data**（`application/x-www-form-urlencoded`），不是 JSON：

```
username=admin&password=secret123
```

- 用户名或密码错误：`401 {"detail": "用户名或密码错误"}`；v1.13.6 起按 IP 维度连续失败 5 次锁 5 分钟，锁定期内一律 `429 {"detail": "尝试次数过多，请 5 分钟后再试"}`（含正确密码），成功登录清零计数；**v1.13.7 起账号维度同样限流**（同一账号跨 IP 连续失败 5 次锁 5 分钟，防换 IP 撞库）。
- **客户端 IP 口径（v1.13.7 起可信代理）**：默认完全忽略 `X-Forwarded-For`，直接取连接 IP；仅当环境变量 `TIDY_TRUST_PROXY` 开启（`1/true/yes`）且连接来源在 `TIDY_TRUSTED_PROXIES`（默认 `127.0.0.1,::1`）白名单内时，才解析 `X-Forwarded-For` 并从右往左取首个不在白名单内的地址作为客户端 IP（反代直传的伪造头无法绕过限流）。未配置反代时保持默认即可。
- 成功：`{"access_token": "...", "token_type": "bearer"}`

**POST /api/auth/join**（`application/json`，无需登录）

```json
{ "invite_code": "AB3CD7", "username": "mom", "password": "secret123", "nickname": "妈妈" }
```

- 邀请码无效 / 过期 / 次数用完 → `400`，连续失败按 IP + 账号双维限速；用户名重复 → `400`。
- 成功 `201`：建用户 + 写 `house_memberships`（角色取邀请码的 `editor` / `viewer`）并直接返回 `TokenOut`。

**GET /api/auth/me** → `{"id", "username", "email", "nickname", "avatar_file", "created_at"}`（`avatar_file` 为 v7 服务端头像文件名，null 时客户端回退首字母）

## houses（家庭）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses` | 列出**我是成员**的家庭（按 created_at 升序；v6 起按 membership 过滤） |
| POST | `/api/houses` | 创建家庭，`201`。**自动创建 pending/trash/recycle 三个特殊空间**（待整理 / 垃圾桶 / 回收站） |
| GET | `/api/houses/{house_id}` | 单个家庭 |
| PUT | `/api/houses/{house_id}` | 改名 / 设默认 |
| DELETE | `/api/houses/{house_id}` | **物理删除**（非软删）：其下 spaces 级联删除、items 全部删除，并清理涉及的图片三档文件 |

请求体（POST/PUT）：`{"name": "我的家", "is_default": false}`；`name` 去首尾空白后不能为空。设 `is_default: true` 时其他家庭的默认标记被清除。

响应（HouseOut）：`{"id", "name", "is_default", "created_at", "updated_at", "my_role", "member_count", "member_avatars", "member_avatar_files"}`——后四项由 membership 实时组装，供我的页 / 家庭管理页显示角色与头像堆叠。

### v6 起：家庭成员 / 邀请 / 家庭动态 / 屋主转移（家庭私有）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses/{house_id}/members` | 列出家庭成员（成员均可读） |
| PATCH | `/api/houses/{house_id}/members/{user_id}` | 改角色 / 改家庭昵称（角色仅屋主，限 `editor`/`viewer`；本人可改自己 `display_name`，v1.9.1 自助改昵称） |
| DELETE | `/api/houses/{house_id}/members/{user_id}` | 移除成员（仅屋主，目标旧 token 立即失效） |
| POST | `/api/houses/join` | 已登录用户凭邀请码加入家庭（body `{"invite_code": "AB3CD7"}`；邀请码为 6 位 Crockford Base32，存量 4 位有效期内仍可校验；自带家庭，路径不带 house_id） |
| POST | `/api/houses/{house_id}/invites` | 创建邀请码（仅屋主，body `{"role":"editor\|viewer","expires_hours":72,"max_uses":1}`） |
| GET | `/api/houses/{house_id}/invites` | 邀请码列表（仅屋主，含 `used_at`/`used_by` 回执与撤销状态） |
| DELETE | `/api/houses/{house_id}/invites/{code}` | 撤销邀请（仅屋主） |
| POST | `/api/houses/{house_id}/leave` | 当前用户自助退出家庭（非屋主，v1.9.1；屋主返回 400 防无主家庭） |
| POST | `/api/houses/{house_id}/transfer-owner` | 屋主转移（v1.9.1，body `{"user_id","password"}`，密码二次确认） |
| GET | `/api/houses/{house_id}/activity?limit=50&before=` | 家庭动态流水（成员可读，自增 id 倒序游标，`limit` 1~200；viewer 视图脱敏价格，v1.13.12 第 4 项） |
| DELETE | `/api/houses/{house_id}/activity` | 屋主删除家庭动态（v1.13.6）：body `{"all": true}` 全清或 `{"ids": [1,2]}` 指定删除，返回 `{"deleted": n}`；非屋主 `403 只有屋主可以删除家庭动态`；既不给 `all` 也不给 `ids` → `400` |

成员 / 邀请 / 动态留痕为 **v6 起新增**（`house_memberships` / `house_invites` / `house_activity_logs` 三表支撑）；自助退出、屋主转移、自助改家庭昵称为 **v1.9.1 补齐**（无 schema 变更）。邀请码入口有两处：`POST /api/auth/join`（未登录，建号 + 入家庭）与 `POST /api/houses/join`（已登录，仅入家庭）。邀请码为 **6 位 Crockford Base32**（v1.13.12 第 1 项；存量 4 位码有效期内照常校验，客户端接受 4~8 位；四种失败统一文案 `400 邀请码无效或已失效，请核对后重试`，IP + 账号双维限速）；成员管理 / 邀请 / 退出 / 转移均要求服务端 ≥ v1.8.0，退出 / 转移要求服务端 ≥ v1.9.1。

### v7 新增：家庭 AI 配置（Key 只存服务端）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses/{house_id}/ai-config` | 读取家庭 AI 配置（成员可读，Key 掩码） |
| PUT | `/api/houses/{house_id}/ai-config` | 写入配置（仅屋主） |
| POST | `/api/houses/{house_id}/ai-config/test` | 用当前配置试连（仅屋主） |
| POST | `/api/ai/proxy` | 家庭 AI 代理转发（成员可用，服务端持 Key） |

家庭 AI 的 providers/models/默认模型以 JSON blob 存在 `house_ai_config.config_json`，**含 api_key 的原文只在服务端**；GET 返回时 Key 替换为 `******` 占位并附 `has_key` 标志，PUT 时占位串表示「保留原 Key 不修改」。`/api/ai/proxy` 接收 OpenAI 兼容请求体（含 `house_id` + `model` + `messages`…），按 `model` 匹配家庭配置里的 provider 注入 Key 后转发，上游错误只透脱敏 message。该表**不进 `/api/export` 导出包**（防止 Key 随备份外泄）。

**v9 新增：家庭 AI 日配额**（schema v8→v9，`ai_daily_usage` 表 + `house_ai_config.ai_daily_quota` 列）：

- `GET /api/houses/{id}/ai-config` 响应新增 `ai_daily_quota`（`int | null`：家庭上限）与 `ai_daily_used`（当日已用次数）。**v1.15.0 起**响应另含 `ai_daily_effective_quota`（生效上限：`ai_daily_quota` 为空时按服务端默认解析，`0` = 不限），仅数字，供客户端展示「今日已用 / 上限」与软提醒。**v1.13.0 起**日界优先取家庭可信时区 `house_ai_config.tz_offset_minutes`（`family_tz_offset_minutes`），家庭未配置时回落客户端请求 `tz_offset_minutes`（`-840..840`，缺省 0 = UTC 自然日；东八区传 480）。
- `PUT /api/houses/{id}/ai-config` 请求新增可选 `ai_daily_quota`（`0..100000`；`null` = 不改、沿用服务端默认；`0` = 不限；`>0` = 上限）与 `family_tz_offset_minutes`（`-840..840` 或 `null` = 不改；屋主可写、成员只读）；另支持 `reset_family_tz_offset: bool`（`true` 把家庭时区清回 NULL，跟随客户端请求偏移；旧客户端不传等价 `false`）。仅屋主可写。
- `POST /api/ai/proxy` **v1.13.0 起转发前 `_reserve_quota` 条件 UPSERT 原子预占**（`used < limit` 才 +1），上游失败或解析失败 `_release_quota` 扣回；429 由预占 rowcount=0 触发（不再按上游 HTTP 200 事后计数）。请求体支持可选 `tz_offset_minutes`（`-840..840`，缺省 0 = UTC 自然日，东八区=480；家庭可信时区优先），且该字段与 `house_id` 在转发上游前显式剔除，不进 OpenAI 请求体。配额 429 的 `detail` 形如「今日家庭 AI 用量已达上限（N/M），请明日 0 点后重试」，并带 **`X-Tidy-Rate-Reason: quota`** 头（v1.13.6）；失败熔断 `proxy_limiter` 的 429 不带头、文案为「请求过于频繁，请稍后再试」。客户端优先认头、旧服务端无头时用文案兜底，配额 429 **立即停止、不再换源**。
- 服务端默认上限由环境变量 `AI_DAILY_QUOTA` 配置（默认 100）；配额记录按 `(house_id, day)` 唯一索引，随家庭级联删除。
- **v1.13.10 SSRF 闸（第 2 项）**：`ai-config` 写配置与 `ai/proxy` 转发前都会校验上游 `base_url`——字面 IP 直接判、域名解析后逐地址判，命中私网 / 回环 / 链路本地 / 保留地址一律 `400 接口地址不允许指向内网`（`test_ai_config` 走响应 `message`）。单机自托管本地 Ollama 等确需内网地址时显式设环境变量 `TIDY_AI_ALLOW_PRIVATE_NETWORK=1`（默认关闭，安全提示见 `DEPLOY.md`）。自定义请求头过滤 `authorization`/`host`/`content-length`/`transfer-encoding`；DNS 解析失败不按 SSRF 拦截，交由上游报错。

## spaces（空间，树形）

空间是平铺存储 + `parent_id` 组树；顶级空间（房间）`parent_id = null`。`type` 取值：`room / container / sub_container / pending / trash / recycle`，后三种为特殊空间。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/spaces?house_id=&parent_id=` | 列表查询，两个过滤参数均可省略。返回平铺列表，客户端自行组树 |
| POST | `/api/spaces` | 创建空间，`201` |
| PUT | `/api/spaces/{space_id}` | 更新（改名/图标/父空间等） |
| POST | `/api/spaces/{space_id}/move-house` | **跨家庭整树转移**（v1.7.21）：子树空间 + 其中物品一并换 `house_id`；`is_box/box_no` 透传保留 |
| POST | `/api/spaces/{space_id}/box-no` | **v1.12.0 D-2**：生成搬家箱号 `BX-XXXX`（幂等，editor+；复用短码字母表、独立命名空间、软避让不建唯一索引） |
| DELETE | `/api/spaces/{space_id}` | 删除空间及其全部后代空间 |

`short_code`（4 位扫码短码）由 `bind-code` 端点管理，`SpaceIn` 不接受该字段；`SpaceOut` 只读返回。短码跨家庭可重复，同一家庭内 `(house_id, short_code)` 联合唯一。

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
  "default_category_id": null,
  "is_box": false,
  "box_no": null
}
```

v1.12.0 起 `is_box`（bool，默认 false）与 `box_no`（`BX-` + 4 位 Crockford 字符，或 null；规范化大写）随空间存取。
**旧 App 写保护**：`PUT /api/spaces/{id}` 仅当请求体**显式包含** `is_box` / `box_no` 键时才修改对应列——旧版 APK 不带这两键的全字段 PUT 不会清掉搬家箱标记；显式 `is_box=false` 只清标记、`box_no` 保留。
**`POST /api/spaces/{space_id}/box-no`**：非搬家箱 `400 请先标记为搬家箱`；viewer `403`；非成员按空间归属反查 `404`；已有箱号原样返回；同家庭最多 20 次软避让，极端碰撞仍生成（不建唯一索引，冲突容忍）。

校验：家庭不存在 → `404 资源不存在或无权访问`；`type` 白名单 `room`/`container`/`sub_container`（默认 `container`），白名单之外 `422`；`type` 是特殊类型（`pending`/`trash`/`recycle`，在 `SpaceType` 内）→ `400 不能手动创建特殊空间`；名称为空 → `400`；`parent_id` 无效或跨家庭 → `400 父空间无效`。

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
- 校验：空间不存在 / 目标家庭不存在或非成员 → 同文案 `404 资源不存在或无权访问`；该空间在当前家庭 → `400 空间已属于该家庭`；特殊空间（待整理/垃圾桶/回收站）→ `400 特殊空间不支持跨家庭转移`；祖先链或子树内含特殊空间 → `400 子树内含特殊空间，不支持跨家庭转移`。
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
| POST | `/api/items/{item_id}/quantity` | **原子数量增减**，写 `quantity_logs` 流水 |
| GET | `/api/items/{item_id}/quantity-logs` | 数量变更流水（只追加，倒序） |
| POST | `/api/items/{item_id}/move` | 移动物品到目标空间（支持跨家庭） |
| POST | `/api/items/fix-missing-categories` | **v1.13.10 批量补分类**：body 为 `[{"item_id", "category_id"}]` 数组，单事务校验+写入，返回 `{"fixed": N}`；跨家庭 / 无权 403、分类不存在 400、空数组返回 0 |
| PUT | `/api/items/{item_id}/attributes` | 物品自定义属性 **merge-upsert**（未出现的键保留，见下） |
| GET | `/api/items/{item_id}/attributes` | 读取物品自定义属性 |
| DELETE | `/api/items/{item_id}?permanent=false` | 默认软删进回收站；`permanent=true` 物理删除 |

**POST /api/items** 关键字段（完整字段见 `schemas.ItemIn`）：

```json
{
  "id": "可选，客户端生成 uuid 时传入；不传服务端生成",
  "house_id": "必填",
  "space_id": "必填，空间不存在返回 404 资源不存在或无权访问",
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

注意：`house_id` 必须是调用者已加入的家庭（非成员 `404 资源不存在或无权访问`），且必须与 `space_id` 所属家庭一致（不一致 → `400 目标空间不属于该家庭`）。显式传 `id` 时必须是合法 UUID（v1.13.10 第 3 项），否则 `400 物品 id 非法`。请求体里传了也不生效的字段见下文「请求侧死字段清单与枚举白名单」。

**PUT /api/items/{item_id}**：对 name/quantity/unit/price/日期/分类/标签/图片/备注等全部业务字段做整体覆盖；可选查询参数 `expected_updated_at`（v6 CAS：与库内 `updated_at` 不一致 → `409`）、`is_undo=true`（撤销产生的反向写，不再显示撤销按钮）。`space_id` 非空时更新；服务端自动记 `modifier_id` 并写家庭动态。`space_id` 更新前校验**目标空间必须属于该物品当前家庭**，跨家庭 → `400 目标空间不属于该物品所在家庭`（跨家庭移动只走 `/move` 端点，v1.7.21 起强制）。`short_code` 同 spaces：服务端管理、客户端只读。

**POST /api/items/{item_id}/quantity** 请求体 `{"delta": -1, "source": "manual"}`（`source` 可选，白名单 manual / scan / barcode / ai / import / loan，缺省 manual；**v1.13.12 第 11 项**：非法值不再静默落回 manual，直接 `422 source 只能是 manual/scan/barcode/ai/import/loan`，且不改数量、不写流水）：

- `delta = 0` → `400 delta 不能为 0`。
- 服务端单事务内计算 `quantity + delta`，**防多端并发丢失更新**；PUT 全量编辑不计流水，只有本端点写 `quantity_logs`。
- **负向增减且结果 ≤ 0 时**：物品自动移入该家庭的垃圾桶空间（trash），且 `quantity` 重置为 `1`（对齐 NestBack 语义）。垃圾桶空间缺失时只重置数量。
- **v1.13.10 借出下限（第 6 项）**：`delta<0` 时先算未归还借出量 `used`，若 `0 < 现存量+delta < used` → `409 库存低于未归还借出数量（在库 X，借出中 Y）`；显式清零（结果 = 0）豁免。
- **v1.13.11 幂等键（第 2 项）**：可选请求头 `Idempotency-Key`（1~64 位可见 ASCII，去空白后判；非法 `400 幂等键非法（需 1~64 位可见 ASCII 字符）`）。同 `(用户, 端点, key)` 重放首次响应（含状态码），不重复增减；幂等域含物品 id（同 key 换物品不串响应）；TTL 7 天。不传 header 行为不变。
- **v1.13.11 PUT 闸（第 1 项）**：`PUT /api/items/{id}` 改 `quantity` 与库内值不同且低于未归还借出量 → `409`；PUT 允许落 0（纯编辑语义，不移垃圾桶）；存在未归还借单时 `tracking_mode` 互切 → `409`。

**GET /api/items/{item_id}/quantity-logs** → `[{"id","item_id","delta","before","after","source","created_at"}]`，按 created_at 倒序；只追加不修改。

**POST /api/items/{item_id}/move** 请求体 `{"space_id": "目标空间", "house_id": "可选"}`：目标空间不存在 → `404 资源不存在或无权访问`。物品 `house_id` 会随目标空间所属家庭更新（支持跨家庭移动）。**v1.13.10 跨家庭移动闸（第 7 项）**：目标家庭与当前不同时，物品存在未归还借单 → `409 物品存在未归还借单…`；源家庭同空间存在未结束的盘点 → `409 源家庭存在未完成的盘点任务…`。`check_item` 同步复核物品归属（物品已不存在时仍允许勾 `missing`）。

**PUT /api/items/{item_id}/attributes** 请求体：

```json
{ "attributes": [ { "attribute_id": "...", "value": "..." } ] }
```

**merge-upsert**（v1.13.0 起，取代旧的整表替换）：`value == ""` → 删除该键；其余按 `(item_id, attribute_id)` 不存在则插、存在则改；**请求体未出现的键保留**（旧客户端「不发键 = 保留」语义不变，避免并发另一设备的写入被覆盖）。两个接口响应均为 `[{"item_id", "attribute_id", "value"}]`。

**DELETE /api/items/{item_id}?permanent=true** 特殊行为：

- 默认（`permanent=false`）：**软删除**——把物品 `space_id` 改为该家庭回收站空间的 id，数据不删。
- `permanent=true`：**物理删除**（`item_attributes` 级联删除），并做图片**引用计数检查**：若还有其他物品复用同一 `image_file`（复制/拆分物品场景），则不清文件；引用为 0 时删除 `images/`、`medium/`、`thumbs/` 三档文件。

**v1.11.0 / schema v8 新增**：`POST` / `PUT /api/items` 可带 `tracking_mode`（`qty` 按数量 / `serial` 逐件，默认 `qty`）；`serial` 时服务端强制 `quantity=1`。`PUT` 是全量编辑，**客户端未传 `tracking_mode` 保持原值**（否则写成 None 撞 NOT NULL）。

## inventory（分工盘点，v1.11.0 / schema v8）

路径均带 `/api/houses/{house_id}` 前缀，权限由 `require_house_role` 裁决（读 `viewer+`、写 `editor+`）。一次盘点 = 对一个空间，分派给一个或多个成员；进度与差异一律按**分派快照**（`expected_item_ids`）计算。

| 方法 | 路径 | 权限 | 说明 |
| --- | --- | --- | --- |
| POST | `/api/houses/{house_id}/inventory/sessions` | editor+ | 创建盘点任务并批量分派，`201` |
| GET | `/api/houses/{house_id}/inventory/sessions` | viewer+ | 会话列表（每项带 `progress` 进度汇总） |
| GET | `/api/houses/{house_id}/inventory/sessions/{session_id}` | viewer+ | 单个会话 |
| POST | `/api/houses/{house_id}/inventory/sessions/{session_id}/close` | editor+ | 关闭会话（未盘完须 `?force=true`，否则 `409`） |
| GET | `/api/houses/{house_id}/inventory/sessions/{session_id}/diff` | viewer+ | 差异报告（`InventorySessionDiffOut`） |
| GET | `/api/houses/{house_id}/inventory/assignments/mine` | viewer+ | 我名下的分派列表 |
| GET | `/api/houses/{house_id}/inventory/assignments/{assignment_id}` | viewer+ | 分派详情（`InventoryAssignmentDetailOut`） |
| POST | `/api/houses/{house_id}/inventory/assignments/{assignment_id}/check` | editor+ | 单件三态确认（upsert 覆盖） |

**POST .../sessions** 请求体：`{"space_id", "title", "assignee_user_ids": ["…"], "due_date"?: "YYYY-MM-DD", "note"?}`。`assignee_user_ids` 至少 1 人（「自领」= 把自己 id 放进来）；每个被分派人各建一行 `inventory_assignments`，`expected_item_ids` 是**创建分派那一刻的快照**。

- **v1.13.13 第 8 项口径**：① 快照按**空间子树**收集（当前空间 + 全部子/孙空间物品，兄弟空间不收）；② `viewer` 不可被分派（`400 只读成员不可承接盘点分派`）；③ 分派 `completed_at` 只在「非 `done` → `done`」首次转档时写一次，重勾/改判不刷新；④ `close` 存在未完成分派时返回 `409 仍有未完成的盘点分派（N 个）`，确需强关须显式 `?force=true`（editor+），强关会在动态 `inventory_close` 的 `meta` 记 `force=true` 与 `pending_assignments`。

**POST .../check** 请求体：`{"item_id", "result": "present|missing|skipped", "note"?}`。客户端先 `GET /api/resolve-code/{code}` 解析出物品 id，再带 `item_id` 进来；同一 `(assignment_id, item_id)` 重复确认覆盖为最后一次结果；**v1.13.7 起裁决统一取 `checked_at` 最新的一次**（列表进度、差异报告与 `_effective_checks` 同口径；并发关闭任务仅单次成功，其余 `400 任务已关闭`）。

**响应要点**：

- `InventorySessionListItem` = 会话字段 + `progress`：`{total, found, missing, skipped, done, assignees}`（跨该任务全部分派合计）。
- `InventoryAssignmentDetailOut` = `{assignment, items}`；`items[]` 每项 `{item_id, name, quantity, unit, result, on_loan, borrower_name, deleted, checked_note, checked_by, checked_by_name}`（`checked_by_name` 为核验人显示名，口径同 `activity._display_name`：家庭 `display_name` → `nickname` → `username`）——`on_loan=true`（借出中）建议 `skipped`、不占 `found_count`；`deleted=true`（快照物品已物理删除）仍保留为失效行。
- `InventorySessionDiffOut` = `{session, first_inventory, previous_session, rows, summary}`；`previous_session` 是**同空间最近 closed** 的会话 `{id, title, closed_at}`，`first_inventory=true` 时为空。`rows[]` 每项 `{item_id, name, deleted, result, on_loan, borrower_name, checked_by, checked_by_name, last_seen}`（`checked_by_name` 为本次核验人显示名，未检查为 `null`）。
- 借出中物品计入 `skipped_count`，不占 `found_count`；盘点**不写 `quantity_logs`**。
- 列表 `progress` 与 `diff` 一次批量预取（不按件 N+1）；借出列表通过一次 `IN` 查询预取物品名。

## loans（借出归还，v1.11.0 / schema v8）

路径均带 `/api/houses/{house_id}` 前缀，权限由 `require_house_role` 裁决（读 `viewer+`、写 `editor+`）。三层结构：借出主单 `item_loans` + 逐行明细 `loan_lines` + 事件流水 `loan_events`（只追加）。

| 方法 | 路径 | 权限 | 说明 |
| --- | --- | --- | --- |
| POST | `/api/houses/{house_id}/loans` | editor+ | 创建借出，`201` |
| GET | `/api/houses/{house_id}/loans` | viewer+ | 借出列表 |
| GET | `/api/houses/{house_id}/loans/{loan_id}` | viewer+ | 借出详情（`LoanDetailOut`） |
| POST | `/api/houses/{house_id}/loans/{loan_id}/return` | editor+ | 逐行归还 |
| POST | `/api/houses/{house_id}/loans/{loan_id}/extend` | editor+ | 延期 |
| POST | `/api/houses/{house_id}/loans/{loan_id}/cancel` | editor+ | 取消 |

**POST .../loans** 请求体：`{"item_id", "borrower_user_id"?: "…", "borrower_name"?: "…", "quantity": 1, "due_date"?: "YYYY-MM-DD", "note"?}`。借用人二选一：家庭成员传 `borrower_user_id`，**外部借用人仅填 `borrower_name`**（服务端快照到 `borrower_name_snapshot`）。
- **v1.13.10 特殊空间闸（第 5 项）**：物品所在空间为 `pending`/`trash`/`recycle` 时 `409 该物品已在特殊空间，无法借出`。
- **v1.13.10 日期校验（第 11 项）**：`due_date` 必须是真实存在的日历日期（`2026-02-31` 等 → `422 到期日不存在`），创建与延期同口径。
- **v1.13.11 幂等键（第 3 项）**：`create_loan` / `return` / `extend` 三个端点均接可选 `Idempotency-Key`，重放回首次响应快照（建单不重复、归还含 `lost` 不二次扣库存、延期不改到期日且不追加事件）；不传 header 行为不变。

**POST .../return** 请求体：`{"line_id", "quantity", "result": "returned|damaged|lost", "note"?}`。qty 型部分归还出现混合结果时按结果拆行，单行 `status` 只承载一种结果。

**POST .../extend** 请求体：`{"due_date": "YYYY-MM-DD", "note"?}`。**POST .../cancel** 请求体：`{"note"?}`。

**响应要点**：`LoanDetailOut` = `{loan, lines, events}`；`loan` 含服务端 join 填充的 `item_name` 与汇总冗余 `returned_quantity`。**借出/归还不写 `quantity_logs`、不直接改 `items.quantity`**——可用量由服务端实时计算（`items.quantity` − 活跃借出量）。物品被物理删除时其活跃借出自动置 `cancelled` 并写一条 `loan_due` 通知（**仅对有账号借用人**；外部借用人只记名字、不发通知）。

## documents（物品文档附件，v1.12.0 / schema v10）

均需 Bearer JWT，按所属空间/物品的家庭成员权限裁决（viewer 可读可下，editor+ 可增删改名）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/items/{item_id}/documents` | multipart 上传（字段名 `file`，可选表单字段 `display_name` 自定义名称）；`201` |
| GET | `/api/items/{item_id}/documents` | 列出该物品附件（按上传时间倒序） |
| GET | `/api/documents/{doc_id}` | 原样下载，`FileResponse(filename=display_name or original_name)` 自动生成 RFC 5987 中文文件名头 |
| PATCH | `/api/documents/{doc_id}` | 仅改 `display_name`（`{"display_name": "新名字"}`），不改磁盘文件名 |
| DELETE | `/api/documents/{doc_id}` | 删除附件行与磁盘文件 |

- **原样直存**：`DATA_DIR/documents/<uuid>.<ext>`，直接 `path.write_bytes(data)`；**不经过 Pillow、不压缩、不重编码、不剥 EXIF**，上传字节与落盘字节 SHA-256 一致。
- 魔数白名单：JPEG（`image/jpeg`）、PNG（`image/png`）、WebP（`image/webp`）、PDF（`application/pdf`）；非法类型 `400`。
- 配额：单文件 ≤ **20MB**（`413`），每件物品最多 **3 个**（`400`）。
- 删除口径：软删进回收站、删除所在空间均**不动附件**；仅 `DELETE /api/items/{id}?permanent=true` 同时清 `item_documents` 行与磁盘文件；跨家庭移动/整树转移同步 `item_documents.house_id`。
- **v1.13.7 下载头**：`GET /api/documents/{doc_id}` 对 PDF 强制 `Content-Disposition: attachment`（直接下载，不在页面内打开），图片附件保持 `inline` 预览；上传改为「先写 `.tmp` → `db.commit()` 成功后 `os.replace`」，失败回滚并清理临时文件（不留残件）。
- **v1.13.7 删家庭**：`DELETE /api/houses/{id}` 级联清理该家庭全部 `item_documents` 行与磁盘附件文件（此前只删库不删盘）。
- `DocumentOut` 不暴露内部 `filename`（仅 `id / item_id / original_name / display_name / mime / size / uploaded_by / created_at`）。

## barcode（家庭公用扫码源与双路代理，v1.12.0 / schema v10）

服务端家庭公用配置存 `house_barcode_config`（一户一行 JSON blob，含 Key，**永不进导出包**）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/houses/{house_id}/barcode-config` | 读配置（成员可读）；所有 Key 一律脱敏为 `"******"` 并附 `has_key` 布尔表；旧库未配置返回 `configured=false` |
| PUT | `/api/houses/{house_id}/barcode-config` | 仅屋主可写（成员 `403`）；`"******"` 表示不覆盖已有真 Key，`""` 表示清空 |
| POST | `/api/houses/{house_id}/barcode-config/test` | 屋主自检一条条码，返回脱敏提示文案（不回显 Key） |
| POST | `/api/barcode/proxy` | `{"house_id", "barcode"}`；成员按家庭归属校验，B 家庭用 A 家庭 `house_id` → `404` |

- 查询链：主国内源 → 备国内源 → Open Food Facts 四库 → UPCitemdb；响应 `{"found", "source", "name", ...}` 供客户端映射，不返回内部 `_err` / `_upstream_failed`。
- 限流：`barcode_limiter = FailureLimiter(max_failures=5, lock_seconds=300)`；连续上游异常/未配置计失败，正常未命中与 UPC 失败不计失败；锁定期内 proxy 返回 `429`。
- **v1.13.11 日配额（第 13 项）**：新增进程内日配额 `TIDY_BARCODE_DAILY_LIMIT`（默认 200 次/日，UTC 自然日，单 worker 有效）；闸在打上游之前，被拦请求不消耗上游额度，超限 `429 今日扫码查询已达上限（N 次），请明天再试`。

## codes（扫码短码，v5 起）

短码为 **4 位 Crockford Base32 变体**（字符集 `23456789ABCDEFGHJKMNPQRSTVWXYZ`，去掉 0/O/1/I/L/U 防混淆）；按家庭隔离，`(house_id, short_code)` 联合唯一，跨家庭允许同码。`GET /api/resolve-code/{code}` 只在我为成员的家庭内查找，跨家庭同码不会串台。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/spaces/{space_id}/bind-code` | 给空间绑码（editor+）。body 省略或 `{"code": null}` = 服务端随机发码；指定 `{"code":"ABCD"}` = 按指定码绑定（本家庭占用 → 400）。已有码且请求一致时幂等返回 |
| POST | `/api/items/{item_id}/bind-code` | 给物品绑码（editor+），规则同上 |
| GET | `/api/resolve-code/{code}` | 扫码解析，返回 `{"type":"space\|item","id","house_id"}`；未绑定 / 格式非法 / 非我家庭成员 → `{"type": null}`（不 404） |

绑码会写家庭动态（`code_bind`）；打印中心「空白码自动发码」走不传 code 的随机发码路径。跨家庭转移若目标家庭存在同码，转移时自动解绑冲突短码并提示重置数量。

> **盘点确认扫空间码（v1.11.0，B7）**：客户端在盘点确认页扫到 `type=space` 的码时，先 `GET /api/resolve-code/{code}` 定位到空间，再**按分派快照 `expected_item_ids` 过滤**——只有快照内且属于本次任务的物品才进入确认，快照外/非本任务物品提示「这件不在本次任务」；`type=item` 的码则直接定位到该物品行。

## categories / subcategories（分类）

分类为 v17 语义：**name 全局唯一**（不再按家庭隔离），`house_id` 字段仅记录不隔离（**幻影字段**：不参与任何查询/唯一约束，旧数据可空）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/categories` | 按 sort_order, created_at 排序 |
| POST | `/api/categories` | `{"name", "icon"?, "sort_order"?}`，重名 `400 分类已存在` |
| PUT | `/api/categories/{category_id}` | 同上，校验重名时排除自身 |
| DELETE | `/api/categories/{category_id}` | 级联：删除其 subcategories 与 category_attributes 绑定；引用该分类的物品 `category_id/subcategory_id` 置 null（物品冗余的 `category` 名称字符串保留） |
| GET | `/api/subcategories?category_id=` | 二级分类列表 |
| POST | `/api/subcategories` | `{"category_id", "name", "sort_order"?}`；分类不存在 `404`；（category_id, name）重复 `400` |
| PUT | `/api/subcategories/{subcategory_id}` | `{"category_id", "name", "sort_order"?}`；原地改名，**保持 id 与物品 `subcategory_id` 关联**；分类不存在 `404`、重名 `400` |
| DELETE | `/api/subcategories/{subcategory_id}` | 引用物品的 `subcategory_id` 置 null |

## tags（标签）

同样为 v17 语义：`name` 全局唯一；`house_id` 同为仅记录不隔离的幻影字段。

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
| POST | `/api/attributes` | `{"name", "type"="text", "hint"?, "options"?, "required"=false, "sort_order"?}`；`options` 为 JSON 数组字符串；`type` 白名单 `text`/`number`/`date`/`select`/`multi_select`/`duration`/`link`（默认 `text`），非法 `422`；重名 `400`（v1.13.13 第 11 项起并发撞唯一索引统一 `409 资源已存在或名称冲突`） |
| PUT | `/api/attributes/{attribute_id}` | 更新（整字段覆盖：`name`/`type`/`hint`/`options`/`required`/`sort_order` 全以请求体为准，缺省取默认值；`type` 同白名单，非法 `422`） |
| DELETE | `/api/attributes/{attribute_id}` | 级联删除 category_attributes 绑定与 item_attributes 值 |
| GET | `/api/attributes/bind/{category_id}` | 该分类绑定的属性列表（按绑定 sort_order） |
| PUT | `/api/attributes/bind/{category_id}` | **整体替换**该分类的属性绑定 |

**PUT /api/attributes/bind/{category_id}** 请求体 `{"category_id": "...", "attribute_ids": ["id1", "id2"]}`——按数组顺序写绑定 sort_order；注意路径参数才是生效的 category_id，body 中 `category_id` 字段服务端未使用。

`attributes` 表的 `house_id` 同样为**仅记录不隔离**的幻影字段（v17 起 `name` 全局唯一，查询不按家庭过滤）。

## notifications（应用通知）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/notifications?unread_only=false` | 列表（created_at 倒序）；`unread_only=true` 只看未读 |
| POST | `/api/notifications` | `{"title", "body", "type"="expire", "item_id"?}`，`201` |
| PUT | `/api/notifications/{notification_id}/read` | 标记单条已读 |
| PUT | `/api/notifications/read-all` | 全部标记已读，`204` |
| DELETE | `/api/notifications/{notification_id}` | 删除单条 |

`type` 白名单 `expire`/`low_stock`/`update`/`loan_due`（默认 `expire`），非法 `422`；`title` 1~120 字符、`body` ≤500 字符（v1.13.12 第 4 项）。`item_id` 为纯字符串引用（无外键，对齐原设计）。`type` 除默认 `expire` 外，**v1.11.0 新增 `loan_due`（借出到期提醒）**——由借出创建时预写，归还 / 取消 / 延期后服务端把该借用人未读的 `loan_due` 标记已读，避免陈旧提醒。
- **v1.13.7 清理守卫**：仅当该物品/借用人在当前家庭**没有其它 active 借单**时才清理旧 `loan_due` 通知（多笔 active 并存时保留）；延期成功后服务端按新到期日重写该借用人的未读 `loan_due`（先清旧再写新，`item_id` 关联）。

## v1.15.0 变更摘要

- **schema v12（M1~M4）**：`items.deleted_at` 软删时间（与 `updated_at` 解耦，回收站保留期 `TIDY_RECYCLE_RETENTION_DAYS` 默认 30 天）、`quantity_logs.actor_id`、`house_memberships.is_default`（双读兼容：membership 优先、回退 `houses.is_default`）、`items.price` 整数分 + `currency`。**对外 API 与导出仍以「元」浮点表示 `price`**（边界显式换算），导出格式保持 v5；`/api/health` 的 `schema_version` 变为 `12`，`min_client_version` 升 `"1.15.0"`（旧 APK 被引导升级，不返回 426）。
- **XLSX 与 AI 配额**：服务端读取 XLSX 前先按中央目录校验条目数 / 解压总量 / 文件长度；AI 配额预占遇锁忙改 fail-closed，扣回按预占日（跨 0 点不泄漏计数）。
- **标签与属性**：`DELETE /api/tags/{id}` 同事务清洗 `items.tags`（精确匹配，不误伤子串）；属性 `used_count` 由服务端权威 `count`。
- **成员写锁**：成员移除 / 借出创建 / 屋主转移在读-判-写段加写锁串行化，语义不变。
- **AI 配置响应新增 `ai_daily_effective_quota`**：生效上限（`ai_daily_quota` 为空时按服务端默认解析，`0` = 不限），仅数字，供客户端展示与软提醒。
- **邀请码**：`POST /api/houses/{house_id}/invites` 不传 `expires_hours` 时取 `TIDY_INVITE_DEFAULT_HOURS`（默认 72h，夹 1..168）。

## v1.14.0 变更摘要

- **出站 HTTP 安全闸（S1~S4/S8/S10）**：`net_guard.py` 一次解析 DNS 并把已验 IP 绑定到同步/异步建连，防 SSRF / DNS Rebinding / TOCTOU；AI 代理 `api_path` 校验前导 `/`、禁 `@`/`\`/`..` 并复核最终 URL；XFF 可信代理规范化与非法段处理；`/api/health` 仍返回 `version` / `schema_version` / `min_client_version`，schema 仍 v11 零迁移。
- **邀请码与防爆破（S5）**：`claim_invite` 原子占码补 `expires_at >= now()` 过期闸，成功加入不清零 IP 失败计数；锁定期命中正确码仍放行（防锁死合法加入）的有意裁决不变。
- **回收站与活跃借单（S6，裁决 A）**：抽统一 `move_item_to_recycle()`；移入 `recycle`/`trash` 与删空间批量移**不自动取消借单**（避免静默销账），显式核销与物理删除的条件更新覆盖 `active`/`overdue`/`partial`；409 禁止特殊空间物品新建借出闸保持。
- **跨家庭隔离与统计口径（S7）**：盘点明细、差异报告、消耗统计与空间子树按 `house_id` 严格过滤，物品跨家庭移动后历史消耗不再串户。
- **幂等与屋主让位（S9/S11，裁决 B）**：`idempotency_keys` 增加 TTL 与请求体 `body_hash` 校验（同键异体 `409`），快照保存并入业务主事务；`delete_house_activity` 的保护逻辑保证 `owner_transfer`（含 `roles_before`）快照动态不被删除，屋主让位按快照还原原角色，零 schema 迁移。
- **客户端与部署口径**：v1.14.0 起 APK 启用持久化正式 keystore 签名（与 v1.13.15 及更早版本证书不同，首次升级需卸载重装一次，此后同签名覆盖升级）；其余客户端假状态、主题层与 Golden 预览不涉及 API 契约变化。

## v1.13.15 变更摘要

- **借单 `extend_loan` 空值防御**：`due_date is None` 时返回 `400`（HTTP 入口 `LoanExtendIn.due_date` 必填，`null` 仍 `422`；仅内部直调/未来 schema 放宽时生效）。
- **图片路由**：`server/app/routers/images.py` 删除重复遮蔽的第二份 `_load_image` 定义，行为不变。
- **备份脚本**：`scripts/backup.sh` 的 `KEEP` 须为正整数（`0`/负数/非数字回退默认 14 且在 `docker stop` 之前校验），`umask 077`，临时包原子 `mv` 落盘。

## v1.13.14 变更摘要

- **通知类型白名单**：`NotificationType` 扩 `warranty_due` / `maintenance_due`（客户端排程，服务端只收白名单）。
- **图片管线**：透明通道统一白底合成、动图仅首帧、WebP 不保留 EXIF，上传响应回 `preserve_exif_requested` / `exif_preserved` / `alpha_flattened` / `animated_dropped`；头像写入拒绝已被他人认领的 stem；GC 清 `images/tidy-img-*` 过期目录并避让 24h 绑定窗口。

## images（图片）

三档存储：`images/<uuid>.webp` 原图、`medium/<uuid>_m.webp` 1080px 详情、`thumbs/<uuid>_t.webp` 200px 缩略图。默认全档 WebP 重编；**v1.9.1 起**上传可带 `preserve_exif=true`，此时仅原图档写客户端上传的原始字节（后缀按 JPEG/PNG/WEBP 真实格式，保留 EXIF/GPS），详情图与缩略图仍强制 WebP 剥离。历史 `.jpg` 原图读取时按 stem 兼容。文件名由**服务端 uuid4 生成**，客户端只存返回的文件名。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/images/upload` | multipart 字段 `file`（必填）+ `preserve_exif`（可选 bool form，默认 `false`），`201` |
| GET | `/api/images/original/{filename}` | 原图（webp/jpeg/png 按扩展名判断） |
| GET | `/api/images/medium/{filename}` | 1080px WebP |
| GET | `/api/images/thumb/{filename}` | 200px WebP |

**POST /api/images/upload** 特殊行为：

- 大小上限 **10MB**，超限 `413 图片超过 10MB`；空文件 `400`。
- **v1.13.7 像素上限**：解码前设 `Image.MAX_IMAGE_PIXELS`（环境变量 `TIDY_MAX_IMAGE_PIXELS`，默认 `40000000` = 40MP），解压炸弹返回 `400 图片像素过高，请压缩后再上传`；派生图或原图写入失败时清理残留，不留半套文件。
- 服务端 Pillow 处理：`exif_transpose` 方向兜底（防 90° 裂图）→ 转 RGB → 默认原图存 WebP q88；再以 LANCZOS 缩放生成 medium 1080px WebP q75 与 thumbs 200px WebP q70。**默认重编码剥离 EXIF/GPS 隐私**；`preserve_exif=true` 且源为 JPEG/PNG/WEBP 时原图档写原始字节（非这四类仍回落 WebP），**medium/thumbs 始终剥离**。历史 `.jpg` 原图保留兼容：派生图缺失时按 stem 查找新旧后缀并从原图懒生成。
- 无法识别的图片 → `400 无法识别的图片文件`。
- 响应：`{"original": "<uuid>.webp（开启保留且源为 jpg/png 时为 <uuid>.jpg/.png）", "medium": "<uuid>_m.webp", "thumb": "<uuid>_t.webp", "preserve_exif_requested": bool, "exif_preserved": bool, "alpha_flattened": bool, "animated_dropped": bool}`
- **v1.13.14 第 10 项（透明通道 / 动图 / WebP 如实降级）**：带 alpha 的 PNG / WebP 统一与白色背景合成后再转 RGB（不再出现透明区「幽灵色」，原图与两档派生图一致）；动图只保留首帧；`preserve_exif=true` 但源为 WebP 时原图档仍按 WebP 重编、EXIF 不保留（如实回报 `exif_preserved=false`，避免承诺落空）。新增四个布尔事实字段供调用方提示用户。
- **v1.13.14 头像归属闸**：`PUT /api/me/avatar` 除文件名与三档存在性外，还拒绝已被他人认领的 stem（他人 24h 上传窗口、家庭外的他人头像、家庭外的物品/空间绑定图），否则 `400 只能使用本人上传或本家庭已使用的图片作为头像`；无归属的历史孤儿文件保持兼容。
- **v1.13.14 临时目录 GC**：`image_gc` 除孤儿文件与四目录 `.tmp` 外，还清理 `images/tidy-img-<stem>-*` 过期（>24h）的发布中断临时目录；处于 24h 上传→绑定窗口的未绑定图片一律避让（等价于孤儿宽限延长至窗口结束）。

读取端点**带鉴权**（Flutter 端 CachedNetworkImage 通过 `httpHeaders` 传 Bearer）。文件名含 `/`、`\`、`..` 等 → `400 非法文件名`；文件不存在 → `404 图片不存在`。

**v1.13.10 三档归属闸（第 1 项）**：读取前按 stem 反查引用（`items.image_file` / 空间图 / 头像），命中则要求调用者属于引用物品所在家庭（头像为本人或同家庭）；本次进程内的上传者保留一段预览窗口（先传图、再绑定的既有流程）。无权与不存在统一 `404 图片不存在`，不区分。

## houses（家庭）

- **v1.13.7 默认家庭作用域收窄**：屋主删除家庭（`DELETE /api/houses/{id}`）时，被删家庭若有物品文档附件，同时清理 `item_documents` 行与磁盘文件；删家庭只影响家庭成员关系与该家庭自身数据，不再波及其它家庭（默认家庭作用域仅命中自有家庭）。

## export / import（备份与恢复）

> **WAL 警示**：SQLite WAL 模式下只拷 `tidy.db` 单文件会静默丢已提交数据，须整目录拷贝（含 `-wal/-shm`）或停机后先 `PRAGMA wal_checkpoint(TRUNCATE)`。
> 导出包 **v5**（当前）：18 张表（v1.13.8 起新增 `quantity_logs`）、三档派生图与 `documents/`，上限 12000 条 / 解压 800MB；零家庭用户可直接导入恢复。历史 **v4**（17 张表，无 `quantity_logs`）及 v3 / v2 / v1 均可导入，缺表按 0 条处理。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/export?include_images=false` | 全量数据导出 |
| POST | `/api/import?dry_run=true` | 数据导入，**默认只预检** |

**GET /api/export**

- `include_images=false`（默认）：返回 `tidy-export.json`——`{"schema_version": 5, "time_convention", "exported_at", "tables": {...}}`。
  - **v1.10.0 时间规范**：`time_convention = "instant=utc_iso8601_z;civil_date=YYYY-MM-DD"`；`exported_at` 为 UTC `Z`（如 `2026-12-16T08:38:20.123456Z`）。
  - **时间点字段**（`created_at`/`updated_at`/`joined_at`/`expires_at`/`used_at`）输出 ISO 8601 UTC `Z`；**日历日期字段**（`purchase_date`/`production_date`/`expire_date`/`opened_date`）输出 `YYYY-MM-DD`，不参与时区换算。
  - 详见 [TIMEZONE_ASSESSMENT.md](TIMEZONE_ASSESSMENT.md) 第 5 节。
- **导出表范围**（`export.py` 的 `TABLES`）：houses / spaces / items / item_documents / quantity_logs / categories / subcategories / tags / attributes / category_attributes / item_attributes / app_notifications + 盘点 3 张（`inventory_sessions` / `inventory_assignments` / `inventory_checks`）+ 借出 3 张（`item_loans` / `loan_lines` / `loan_events`），共 **18 张**（v4 为 17 张，少 `quantity_logs`）。**安全排除**：`users`（含密码哈希与头像）、`house_ai_config`（含明文 AI Key）、`house_barcode_config`（含明文扫码源 Key）、house_memberships / house_invites / house_activity_logs / quantity_logs 均不进导出包——**Key 与凭据不随备份外泄**。
  - **家庭过滤（v1.11.0）**：新 6 表按调用者所属家庭过滤——`inventory_sessions` / `item_loans` 直接按 `house_id` 取；`inventory_assignments` / `inventory_checks` 经 `session_id`、`loan_lines` / `loan_events` 经 `loan_id` 派生过滤，避免跨家庭数据外泄。
- `include_images=true`：返回 `tidy-export.zip`——`manifest.json` + `images/`、`medium/`、`thumbs/`、`documents/` 四个目录全部文件（附件原样打包）。

**POST /api/import**

- 上传 JSON 文件或 zip（含 `manifest.json`）；压缩后大小上限 **200MB**（`413`）；zip 另有三重解压预算：条目数 **4000**、单文件解压 **100MB**、累计解压 **800MB**（超限 `400` 中文提示）；空文件 / 解析失败 / 缺 `tables` 字段 → `400`。
- **当前导出包（v5）**：`schema_version=5`，18 张表（含 `quantity_logs`）、`documents/` 附件与三档派生图，往返不丢数据。
- **历史备份（v4 / v3 / v2 / v1）兼容读取**：v4（`schema_version=4`，17 张表，含 `item_documents` 与 `documents/` 附件）、v3（时间点带 `Z`、日历日期 `YYYY-MM-DD`、含盘点/借出 6 表）、v2（时间点带 `Z`、日历日期 `YYYY-MM-DD`、不含那 6 表）与 v1（旧 naive UTC 串）均可导入；缺表按 0 条处理。导入端统一归一为库内 naive UTC，时间点与日历日期往返不漂移。v3 备份需 v1.11.0+ 服务端，v2 备份需 v1.10.0+ 服务端，v1 备份长期兼容。
- `dry_run=true`（默认）：走完整导入流程后 **rollback**，不写任何数据，**图片也不落盘**，只返回"会发生什么"；要真写必须**显式**传 `dry_run=false`。App 的「导入预览」走此模式。
- 整个导入是**一个事务**，任何错误整体回滚（`400 导入失败已回滚：...`）。
- **幂等**：houses/spaces/items 等 18 张表按主键识别已存在的记录（复用不重建），重复导入不会翻倍；复合主键表（如 `item_attributes`）缺任一主键列的行计入 `skipped`，不插入。新 6 表按 `TABLES` 定义序**逐表 flush**（表间无 relationship，避免 `inventory_assignments` 先于 `inventory_sessions` 撞 FOREIGN KEY）。
- **v1.13.11 语义收口（第 6 项）**：包内 `schema_version` 高于服务端备份格式版本（5）→ `400` 拒绝（缺字段/非数字放行兼容旧包）；同名字典（分类 / 二级分类 / 标签 / 属性）按自然键复用库里现存行，复用行不覆盖现值；导入前先建好 id 重映射，物品 / 属性引用列改写为复用后的真实 id。
- zip 导入时图片与附件按**去掉目录前缀后**的文件名白名单（`[\w.\-]+`）校验并落盘到对应目录（`images/`、`medium/`、`thumbs/`、`documents/`）；非法名字跳过。
- 响应：`{"ok": true, "dry_run", "file", "format": "json|zip", "created": {表: 数}, "reused": {表: 数}, "skipped": {表: 数}, "totals": {表: 数}, "images_written": 数}`（`dry_run=true` 时 `images_written` 是"将会写入"的数量）。

## maintenance（图片 GC）

均需 Bearer JWT，且**仅屋主可用**（owner-only）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/maintenance/image-gc/preview?grace_hours=24` | 预览孤儿文件，不删除 |
| POST | `/api/maintenance/image-gc/run?grace_hours=24` | 手动执行清理（不可撤销） |
| GET | `/api/maintenance/image-gc/image?name=&tier=thumb\|medium` | 读取孤儿图缩略图/中图（**owner-only**，name 必须在当前孤儿清单内，否则 `404`） |

- `grace_hours` 默认 24，范围 `1~720`，越界 → `422`。
- 处理三档图片目录与 `documents/` 附件目录中超过宽限期、且 `items` / `spaces` / `users.avatar_file` / `item_documents.filename` 都不引用的 `uuid[_m|_t]` 文件（`jpg/jpeg/png/webp/pdf`）；其他文件一律跳过。**用户头像与已引用附件均计入引用集，不会被误清理。**
- 响应：`dry_run, grace_hours, scanned{kind:n}, orphan_count, orphan_bytes, skipped_non_uuid, skipped_recent, orphans[], deleted_count, deleted_bytes`；`orphans[]` 每项含 `name / kind / bytes / path`。
- 服务端定时扫描默认关闭，可用 `TIDY_GC_ENABLED=true` 开启；详见 `docs/DEPLOY.md`。
- 导出与清理并发时，个别图片可能刚好消失：`/api/export?include_images=true` 会静默跳过不可读文件，备份 zip 可能缺图。

## stats（消耗统计）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/stats/consumption?house_id=&days=30&tz_offset_minutes=0` | 按客户端日历日聚合近 N 天消耗，`days` 1~365（越界 422） |

- `tz_offset_minutes`：客户端本地时区偏移（东八区 = 480）。`created_at` 存 UTC，日界与分组按该偏移折算，消除「服务器 UTC、用户东八区」的日期错位。
- 无消耗的日期补 0（客户端可直接画图）。响应：`[{"date": "YYYY-MM-DD", "consumed": 当日消耗数量, "changes": 当日消耗次数}]`。
- **消耗口径（v1.13.13 明示）**：只统计 `quantity_logs.delta < 0` 的流水，**全源计入**——`manual` / `scan` / `barcode` / `ai` / `import` / `loan` 一视同仁（导入产生的负 delta 也算消耗），不做来源过滤；PUT 全量编辑不写流水、不计入；借出 / 归还不写数量流水、不计入。`consumed` = 当日 `sum(-delta)`，`changes` = 当日负流水条数。

## books（图书查询，ISBN 扫码）

数据源链、缓存与配额说明见 [README](../README.md#图书查询isbn-扫码录入)。除 `GET /api/books/health` 外均需 JWT；数据源 Key 经 `X-Book-Config` 请求头下发（留空沿用服务端环境变量）。

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/books/health` | 无鉴权健康检查，返回 `{"status": "ok", "offline": bool}`（CI smoke 与 NAS 探活用；`offline=true` 表示强制离线） |
| GET | `/api/books/lookup?isbn=&refresh=0` | ISBN-13 查书（书名/作者/出版社/封面/简介），多源合并 + 缓存；**v1.13.11**：清洗只去空白与连字符，ISBN-10 需过 mod-11 校验位才重算 13 位，非法 `400 invalid ISBN-13`；`refresh=1` 跳过缓存；配额上限取 `min(客户端 X-Book-Config limit, 服务端 BOOKSVC_DAILY_LIMIT)` |
| GET | `/api/books/search?q=&limit=20` | 关键词搜书；**v1.13.11**：计入服务端日配额（`BOOKSVC_DAILY_LIMIT`），超限 `429 今日图书查询已达上限，请明天再试` |
| GET | `/api/books/subject/{subject_id}` | 书目详情，不存在 `404`；**v1.13.11**：命中缓存不计配额，打上游前占一次日配额，超限 `429` |
| GET | `/api/books/covers/{name}` | 图书封面文件，不存在 `404` |

缓存与下载的封面落在数据卷 `booksvc/` 子目录（随数据卷一起备份，见 `docs/DATABASE.md`）。

## 兼容与弃用标注（v1.13.12 第 13 项）

全量端点对账（服务端 111 条路由 + `/api/health` 的 GET/HEAD vs 客户端 `app/lib/**` 调用点）：**未发现无调用方的删除型死端点**——每条路由都有调用方（`books/*` 经 `books_api.dart` 传输层组合路径调用、`images/{original,medium}` 与 `maintenance/image-gc/image` 由 URL 拼接调用），故本版**不删任何端点**，仅作下列标注：

| 端点 / 参数 | 标注 | 说明 |
| --- | --- | --- |
| `POST /api/items/{item_id}/quantity` 的 `source=barcode` | 保留兼容 | v1.13.12 第 11 项起新口径为 `scan`；旧客户端仍发 `barcode`，白名单保留并原样记账 |
| `PUT /api/items/{item_id}/attributes` 的旧「整表替换」语义 | 已弃用（v1.13.0 起） | 现为 merge-upsert：`value=""` 删键、其余 upsert、未出现的键保留 |
| `GET /api/items/attributes?house_id=` | 保留（批量读取） | v1.9 新增的批量读，仍被客户端调用 |
| `POST /api/houses/join`、`POST /api/houses/{house_id}/leave`、`DELETE /api/houses/{house_id}/activity` | 保留（本版补齐/订正文档） | 此前文档误记为 `POST /api/houses/{house_id}/join` 与 `DELETE …/leave`，本版按实现订正 |

## 请求侧死字段清单与枚举白名单（v1.13.13 第 12 项）

**死字段（请求里传了也不生效）**——共 6 个，全部集中在 `POST/PUT /api/items` 的请求体（Pydantic 默认忽略未声明字段，不会报错）：

| 字段 | 现状 | 说明 |
| --- | --- | --- |
| `original_space_id` | 客户端 `Item.toJson()` 会带，`ItemIn` 未声明 | 回收站原位置记忆，只能由服务端在移入回收站时维护 |
| `original_house_id` | 同上 | 同上 |
| `modifier_id` | 同上 | 服务端每次更新自动写当前用户 |
| `created_at` | 同上 | 服务端 `_now()` 生成 |
| `creator_id` | `ItemIn` 声明了但 `create_item` 从不读 | 恒取当前登录用户 id（文档旧文案「缺省取当前用户」易误读为可指定） |
| `updated_at` | `ItemIn` 声明了但 `create_item/update_item` 从不读 | 判新走查询参数 `expected_updated_at`（CAS），不读 body |

另有 `PUT /api/attributes/bind/{category_id}` 的 body `category_id` 服务端不读（见上文），客户端已不再发送。

**枚举白名单（服务端校验，非法即 `422`/`400`）**：

| 字段 | 允许值 |
| --- | --- |
| `quantity.source` | `manual` / `scan` / `barcode`（旧兼容保留）/ `ai` / `import` / `loan` |
| `attributes.type` | `text` / `number` / `date` / `select` / `multi_select` / `duration` / `link` |
| `spaces.type` | `room` / `container` / `sub_container`（特殊类型 `pending`/`trash`/`recycle` 只能由服务端维护） |
| `notifications.type` | `expire` / `low_stock` / `update` / `loan_due` |
| `items.tracking_mode` | `qty` / `serial` |

## CORS 说明

v1.13.6 起服务端 CORS 由环境变量 `TIDY_CORS_ORIGINS` 指定来源白名单；未配置时保留 `allow_origins=["*"]` 兜底但 `allow_credentials=False`（不再 `*` 与 credentials 同开），配置后仅放行所列来源且 `allow_credentials=True`。Flutter App 直连不是浏览器、无 CORS 预检，默认配置对 App 零影响。
