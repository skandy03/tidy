# 服务端时间字段治理评估（v1.9.0 E 组评估；v1.10.0 边界层规范化已落地）

> 结论先行（v1.9.0 原批）：**本批不改服务端时间字段**。v1.8.4 已在 App 显示侧修正用户可感知的 8 小时偏差；服务端系统性改造牵一发动全身，收益不足以覆盖本批风险。本文存档影响面与迁移路径，供后续独立批次决策。

> 状态更新（v1.10.0）：数据库仍统一存 naive UTC，未做 schema / 历史数据迁移；已在边界层完成规范化——API 与备份时间点输出 ISO 8601 UTC `Z`、日历日期按墙上时间不换算、客户端 `parseServerTime()` 双读并按本地时区展示。第 4 节「系统性 DB 改造不做」结论不变；落地清单见 §5.5。

> 状态补记（v1.13.0）：因家庭 AI 配额可信日界，已做 schema v10→v11 迁移（新增 `house_ai_config.tz_offset_minutes`，仅此一列）；数据库时间列仍统一存 naive UTC。§5.4「不新增数据库迁移版本」仅指 v1.10.0 当时边界层治理范围，不代表此后版本不因业务字段新增迁移。

## 1. 现状

- 服务端「创建/更新/加入/过期」等业务时间列统一存 **naive UTC**（`datetime.now(timezone.utc).replace(tzinfo=None)`），SQLite 落库为不带时区后缀的字符串。
- App 侧（v1.8.4 起）用 `utils/server_time.dart` 把服务端 naive UTC 按 UTC+8 解析成本地时间显示；CAS / 撤销 / 游标分页仍以服务端原始字符串比对，不经过显示侧解析。
- 影响面（写路径）：`models.py` 中所有 `created_at/updated_at/joined_at/expires_at/used_at/production_date/expire_date/opened_date/purchase_date`，以及 `services/activity.py` 动态写入时间、`routers/houses.py`、`routers/items.py`、`routers/codes.py` 等。

## 2. 影响面与耦合点

| 耦合点 | 为何敏感 |
|---|---|
| CAS（乐观锁） | 客户端回传 `updated_at` 与库内比对判新旧；一旦改时区语义，历史 naive 值与新值混存会导致误判「别人改过」，写入被拒 |
| 撤销 / 动态游标 | `house_activity_logs` 用自增 id + `created_at` 排序做 `before` 游标分页；时间语义漂移不影响 id 游标，但影响按时间的滚动清理（90 天） |
| 回收站恢复、过期提醒 | 以日期字符串比较判定过期/临期；改时区会让同一天物品归到相邻日 |
| 导出/导入 | manifest 携带原始时间字符串，跨版本互导时新旧语义混存 |
| 历史数据 | 现有库全部是 naive UTC；直接切换为带时区或 UTC+8 存储，需要一次性迁移全部时间列，且无法区分「已迁移」与「本来就是本地时间」的值 |

## 3. 迁移路径（备选，供后续批次）

1. **方案 A：统一存带时区的 UTC（推荐长期）**
   - 所有时间列改为 `TIMESTAMP WITH TIME ZONE` 语义（SQLite 无原生类型，需约定统一 `Z` 后缀 ISO8601 字符串）。
   - 迁移脚本：对历史 naive 值追加 `Z`（视为 UTC），新写入统一带时区。
   - 风险：CAS 比对、游标分页、导出包格式都要同步改；App 端解析要兼容新旧两种值一段时间（双读）。
2. **方案 B：统一存东八区本地时间（不推荐）**
   - 写入改 `datetime.now(timezone(timedelta(hours=8))).replace(tzinfo=None)`。
   - 缺点：丢失时区信息，跨境部署/夏令时场景不可扩展；且与现有 naive UTC 历史值无法无损衔接。

两方案都需要「双读过渡期」：App 与服务端至少跨两个版本同时识别新旧格式，不能一次切换。

## 4. 收益与风险结论

- **收益**：消除服务端层的时间语义歧义，为将来多时区部署、服务端定时任务的本地时间口径打基础。
- **风险**：CAS 误判会导致写入失败（高）；动态清理/过期提醒日期漂移（中）；导出包跨版本兼容（中）；需要 App+服务端双读过渡（工程量大）。
- **决策**：当前用户可感知问题已在 v1.8.4 显示侧解决，服务端改造属于「内部正确性」而非「用户可见 bug」。本批（v1.9.0）已有 v7 迁移 + AI 服务 + 头像 + 两项加固，容量与回归面已满；时间治理另立独立批次，配套完整的双读回归与数据迁移演练后再动手。

---

## 5. 规范化目标态（v1.10.0 起，边界层治理）

> 范围：**不改数据库 schema、不改历史数据、不改服务端 naive UTC 存储语义**；只在「写入 helper / API 输出 / 备份格式 / App 解析边界」统一口径。这是对第 4 节「服务端系统性改造不做」的补充，不推翻该结论。v1.13.0 的 v10→v11 迁移仅新增家庭时区配置列，不改任何时间列存储语义。

### 5.1 字段语义分类（先分类，再决定格式）

| 类别 | 字段 | 口径 | 格式 |
|---|---|---|---|
| 时间点（instant） | `created_at` / `updated_at` / `joined_at` / `expires_at` / `used_at` / `quantity_logs.created_at` / `house_activity_logs.created_at` / `app_notifications.created_at` | 服务端生成，存 naive UTC | API / 备份 v2 输出 `2026-12-16T08:30:00.123456Z` |
| 日历日期（civil date） | `purchase_date` / `production_date` / `expire_date` / `opened_date` | 用户选择的「墙上日期」，不参与时区换算 | 备份 v2 输出 `YYYY-MM-DD` |
| 统计偏移参数 | `tz_offset_minutes` | 客户端本地时区偏移，东八区 = 480 | 仅用于统计日界折算，不写库 |

**禁止**：把日历日期字段当时间点做 `+8/-8`；禁止对同一类字段有的带时区、有的不带。

### 5.2 各层约定

- **数据库层**：SQLite `DateTime` 列继续存 naive UTC，`models.py` 的 `_now()` 统一走 `timeutil.utc_now_naive()`。
- **服务端工具层**：新增 `server/app/timeutil.py` 作为唯一时间入口：
  - `utc_now_naive()`：写库用；
  - `utc_now_z()` / `to_iso_z()`：API 与备份输出用；
  - `parse_legacy_or_z()`：导入与 CAS 双读（naive 按 UTC、`Z`/`±hh:mm` 转 UTC 后去 tzinfo）；
  - `to_date_string()`：日历日期格式化，不做事后换算。
- **API 层**：时间点字段统一序列化为 ISO 8601 UTC `Z`；旧客户端（v1.8.4+）已能解析带后缀时间。
- **App 层**：`parseServerTime()` 双读旧 naive UTC 与新 `Z`；新增 `parseServerDate()` 处理日历日期；展示时才转本地时区。
- **CAS / 比较链路**：`expected_updated_at` 与库内 naive UTC 比对，兼容 naive / `Z` / `±hh:mm` 三种输入，归一到 naive UTC 后比较，不做展示侧解析。
- **备份层**：`schema_version=2`，新增 `time_convention` 声明；`exported_at` 改为 UTC `Z`；时间点带 `Z`、日历日期为 `YYYY-MM-DD`；导入兼容 v1 旧备份。

### 5.3 兼容矩阵

| 组合 | 支持 | 说明 |
|---|---|---|
| 新服务端 + 新 App | ✅ | 目标状态 |
| 新服务端 + App v1.8.4+ | ✅ | 旧 App 已双读带后缀时间 |
| 新服务端 + 更老 App | ⚠️ | Release 标注建议 App ≥ v1.8.4 |
| 旧服务端 + 新 App | ✅ | 新 App 继续兼容 naive UTC |
| v1 备份 → 新服务端 | ✅ | 长期兼容，旧 naive UTC 原样归一 |
| v2 备份 → 新服务端 | ✅ | 新增能力 |
| v2 备份 → 旧服务端 | ❌ | 不承诺，Release 标注需 v1.10.0+ |

### 5.4 不变项

- 不改 `datetime.now(timezone.utc).replace(tzinfo=None)` 的存储结果；
- 不改 `stats.py` 的 `tz_offset_minutes` 统计口径；
- 不改家庭动态 90 天清理、邀请码过期、过期提醒的比较逻辑；
- 不迁移历史数据，不新增数据库迁移版本（指 v1.10.0 边界层治理范围；v1.13.0 另因 `house_ai_config.tz_offset_minutes` 做 v10→v11 迁移，不涉及历史时间列改写）。

### 5.5 落地清单（v1.10.0 已完成）

| 批次 | 内容 | 状态 |
|---|---|---|
| C0 | 冻结规范与字段分类清单（本节 5.1~5.4） | ✅ |
| C1 | `server/app/timeutil.py` 统一工具层，接入 7 处写路径（models/services/routers） | ✅ |
| C2 | API 时间点输出 ISO 8601 UTC Z；日历日期保持原样；CAS 双读兼容 | ✅ |
| C3 | 导出/导入升级 v2（`schema_version=2` + `time_convention` + `exported_at` UTC Z），v1 兼容 | ✅ |
| C4 | 客户端 `parseServerTime` 双读 + 新增 `parseServerDate`；通知日期显示本地时区修正 | ✅ |
| C5 | CI 增加 `TZ=Asia/Shanghai` 全量 pytest + 双时区不变性测试 | ✅ |
| C6 | 文档/CHANGELOG/发版台账同步，v1.10.0 tag / Release / APK 闭环 | ✅ |

各批次均通过 CI 门禁（`backend-tests` + `build`，含 `flutter analyze` / `flutter test`）。CAS `expected_updated_at` 的客户端回传仍走原始串 `toIso8601String()`，服务端 `_parse_cas` 兼容 Z 后缀，未破坏撤销/并发编辑链路。
