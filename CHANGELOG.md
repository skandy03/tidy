# 更新说明

## v1.15.4

真机反馈 8 项 + 外部评审 A 类 + 外观诊断 W 类的综合收口版「安全可靠性收尾 + 视觉体验专项」。**schema 仍 v12、`min_client_version` 仍 `1.15.0`、无数据库迁移**；本版**含服务端小修**（回收站保留期止血 + AI 上游 DNS fail-closed），NAS 需拉新镜像重启后再装新 APK；与 v1.14.0~v1.15.3 同正式 keystore 签名，可直接覆盖安装。

此版本更新内容包括：

1. **真机反馈 8 项**：① 品牌母题罐盖与罐身间隙改动态公式 `jarTop = 35 + 3.42 + strokeWidth`（间隙不再被居中描边吃掉）；② 空间管理顶部「浏览全部空间」重复 chip 删除、容器 chip 条左对齐；③④ 空间/子空间网格 `childAspectRatio` 统一 0.78 + 三处 meta 两行省略，143 件物品不再撑破卡片；⑤ 「我的」设置搜索框上移到屋主卡下方；⑥ 家庭动态三排筛选 chip 收进卡片容器（与概览卡同宽同圆角），概览卡置顶；⑦ 服务器三按钮顺序改为 测试连接 → 管理地址 → 退出登录；⑧ 修改密码新密码框补提示「至少 6 位，不超过 72 字节（中文按 3 字节计）」。
2. **A1 回收站保留期止血（服务端）**：purge 只清 `type=recycle` 空间内的过期物品（垃圾桶 `type=trash` 的条目同样带 `deleted_at`，此前会被误删）；物品离开回收站/垃圾桶（改 space 或移出）一律清 `deleted_at` / `original_space_id` / `original_house_id`；逐件 try/rollback，单件失败不阻塞整批；新增 7 个回归用例。
3. **A7 AI 上游校验 fail-closed（服务端）**：`_validate_upstream_host` 在 DNS 解析失败时不再放行，改为直接报「接口地址无法解析」；`_upstream_path_problem` 改结构比对（scheme/host/port），不再触发 DNS。
4. **A2~A6、A8~A9 客户端与工程收口**：二维码标签页绑码生成中禁用打印/分享/直印热敏并显示进度条与提示；逐件（serial）模式数量只读恒为 1；首页未读角标改矩形 + pill 圆角（99+ 不再拉成椭圆）；跨服邀请文案如实说明需先切服务器并重新登录；分类删除确认文案与服务端一致（物品保留、仅清引用）；`.dockerignore` 补 `server/**/.env*` 与 `server/**/*.pem`；设置备份白名单补 `card_density`；客户端 `X-Tidy-Client-Version` 对齐为 `1.15.4`。
5. **W1 色板收尾**：属性类型身份色换达标五色（`#0D89ED/#429846/#C37400/#AF2CC5/#AB8000`，兜底 `#868686`）、功能分区图标绿换 `#429846`、删除零消费的 `modelType` / `entryMode` 死表、淡底 `tintSoft` 0.15 → 0.12。
6. **W2 启动屏深色补全**：`flutter_native_splash` 补 `color_dark #121512` / `image_dark`，并新增 192px 透明底字形源图（普通 + Android 12 圆蒙版安全区各深浅两张），重跑生成器不再抹掉深色套或放大裁切图形；iOS 侧保持手工资产（`ios: false`）。
7. **W3~W6 外观收口**：服务器卡 dns 图标换 `storage_outlined` / `lan_outlined`；共用筛选 chip 改 Material + InkWell 带水波纹（48dp 命中区不变）；三处扫码成功加轻触觉；新增 `AppSpacing.fabClearance = 88` 统一 8 个 FAB 列表页底部留白；金额展示全走 `formatCurrency`（首页日均 / 断舍离 / 物品总价 / 物品卡），未估价写「未估价」、占位统一「—」，资产清单 PDF 不再直出 `¥0.00`。
8. **守卫与门禁**：新增 `v1154_guard_test.dart` 13 条静态落点守卫（A2~A9、W1~W6）；Golden 28 张有意更新（W1 淡底 / W4 chip / W5 留白 / W6 金额）。

门禁：pytest 493 passed / 4 skipped、`flutter test` 662 passed（含 Golden 32）、`flutter analyze` 139 info / 0 error / 0 warning、`flutter pub get --enforce-lockfile` 通过；CI push / image / release 三绿，GHCR `:1.15.4` + `:latest`。

## v1.15.3

纯客户端视觉体验专项「品牌母题与空态 + 密度与深色再校 + 转场与无障碍 + 空间层级弱化」。**schema 仍 v12、`min_client_version` 仍 `1.15.0`、无数据库迁移、服务端零业务改动**；服务端与 APK 不必强绑，NAS 按常规拉新镜像即可，与 v1.14.0~v1.15.2 同正式 keystore 签名，可直接覆盖安装。

此版本更新内容包括：

1. **A5 品牌母题 + B2 空态与品牌落点**：新增 `BrandMotif` 单色线稿组件（`none/jar/jarCheck`，与 `logo_brand.png` / `logo_dark.png` 同源），`EmptyStateView` 加 `motif` 参数且默认 none 保持管理类空态图标；首页数据空、暂无空间、清单空、借出空、通知空五处改为品牌化空态；关于页右下 6% 不透明度母题淡水印；PDF 快照封面与页眉加 24pt 品牌 logo（缺失降级不画）。
2. **C3 打印标签尺寸与校准**：系统打印 `QrLabelCard` 左上 20dp 母题角标进 `RepaintBoundary`（不侵入二维码静区）；热敏 `ThermalLabelCard` 高度 340dots 不变、不加角标、footer 10→11 并缩文案；新增屏显 20mm 校准方块 `CalibrationScale`，A4 拼版右下角加 20mm 实心校准方块。
3. **F1 登录页品牌回位 + iOS 显示名统一**：登录页 108dp 深浅双版 `splash_welcome*.png` +「简物 Tidy」品牌回位，模式标题降为副标题、IP 示例移入 `helperText`；加载页「简物 tidy」与 iOS `CFBundleDisplayName` / 相机用途文案统一为「简物 Tidy」，不夹带 F2/F3。
4. **B4 卡片密度双档**：新增 `CardDensitySpec` 舒适/紧凑双档（舒适 40/12/72/8/2 列，紧凑 32/8/56/4/3 列），`SettingsProvider.card_density` 默认舒适，入口在系统设置→通用（RadioGroup）；舒适档缩略图命中扩 48dp 但视觉布局不变，紧凑档禁缩略图单独点击；Golden 逐像素保持。
5. **C2 深色再校**：`RemoteImage.placeholderSurface` 深色占位底切 `surfaceContainerHighest` 消除占位块与卡片同色；`AppDataPalette.categoryDark` 深色身份色双档（明度 +10%，对深底 `#1E221E` 4.12~7.70），`categoryFor` 按亮度取色；5 张深色 Golden 有意更新。
6. **B5 转场层级**：新增 `formSharedAxisRoute` 自写 Route 工厂（fade + 0.06 横移，进 300/退 250ms，减弱动效直达终态），录入四类表单目的地接入、扫码相机保持默认、不引 `animations` 包；有图网格卡→详情封面 Hero 飞行（tag 带来源前缀防双 Tab 冲突，`flightShuttleBuilder` 固定超椭圆+cover，选择模式/无图不飞）。
7. **C4 无障碍视觉收尾**：`a11yMediaQueryBuilder` 在 `highContrast` 时一处把 `outlineVariant` 提升为 `outline`；位置选择器 / 错误态 / 分类风险项描边单独改 `outline`；新增 1.3× 无障碍 Golden 14 张（`docs/images/a11y/scale13_*.png`，7 场景 × 深浅），并修复统计页「近30天消耗」摘要行 1.3× 右溢出 13px；全局 `maxTextScaleFactor` 维持 1.3，1.6× 三页试点与 48dp 容器 `minHeight` 留待真机走查后再放宽，不追 2.0×。
8. **D3 空间层级深度弱化**：空间页顶部新增容器 chip 切换条（全部 / 一级容器 / 浏览全部层级，复用 `AppFilterChip` 与既有 token），物品仍在一级、容器在切换层；原层级页入口双保留（顶部 chip + AppBar 树图标），不重构空间数据模型与拖拽；详情页完整位置路径常显（位置 chip `maxLines: 2` + Tooltip），空间页 4 张 Golden 有意更新。
9. **守卫与门禁**：`brand_visual_guard_test.dart` 追加 A5/B2/C3/F1、B4/C2、B5/C4、D3 四组静态落点守卫；`docs/redesign-vision.md` 同步 C4 1.6× 门槛与 D3 决策记录。

门禁：pytest 485 passed / 4 skipped、`flutter test` 648 passed（含 Golden 18 + 1.3× Golden 14）、`flutter analyze` 139 info / 0 error / 0 warning、`flutter pub get --enforce-lockfile` 通过；CI push / image / release 三绿，GHCR `:1.15.3` + `:latest`。

## v1.15.2

零迁移小修版「回滚 E-2 依赖 hash 锁，回到 v1.15.0 浮动依赖模式」。**schema 仍 v12、`min_client_version` 仍 `1.15.0`、无数据库迁移**；服务端与 APK 不必强绑，NAS 按常规拉新镜像即可，与 v1.14.0~v1.15.1 同正式 keystore 签名，可直接覆盖安装。

此版本更新内容包括：

1. **回滚 E-2 依赖 hash 锁**：`Dockerfile` 回退为 `FROM python:3.12-slim` + `COPY server/requirements.txt .` + `pip install --no-cache-dir -r requirements.txt`；删除 `server/requirements.lock.txt`（28 包 49 sha256）与 `server/tests/test_z_e2_lock_contract.py`。此后每次镜像重建均取满足 `>=` 约束的最新兼容依赖，不再手工维护 amd64 + arm64 双架构哈希；已部署 NAS 不会自动变更，仍须 `sh deploy.sh upgrade` 拉新镜像。
2. **完整保留 v1.15.1 其余成果**：E-8 结构化 JSON 日志、`X-Request-ID` 与 `tidy.audit` 安全事件留痕；真机 UI-1~8 主题层钉色与版式修复、Golden 基准与守卫测试全部保留。v1.15.1 历史发版记录不改写。

门禁：pytest 485 passed / 4 skipped、`flutter test` 630 passed（含 Golden 18 张）、`flutter analyze` 139 info / 0 error / 0 warning、`flutter pub get --enforce-lockfile` 通过；CI push / image / release 三绿。

## v1.15.1

零迁移小修版「服务端可复现与可追查 + 真机 UI 八项可读性/版式修复」。**schema 仍 v12、`min_client_version` 仍 `1.15.0`、无数据库迁移**；服务端与 APK 不必强绑，NAS 按常规拉新镜像即可，与 v1.14.0~v1.15.0 同正式 keystore 签名，可直接覆盖安装。

此版本更新内容包括：

1. **E-2 依赖可复现**：新增 `server/requirements.lock.txt`（28 个生产包逐一精确到版本与 sha256，含 Linux 下 `uvloop`），`Dockerfile` 基础镜像 pin 到 `python:3.12-slim@sha256:df5f432ededef71dda688441d1e57f631b2427541ac6cce5cf65da41745d3f76` 并启用 `pip install --require-hashes`，构建期依赖漂移即失败；用户部署的 `docker-compose.yml` / `deploy.sh` 仍用 `:latest`，无需每次改版本号。
2. **E-8 结构化日志与请求 ID**：新增 `server/app/observability.py`，全请求输出单行 JSON 日志（ts / level / logger / request_id / user_id / method / path / status / duration_ms），响应头回显 `X-Request-ID`；登录失败/成功、改密、撤销全部会话、成员角色变更、家庭 AI 配置留痕为 `tidy.audit` 安全事件，敏感字段（密码 / token / api_key 等）递归脱敏为 `***`。
3. **真机 UI-1~3 主题层钉色**：`appBarTheme.titleTextStyle` 与 `dialogTheme.titleTextStyle` / `contentTextStyle` 显式钉 `scheme.onSurface`，一次覆盖顶栏与全库 68 处 `AlertDialog`（含导出只读快照、CSV 选择导出家庭、修改密码、家庭动态撤销确认框），深浅双态对比度 ≥7:1 守卫；不逐页打补丁。
4. **真机 UI-4~8 版式与可发现性**：录入五入口「手动录入」图标容器与其他四卡统一为 56×56 淡填充圆角块；设置搜索栏从「通用设置」卡内抽出为卡外上方独立页级搜索栏；提醒设置去重复的 7/14/30 天 preset、保留步进器并统一「提前 N 天」文案；服务器三按钮改一行三等宽；家庭动态「近期动态概览」置顶、三行筛选统一行距；待购清单右上角改「勾选入库 / 仅标记」带文字切换 + 完整 tooltip + SnackBar 提示。
5. **守卫与门禁**：`brand_visual_guard_test` 新增主题钉色与八项静态落点守卫；Golden 基准 `entry_light.png` / `entry_dark.png` 随 UI-4 更新；新增 `test_z_e2_lock_contract.py` / `test_z_e8_observability.py`。

门禁：pytest 487 passed / 4 skipped、`flutter test` 630 passed（含 Golden 18 张）、`flutter analyze` 139 info / 0 error / 0 warning、`flutter pub get --enforce-lockfile` 通过；CI push / image / release 三绿。

## v1.15.0

大版本「服务端安全可靠性收尾 + schema v12 迁移四项 + 客户端状态与视觉体验专项 + 品牌视觉 + 工程债转正」。**本版有数据库迁移（schema v11→v12），服务端与 APK 必须同步升级**：NAS 先 `sh deploy.sh upgrade`（旧库自动跑 v11→v12 迁移、迁移前自动备份 `tidy.db.pre-v12-*.bak`）再装新 APK；`min_client_version` 已升 `1.15.0`，旧 APK 连 v12 服务端会被引导升级（不返回 426 硬拒）。签名身份不变（`47:B8:0B:A2:…:91:E5:80` 同正式 keystore，v1.14.3 → v1.15.0 可直接覆盖安装）；导出格式仍为 v5，旧备份可无损恢复到 v12 库；不新增 pub/pip 依赖。

此版本更新内容包括：

1. **服务端安全可靠性（S1~S4）**：XLSX 读取把「归档条目数 / 解压总量 / 文件长度」三项预算前移到 decode 之前（防解压炸弹，同时更正 v1.13.0 段的失实说明）；成员移除、借出创建、屋主转移三条读-判-写补 `get_db_write` 写锁串行化；AI 配额预占遇锁忙改 fail-closed 不再放行不计数，扣回按**预占日**（跨 0 点不泄漏计数）；删标签在同事务按逗号拆分精确清洗 `items.tags`（「菜」不再误伤「菜单」），属性影响数改服务端权威 `count`。
2. **schema v12 迁移四项（M1~M4）**：`items.deleted_at` 软删时间（与 `updated_at` 解耦，不触发 CAS 409）+ 回收站保留期默认 30 天（`TIDY_RECYCLE_RETENTION_DAYS`，0=关闭）；`quantity_logs.actor_id` 记实际操作者（历史行 NULL 兼容）；`house_memberships.is_default` 用户-家庭级默认标记（双读兼容一版：membership 优先、回退 `houses` 列；写路径双写）；`items.price` 改整数**分** + `currency`（API / 导出仍以「元」浮点表示，边界显式 ×100 / ÷100，导出格式保持 v5）。四个独立幂等迁移函数，迁移前自动备份 `tidy.db.pre-v12-*.bak`。
3. **客户端状态与数据（A1~A6）**：统一过期过滤 helper（首页今日待办 / 统计页 / 过期子页同一口径，锁定同 fixture 单测）；共享 `UnsavedGuard`（离开保护复用到详情页 / 周期维护 / 扫码源卡 / 空间编辑）；切换服务器档案末尾显式 `await` 整组重载（五个 provider `resetForServerSwitch()`，两服务器数据不串）；失效通知 SnackBar 带「删除该通知」动作，家庭动态改为滚到底 / 显式「标已读」再写已读（不再进页即灭红点）；`min_client_version` 升级引导（语义版本比对、可跳过、每次启动提示、不硬拒）；搜索历史只在提交 / 点历史项 / 失焦三态写，键按家庭落 `house:` 作用域。
4. **视觉体验八项（V1~V8 + R25②）**：详情页数量卡补「总计 N · 可用 M · 借出 K 件」三元行（借出 > 0 可点直达）；借出提交前摘要行 + 输入阶段拦截超可用量，归还弹窗三元摘要；网格/列表切换保留搜索词 / 筛选 / 排序 / 滚动锚点 / 多选且不重复加载；搜索结果关键词高亮（含空间路径 badge）+ 已选条件单个移除 + 筛选区折叠收纳 + 排序改用户词汇；附件上传五态状态机（处理中 / 上传中 / 失败重试 / 移除 + 替换文件二次确认），封面分态文案；设置页搜索（标题 / 解释 / 关键词任一命中）+ 空结果提示；`StatusVocabulary` 五态（已过期 / 临期 / 借出 / 待购 / 盘点）颜色 / 文案 / 图标三要素固化；组件边界清单与 token 准入写进 `docs/redesign-vision.md` §11。
5. **交互与功能（R17 / R18 / R19 / R24 十项 / P1-3 / CARD-EN2 / G17）**：AI 预填字段级撤销（快照扩至 13 字段，含二级分类 / 标签 / 动态属性 / 封面引用，来源区分 扫码 / AI 视觉 / AI 聊天）；热敏配对权限分流改结构化异常 `ThermalPermissionDenied`（不再靠中文 `contains('权限')` 判定）、重试按钮 48dp、Android 定位服务引导；58mm 打印逐张进度回调「正在打印 i/N」；R24 十项（附件加载失败改错误态与重试、维护区独立重试入口、Key 默认遮蔽可切明文、快照导出防抖与进度、统计导出防抖与临时文件回收、AI 配额字段级校验、搬家箱两步写失败汇总、订单批量预览三态胶囊、CSV 错误清单确认前可见）；邀请二维码 payload 补 `&server=`（向后兼容旧码，扫码端跨服务器确认），服务端 `TIDY_INVITE_DEFAULT_HOURS` 可配（默认 72h，夹 1..168），已加入态可撤销剩余次数；物品卡默认模式不再自动进价格卡（仅显式 `displayMode='price'` 才渲染，有过期日期仍走 expire）；换签升级引导卡（四步迁移清单，首启显示、可不再提示）。
6. **视觉治理（R23③ + R12①/G19）**：`Theme.of(context).textTheme` 门面全库收口到 `AppText.*`（82 处 / 24 文件）并加静态守卫（除 `app_text.dart` 自身外命中数必须为 0）；Golden 弃手写合成 mock 改为真实页面渲染（本地假后端 + 14 个真实 Provider 装配），五个一级入口 × 浅/深 = 10 张 + 场景矩阵 8 张（全 0 折叠 / 无借出三格 / 价格模式 / 空态）共 **18 张 390×844**，PIL 复核中文无 ▯▯。
7. **品牌视觉（A1~A4）**：图表系列色 `chartSeries` 换新板（7 色换值、3 色不动，浅页底 #FAFAF7 / 深底 #1E221E 双底均 ≥3:1），统计饼图分类维度优先取分类身份色；分类身份色 5 色与 `chartSeries` 同源对齐；新增自适应图标（`mipmap-anydpi-v26/launcher_icon.xml` + 五密度前景层 + `values/colors.xml`）与通知小图标 `ic_stat_tidy`（五密度白色剪影，初始化与 4 处小图标接入）；启动屏深色态实盘核对已闭环（`values-night` + `drawable-night`，不白闪），不改代码、守卫测试锁定。
8. **工程债转正（E-10 / E-12 / 69 条 lint）**：新增 OpenAPI 契约测试 `test_z90_openapi_contract.py`（7 条：端点存在 / 响应形状 / 请求必填 / AI 配置只含 usage 数字不得出现 prompt·messages·content / 线上 health 与 ai-config 形状）；`AiConfigOut` 增 `ai_daily_effective_quota`（生效上限，含服务端默认回退），`FamilyAiCard` 展示「今日已用 / 上限」并在 ≥80% 与用完时给软提醒（不阻断，超限仍由服务端 429 拦截）；69 条 `use_build_context_synchronously` 逐条审并修（跨 await 的 Provider / 标量 / `ScaffoldMessenger` 提前缓存，不做行为相邻重构），顺手清 3 条 `unnecessary_import` + 1 条 `annotate_overrides`，`flutter analyze` info 212 → **139**，CI Analyze 上限闸同步收紧 243 → 139。

门禁：pytest 481 passed / 4 skipped、`flutter test --exclude-tags ui_golden` 610 passed、Golden 18 passed、`flutter analyze` 139 info / 0 error / 0 warning、`flutter pub get --enforce-lockfile` 通过；CI push / image / release 三绿。

## v1.14.3

D7 视觉二次收敛与连接页提示纠偏补丁：把总台账中仍存在的字阶、图标尺寸、筛选标签与分类表口径集中收口，并修正实机连接排查暴露的两处提示误导与空间页标题垂直跳动。共 9 组，**纯客户端迭代：服务端零业务改动、无数据库迁移（schema 仍 v11）、依赖不动、冻结 ColorScheme 数值不动、公网明文白名单不动、与 v1.14.2 使用同一正式 keystore 签名，可直接覆盖安装，NAS 无需升级镜像**。

此版本更新内容包括：

1. **字阶拉开层级（R25① / R13 / 顶栏字阶）**：统计页主数值 22sp→28sp、辅助数值降 14sp；「空间管理 / 统计 / 我的」等 AppBar 页面标题从 16sp `titleMedium` 抬到 §2.1 规范的 22sp `titleLarge`，与 Golden 出图一致；AppBar / SnackBar / Dialog / Chip 六处组件主题统一取已 pin 中文 `textTheme`，10 张 390×844 设计示意稿重拍。
2. **形状与颜色不再单打独斗（R25③ / R23④⑦）**：录入五入口图标块分「圆形 / 圆角方 / 描边」三态；危险确认框按 §4.8 补 40dp 圆底 + 24dp error 前置图标；7 处非语义 filled 图标转 outlined（仅两处 M3 导航选中态保留 filled）。
3. **尺寸与标签全量收口（R23②⑥）**：`AppIconSize` 扩至全档，26 文件 38 处裸 `Icon(size:)` 清零且测试反向收紧为「零裸数字」；7 文件 14 处裸 `Choice/Filter/ActionChip` 收口到带 48dp 命中的 `AppFilterChip`（提醒设置选中态按裁决统一为无勾胶囊）。
4. **分类表、卡头与空间页节奏（R23⑧⑤ / 第 9 组）**：三份 11 项分类图标表合一、未知分类统一 fallback、组合角标抬到 ≥16dp；「周期维护」与「附件」卡头抽共享 `SectionCardHeader`；空间页顶层列表去掉多余 16dp 顶距，四分支「物品 (N)」标题垂直节奏统一。
5. **连接页提示纠偏（第 8 组）**：改服务器地址时同步清除旧登录红字；TLS 握手异常按 `WRONG_VERSION_NUMBER` 与 `CERTIFICATE_VERIFY_FAILED` 细分文案，不再把「端口未启用 HTTPS」一律误报为证书校验失败；公网禁明文闸与 Tailscale `100.64/10` 白名单零变更。

已知限制沿用 v1.14.0 ~ v1.14.2（热敏真机验证、服务端并发写锁与 AI 配额等归口 v1.15.0，见总台账 §十一~§十四）。

## v1.14.2

回归修复与体验收口补丁：修复 v1.14.0 主题层局部卡缝与 Golden 预览图中文方块，收敛假入口 / 错文案 / 裸异常 / 对比度 / 命中区等 28 项实盘缺口，并同步文档口径与 CI lint 上限闸。**纯客户端迭代：服务端零改动、无数据库迁移（schema 仍 v11）、依赖不动、与 v1.14.1 使用同一正式 keystore 签名，可直接覆盖安装、无需卸载重装，NAS 无需升级镜像**。

此版本更新内容包括：

1. **CI 与交付物修复（C1 / R12②③ / R21）**：`build-apk.yml` Analyze 步增加 ≤243 info 上限闸；`ui_golden_preview_test.dart` 给 AppBar/SnackBar/Dialog 同步加载 Noto Sans SC 并重拍 10 张 390×844 浅/深设计示意稿，消除标题栏 ▯▯ 方块；订正文档中的 780×1688 / 244 info 失实口径。
2. **外观、文案与对比度（R11 / R14 / R15 / G4~G7 / G13 / G14）**：4 页多卡补 8dp 页面级间距（不动全局 `cardTheme`）；`ErrorWidget.builder` 改中文友好提示并套主题；「今天到期」容器改 `surfaceContainerLow` 达 AA；`IconRoundButton` 命中区扩至 48dp；数量 ≤1 时左滑视觉同步「回收」；滑动比例规范与 7 处注释统一 0.32；空态与 10 处「服务器设置」入口名收敛；通知关联物品已删给明确 SnackBar；统计页措辞与口径说明统一。
3. **权限门控与异常出口（G8~G10 / R16 / A2~A8）**：借出 FAB、打印中心写操作、空间层级拖拽与放下按 `canEdit` 门控；家庭成员页等 11 处裸 `e.toString()` 收口到 `friendlyErrorDetail` / `ErrorStateView`；特殊空间名单三处合一；提醒设置页进页与 `resumed` 实查系统权限；扫码「本机兜底」补角标并用中性色；套模板不再覆盖用户已选追踪模式；危险确认弹窗与状态徽章换回统一形状/间距 token；补按钮 tooltip 与静态正则、订单入口不再误改「上次录入方式」。
4. **文档与工程卫生（R2~R5 / R9 / R26）**：家庭协作服务端版本下限更正为 ≥ v1.14.1 并补齐五版同步升级；使用指南补账号安全等五项新功能规则与设置备份明文 Key 提醒；README 导出格式更正 v5 / 18 表；API/DEPLOY/RELEASE_STATE/CHANGELOG 旧版本号与过期行号注释订正。

已知限制沿用 v1.14.0 / v1.14.1（热敏真机验证、服务端并发写锁与 AI 配额等归口 v1.15.0，见总台账 §十一~§十三）。

## v1.14.1

发布收口补丁：补齐 v1.14.0 发版台账与文档口径、CI 假绿收敛与可维护性提升、测试卫生与服务端出站建连纵深防御加固：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11），与 v1.14.0 使用同一正式 keystore 签名，可直接覆盖安装、无需卸载重装**。

此版本更新内容包括：

1. **发版台账与文档回填（D1~D6）**：`docs/RELEASE_STATE.md` 补 v1.14.0 行并同步当前版本口径；README 当前 APK / 配套镜像同步 v1.14.0；本文件 v1.14.0 第 5 项把过时 CI 描述更正为「纯 Python 解析 APK Signing Block v2 证书 SHA-256 指纹断言 + merged manifest 包名/versionName 校验」（`apksigner` 在 runner 上不可用）；`docs/API.md` 补 v1.14.0 变更摘要，`docs/DEPLOY.md`、`USER_GUIDE.md`、`ARCHITECTURE.md`、`FAMILY_SHARING.md` 现行版本口径统一到 v1.14.1。
2. **CI 可维护性与假绿收敛（C1~C7）**：新增 `.github/scripts/verify_apk_signature.py` 替代 workflow 内联 base64 校验脚本；merged manifest 缺失由 `WARN` 改为 `CHECK_FAIL`；补单 arm64 ABI 断言；3 处 `actions/checkout` 补 `persist-credentials: false`；补 pip 与 Gradle 缓存提速；`verify-pullable` 增加 `promote` 依赖并限定 tag 触发，杜绝验到旧 `:latest`；发版默认走 `scripts/release.py` 自动回写台账。
3. **测试与工程卫生（T1~T4）**：Golden 注释 `--tag`→`--tags` 并清零 1 条 `unnecessary_import`（`flutter analyze` 244 → 243 info）；`xlsx_reader_test.dart` 增 `tearDownAll` 清理每轮约 52MB 临时文件；清理 Gradle 模板 TODO 与本地空目录。
4. **服务端纵深防御（S2）**：`server/app/net_guard.py` 两处 `connect_tcp` 在 host 不匹配或已验 IP 列表为空时改为 fail-closed（抛 `httpcore.ConnectError`），不再静默回退未绑定 DNS 解析；现网调用方 host 与请求 host 严格一致，预期零行为回归；补同步/异步 fail-closed 用例。

真机复核（M3/M7/M13/D3）与离线双份备份等人工项见计划并行批，不阻断本版发版。

已知限制沿用 v1.14.0：58mm 热敏 BLE 仍为折叠入口且标注「尚未真机验证」；服务端并发写锁、AI 配额 fail-open、标签删除服务端清洗 `items.tags` 与 D7 组件字阶二轮等中大型项已归口 v1.15.0（检索总台账 `tidy_后续更新计划_v1139及以后.md` §十一~§十三）。


## v1.14.0

> **⚠️ 换签升级提示（务必先读）**：v1.14.0 起 APK 启用持久化正式 keystore 签名（证书 SHA-256 `47:B8:0B:A2:AD:1C:8A:5D:4B:E3:4B:EB:43:85:84:2C:51:B9:47:B9:3E:E5:04:26:5F:D9:30:CF:05:91:E5:80`），与 v1.13.15 及更早版本（release 走 debug 签名）证书不同。**从旧版升级到首个正式签名版需卸载重装一次**，本机设置 / 模板 / 服务器地址会被清空，**升级前务必先在旧版「设置 → 备份与迁移」导出设置备份**，装好新包后再导入；此后同签名覆盖升级，不再需要卸载。

服务端 P0 安全闸与语义收口、客户端假状态与主题层收口、正式 APK 签名与 CI 固定 keystore、Golden UI 预览批、文档上迁与 129 条 lint 清零：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时邀请码过期原子占码、幂等请求体哈希、回收站不自动销账等新口径不生效，请同批升级。

此版本更新内容包括：

1. **服务端 P0 安全闸（批次 1，S1/S2/S3/S4/S8/S10）**：出站 HTTP 一次解析并绑定已验 IP 防 SSRF/DNS Rebinding/TOCTOU（AI 与封面逐跳下载共用 `net_guard.py`）、XFF 可信代理规范化、幂等键基础治理、邀请码防爆破与归属隔离；新增 `test_z86_v1140_security.py` 专项覆盖。
2. **服务端语义与裁决落地（批次 2，S5/S6/S7/S9/S11/S13-锚点）**：S5 邀请码「占码」条件 `UPDATE` 补过期闸且成功加入不清零 IP 防爆破计数；S6 按裁决 A 收敛「移入回收站」位置逻辑 `move_item_to_recycle`，移入/删空间**不自动取消借单**，仅显式核销与物理删除条件更新覆盖 `active/overdue/partial`；S7 盘点明细、差异、消耗统计与空间子树按 `house_id` 严格隔离；S9 幂等快照并入业务主事务、日志后置，新增 TTL / 损坏快照兜底 / `body_hash` 同键异体 `409`；S11 按裁决 B 零迁移保护 `owner_transfer` 角色快照动态不被 `delete_house_activity` 删除（`all=true` 自动保留，命中指定行整批 `409`）；`.dockerignore` 补 `server/**` 下散落 db/key 后置排除。
3. **客户端平台与假状态收口（批次 3，S12/S14/F1~F5）**：S12 精确闹钟权限改委托 `canScheduleExactAlarms()` 并保护设置跳转；S14 `rendered.dispose()` try/finally、透明底混白灰度、全角标点覆盖与全局 SnackBar/错误兜底；F1 AI/扫码预填覆盖前快照、来源提示与一键撤销；F2 条码诊断对准正在编辑的源、ISBN-10 尾 X 校验与数据源标注、服务器连接拆「未验证/验证失败/已验证 · HH:mm」三态；F3 备份危险区独立分区与 danger 确认、设置导出含明文 Key 警告前置到分享前、屋主转移后果清单与提交中锁取消、「留着」可撤销；F4 `CategoryIcon` 收敛到 11 项 `categoryIconData` 映射修复 7/11 默认分类变箱子；F5 四项管理页删除确认补影响物品数与统一分类文案、家庭动态普通列表显式显示操作者姓名。
4. **主题层槽位收口（批次 4，D7）**：`app_theme.dart` 补齐 `appBarTheme`/`snackBarTheme`/`dialogTheme`/`bottomSheetTheme`/`chipTheme`、`CardThemeData.margin` 显式收口消除默认 `all(4.0)`、`inputDecorationTheme.disabledBorder`；全库未显式配色的 244 处 SnackBar 统一命中主题；`ColorScheme` 冻结数值与 `ThemeExtension` 唯一 `warning` 契约保持不变。
5. **正式 APK 签名与 CI 固定 keystore（批次 5）**：生成持久化 JKS（alias `tidy`、RSA 2048、有效期至 2054-05-16）并完成本机与 D 盘备份、配置 4 项 GitHub Actions Secret（无一个月有效期）；根 `.gitignore` 补 `key.properties`；`build.gradle.kts` 读取 `key.properties` 建立 release `signingConfig`，缺 keystore 直接失败禁止静默回退 debug；`build-apk.yml` release 构建前由 Secret 还原 `.jks`（`chmod 600`）与 `key.properties`，Test 步加 `--exclude-tags ui_golden`，`Assert APK artifacts` 增纯 Python 解析 APK Signing Block v2 证书 SHA-256 指纹断言与 merged manifest 包名/`versionName` 校验（不依赖 `apksigner` / `keytool`）；README/CHANGELOG 醒目提示换签需卸载重装并先导出设置备份。
6. **Golden UI 预览批、文档上迁与 lint 清零（批次 6）**：新增 `app/test/ui_golden_preview_test.dart` 出 10 张 390×844 浅/深预览图（设计示意稿，非真机截图）到 `docs/images/`（`home`/`space`/`entry`/`stats`/`profile` × `light`/`dark`，`--tags ui_golden` 与常规门禁隔离）；`app/docs/API说明/` 两份上迁 `docs/BARCODE_SOURCES.md` 与 `docs/AI_PROVIDERS.md`（按代码同步 9 家提供商 / 47 个模型，注明仓库不内置任何厂商 Key），根 README 补文档表两行与 UI 预览入口；清零 129 条零风险 lint info，`flutter analyze` 371 → 242（v1.14.1 进一步收敛至 243 info；0 error / 0 warning 不变）。


## v1.13.15

回归止血、假成功与假状态收口、服务端防御与 lint 基线下降：统计口径统一排除回收站/垃圾桶、新家庭一键建房、批量移动与家庭管理不再谎报成功、改每日汇总时刻必重排、盘点并发不丢结果、订单与 CSV 导入不丢行、备份脚本 KEEP 校验，`flutter analyze` 401 → 370：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启（`server/app/routers/loans.py`、`server/app/routers/images.py`、`scripts/backup.sh` 有改动）。

此版本更新内容包括：

1. **服务端防御与脚本止血（批次 1，G1 / G2 / M6）**：`extend_loan` 对 `due_date` 空值补 `400` 防御（HTTP 入口 `LoanExtendIn.due_date` 必填仍 422，仅作内部直调防线）；`scripts/backup.sh` 对 `KEEP` 做正整数前置校验且放在 `docker stop` 之前（`KEEP=0`/负数/非数字不再轮转掉全部历史备份）+ `umask 077` + 临时包原子 `mv` 落盘；删除 `images.py` 中重复遮蔽的第二份 `_load_image` 定义。
2. **客户端崩溃与数据丢失（批次 2，G3~G9 / G15 / M4 / M5 / M9~M12）**：`updateAttributeOptions` 未命中不再回退首项；删除当前房屋后清 `_currentHouse` 并触发切换回调；`_updateBreadcrumb` 断链/成环立即终止；XLSX 稀疏行列硬上限 + 解压字节实测上限；备份 `extras`/`shoppingList` 键双重白名单；远端图片守卫去尾点/拒 `userInfo`/逐跳重定向复验；邀请码输入 6 位对齐服务端（兼容存量 4 位）；订单缺 `line_no` 用稳定键不再静默丢同订单多商品；CSV 别名命中的主列排除出自定义属性列；打捞路径失败行号统一按原始下标；查重弹窗点遮罩/返回按取消处理；备份指南清单补 `documents/`；识图「识别」按钮改状态驱动、裁剪/旋转后可见；展示层 3 处未估价不再显示 `¥0.00`。
3. **假成功与状态一致性（批次 3，M1 / M2 / M8 / M14 / M15 / G10~G14 / G16 / G17）**：统计总数/总价/待估值/饼图/低库存/待购/断舍离/今日价格卡统一排除回收站与垃圾桶（`pending` 待整理仍计入，今日价格卡补 `houseId` 与空间过滤）；新家庭空态按「无普通空间」判断可见一键建房，建在当前层级并防连点；协作模块徽章改「仅本设备」；统计页低库存去掉假 0 初值改占位；保修/维护开关真正门控逐件排程与当天提醒；盘点首屏说明不再被固定高度裁切；空间页批量移动/恢复读返回值区分成功与失败；添加二级分类回车走同一提交分支；家庭管理更名/删除补 `await` 与失败提示、弹窗改用 `dialogContext`；属性管理页改生命周期一次性加载 + 防重入；盘点 `loadSessions`/`loadMyAssignments` 各自独立代次、并发不再丢结果；改每日汇总时刻（hour/minute）触发重排。
4. **lint 基线下降（批次 4）**：清零 30 条零风险 info（`await_only_futures` / `unnecessary_import` / `prefer_contains` / `sized_box_for_whitespace` / `dangling_library_doc_comments` / `use_super_parameters` / `curly_braces_in_flow_control_structures` / `prefer_is_empty` / `prefer_null_aware_operators` / `use_null_aware_elements`），`flutter analyze` 401 → 370，0 error / 0 warning。

## v1.13.14

统计全量物品、四处旅程摩擦、选择器路径与环路守卫、写后增量与大文件超时、默认分类 seed、长列表懒加载与资源回收、CSV 编码嗅探与往返保真、订单 AI JSON 容错、保修/维护新提醒类型与排程可靠性、回收站与图片管线残留、SharedPreferences 三作用域命名空间、工程合规快赢：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时 `warranty_due` / `maintenance_due` 新通知类型、EXIF/透明通道如实降级、头像归属闸等新口径不生效，请同批升级。

此版本更新内容包括：

1. **统计与低库存改用全量物品（第 1 项，P1）**：统计/低库存/待购/断舍离/今日价格卡改读 `ItemProvider.allItemsSnapshot` 全量集合，不再被当前分页视图裁剪。
2. **首启 / 建家庭 / 录入 / 备份四处旅程摩擦（第 2 项，P1）**：首启引导、建家庭、录入与备份流转的文案与入口收敛（按 D3 / 主理人裁决，配对二维码服务器地址补全留 v1.14.0）。
3. **选择器搜索、层级路径与环路守卫（第 3 项，P1）**：空间选择器补搜索与路径副标题、visited 自环守卫；盘点分派选择器按 D2 过滤特殊空间。
4. **写后增量替代全量重载与大文件超时（第 4 项，P1）**：写后增量拉取 + 删除墓碑 + 大文件超时放宽。
5. **默认分类一次性 seed（第 5 项，P1）**：分类字典为空才补默认分类，另补手动恢复入口。
6. **列表长尾与资源回收（第 6 项，P2）**：长列表懒加载 + controller 释放 + Tab 按需构建 + 根页返回拦截。
7. **CSV 编码嗅探与往返保真（第 7 项，P2，F5）**：新增 `utils/csv_codec.dart` + 内置压缩 GBK 映射表（不引新依赖），嗅探 UTF-8 BOM / 严格 UTF-8 / UTF-16LE/BE / GBK；表头中英别名 + `shouldParseNumbers: false` + 按目标家庭已有 ID / 短码复用（别家 ID 新建）+ 带行号错误清单；导出补 ID / 短码 / 条码 / 品牌 / 颜色 / 计数方式列；`csv_roundtrip_test.dart`。
8. **订单 AI JSON 容错解析（第 8 项，P2，F5）**：`parseDraftItemsDetailed` 报出 `droppedRows`，导入页汇总提示「第 X 张第 Y 行」不再静默丢行；`order_extract_json_recovery_test.dart`。
9. **保修 / 维护新提醒类型与排程补齐（第 9 项，P2，F3 / E-9 最小切片）**：`NotificationType` 扩 `warranty_due` / `maintenance_due`，客户端按 `warranty:<id>` / `maintenance:<id>` 命名空间排程（复用 `expireWarningOffsets` 与稳定 ID）；整屋属性一次拉取避免 N+1；排程 / 即时提醒 / 每日汇总三处过滤 `trash`/`recycle` 空间；未授通知权限时不写「今天发过了」标记；`test_z83_reminder_types.py` + `reminder_types_test.dart`。
10. **回收站与图片管线残留（第 10 项，P2，F6）**：带 alpha 的 PNG/WebP 统一白底合成（不再出「幽灵色」），动图仅首帧、WebP 源 `preserve_exif=true` 仍重编，上传响应以 `exif_preserved` / `alpha_flattened` / `animated_dropped` 如实回报；设置页明确「WebP / 动图不支持」；`PUT /api/auth/me/avatar` 拒绝已被他人认领的 stem；GC 清 `images/tidy-img-*` 过期临时目录并避让 24h 上传→绑定窗口；`test_z84_image_pipeline_residual.py` + `image_gc_test.dart`。
11. **SharedPreferences 三作用域命名空间（第 11 项，P2，F7，独立批次）**：新增 `utils/prefs_namespace.dart`（`dev:` / `acc:<serverHash>|<userHash>:` / `house:`），`app/lib` 全部入口改走 `NamespacedPrefs`，启动一次性旧键迁移（读旧键→写新键→清旧键）；登出只清账号级 / 家庭级、设备级不动；设置页补「仅本设备」与「仅隐藏入口」标注（按 D5，服务端模块开关 403 闸留 v1.14.0）；`prefs_namespace_test.dart`。
12. **工程合规快赢（第 12 项，P2，4-B 零迁移切片）**：补 SIL OFL-1.1 许可证全文与 8 个清单缺失依赖、Gradle distribution SHA256、pubspec Dart SDK 约束对齐 lock、App 内许可证入口；`license_notice_test.dart` + `flutter pub get --enforce-lockfile`。

## v1.13.13

CAS 写端点补全、动态审计缺口收口、条码与图书上游信任闸、账号与家庭生命周期收口、Android 平台面与邀请码剪贴板、20 并行写竞争 503 映射、统计口径与崩溃修复、盘点快照与分派口径、回收站只读与悬空原位置、GC 四目录 `.tmp` 与引用串扰、并发重名/重复 id 409、导入异常日志脱敏与契约残留、通知 ID 唯一性与锁屏隐私：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时 409 冲突口径、回收站只读闸、通知锁屏隐私等新口径不生效，请同批升级。

此版本更新内容包括：

1. **CAS 写端点补全 + 409 草稿保留（第 1 项，F1）**：`change_quantity` / `replace_attributes` / `delete_item` 补可选 `expected_updated_at`（复用 `_parse_cas`：格式非法 `400`、基准过期 `409 已被他人修改`）；客户端 `items_api.dart` 三个 pass-through + providers 统一 `ItemConflictException` 保留草稿；`test_z69_cas_write_endpoints.py` + `item_cas_conflict_test.dart`。
2. **动态日志审计缺口收口（第 2 项，F1）**：`_KEY_FIELDS` 扩 `category/brand/tracking_mode/space_id/category_id`；PUT 改位置记 `from_space_id/to_space_id`；跨家庭 `move_item` 在源家庭补 `item_move_out` 动态；写端点统一记 `modifier_id` 与动态 `meta.actor_id`；viewer 价格脱敏对新增字段仍生效；`test_z70_activity_audit.py`。
3. **条码与图书上游信任闸（第 3 项，F2）**：8/12/13 位纯数字条码先校验 EAN-8/UPC-A/EAN-13 校验位（非法 `400`，含字母/连字符旧格式兼容）；`apibyte`/`rollapi` 的 Key 改走请求头；`_run_chain` 总 deadline ≤10s；`booksvc/schemas.py` 字段长度闸 + `routers/books.py` 输出 HTML 转义；`test_z71_barcode_book_upstream.py`。
4. **账号与家庭生命周期最小收口（第 4 项，F1）**：新增 `PUT /api/auth/me`（改昵称 1~40 字）与 `DELETE /api/auth/me`（密码二次确认；名下有 owner 家庭 / 活跃借单 / 未结盘点分派 → `409`）；`transfer_owner` 快照双方原角色、回任时还原；无主家庭由最早加入的 editor 自动认领并留动态；客户端 401 文案「登录已失效，请重新登录」；`test_z72_account_lifecycle.py` + `friendly_error_test.dart`。
5. **Android 平台面与邀请码剪贴板（第 5 项，A1 定稿）**：`ApiClient` 统一请求入口明文闸（`http` 且非私网/本地主机拒绝并提示「请使用 HTTPS」）；`_launchUrl` 改 scheme 白名单（http/https/mailto）并复用明文闸；删掉 `FOREGROUND_SERVICE`、`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 两条未用权限；邀请码复制后 60 秒自动清剪贴板（仅前台，只清仍是本次复制的码）；`android_platform_guard_test.dart`。
6. **20 并行写竞争压测与 503 映射（第 6 项，F1/A3）**：`deps.py` 捕获 `OperationalError: database is locked` → `503 服务繁忙，请稍后重试` + `Retry-After: 2`；20 线程并发借出 / 改量 / 移动压测零 500、失败请求重试收敛；`test_z74_write_contention.py`。
7. **统计口径与崩溃修复（第 7 项，F3）**：金额千分位 + 两位小数不截断；饼图按 `quantity` 合计、保留未分类/无标签图例、多标签每标签各计一次；空间缺失归「未知位置」不再抛异常；二级图含全部子空间；`stats.py` 消耗口径计入全源负流水；`test_z75_stats_contract.py` + `stats_tab_regression_test.dart`。
8. **盘点快照与分派口径（第 8 项，F3 / 3-D.5）**：快照按空间子树收集（抽出 `services/space_tree.py`）；`completed_at` 仅在首次转 done 时写一次；`close_session` 有未完成分派 → `409`（`?force=true` 可强关并记 `meta.force/pending_assignments`）；viewer 不可承接分派（`400`）；详情与差异行补 `checked_by/checked_by_name`；`test_z76_inventory_semantics.py` + `inventory_detail_actor_test.dart`。
9. **回收站物品只读与悬空原位置（第 9 项，F6）**：新增 `services/archive_guard.py`——垃圾桶/回收站内物品绑定短码与上传附件 → `409`（待整理放行）；`delete_space` 移入回收站时 `original_space_id` 置 NULL；`docs/USER_GUIDE.md` 新增「待整理 / 垃圾桶 / 回收站的区别」；`test_z77_recycle_guards.py`。
10. **GC 四目录 `.tmp` 与引用串扰（第 10 项，F6）**：`.tmp` 按真实目录标 `kind=f"{kind}_tmp"` 并删真实路径；引用判定按目录类别分桶（同 stem 的孤儿 PDF 不再被图片引用挡住）；手动 GC 成功且 `deleted_count>0` 写 `maintenance_gc` 动态；图片 `Cache-Control` 收紧为 `private, max-age=60`（文档仍 `86400, immutable`）；`test_z78_image_gc_dirs.py`。
11. **并发重名与重复 id 冲突 409 + booksvc 初始化（第 11 项，3-D.5）**：`items/spaces/categories/subcategories/tags/attributes` 创建端点捕获 `IntegrityError` → `409 资源已存在或名称冲突`（`deps.conflict_http_error`）；`booksvc/store.py` 的 `mkdir` 移入 `asyncio.to_thread`、`journal_mode=WAL` 仅首次初始化设一次；`test_z79_conflict_409.py`。
12. **导入异常日志脱敏与契约残留（第 12 项，3-C.7 / 3-D.2）**：导入失败只记异常类型链 + SQL 关键字（`_safe_import_error_summary`），不再 `logging.exception` 输出带绑定参数的堆栈，客户端 `400` 文案不变；`models.py` 三处 `house_id` 注释与 `docs/DATABASE.md` / `docs/API.md` 同步「仅记录不隔离」幻影字段口径、列清 6 个请求侧死字段与枚举白名单；成员页邀请弹窗与邀请列表展示「已用 x/y 次」（旧码「不限次数」）；`test_z80_import_log_redaction.py` + `contract_regression_test.dart`。
13. **通知 ID 唯一性与锁屏隐私（第 13 项，F3 / A3）**：内置纯 Dart SHA-256（`utils/stable_hash.dart`），通知 ID 改「稳定键 32 位截断 + offset」并与已占用 id 查重（冲突递增盐），`item:`/`loan:` 键空间隔离；四处 `AndroidNotificationDetails.visibility` 改 `NotificationVisibility.private`（锁屏仅应用名与通用提示）；`notification_privacy_test.dart`。

## v1.13.12

邀请码加长与存在性预言机收口、AI 配额预占与只读角色闸、图书封面下载守卫、通知限流与动态价格脱敏、404 文案统一、只读角色使用+1 门控、购物清单按家庭隔离、设置备份补全与导入原子性、深链监听上提与防连点、图片解码内存约束、改量来源传参、订单提取数值修整、契约清理与文档口径：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11；`house_invites.code` 列由 `String(4)` 放宽到 `String(8)` 仅改模型声明，SQLite 不强制长度，旧库零迁移）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时 6 位邀请码、viewer AI 闸、通知限流、动态价格脱敏等新口径不生效，请同批升级。

此版本更新内容包括：

1. **邀请码加长至 6 位 + 消除存在性预言机（第 1 项，M-6）**：`services/invites.py` 新增独立 `INVITE_CODE_LEN = 6`（与 4 位物品/空间短码及打印标签协议解耦，存量 4 位码有效期内照常校验）；四种失败（不存在 / 已撤销 / 已过期 / 已用完）统一 `400 邀请码无效或已失效，请核对后重试`；限速改 IP + 账号双维、锁定期内命中正确码仍放行；撤销/过期码 24h 冷却；客户端 `parseInviteCode` 放宽为 4~8 位；`test_z62_invite_code_hardening.py`。
2. **AI 配额预占顺序前移 + 只读角色闸（第 2 项）**：`_upstream_base_problem` 前移到 `_reserve_quota` 之前，配置类 400 不再白耗家庭日配额；viewer 调 `/api/ai/proxy` → `403 只读成员不可使用家庭 AI`，不烧家庭 Key；客户端 `viewerBlockedByFamilyRoute` 对家庭公用线路隐藏输入栏（本机自填 Key 直连不受影响）；`test_z63_ai_quota_role_guard.py` + `ai_viewer_family_route_test.dart`。
3. **图书封面下载守卫（第 3 项）**：单次上限 5MB（Content-Length 预检 + 流式累计，超限中止不落盘）、仅放行 https 公网地址（域名解析到内网即拒）、重定向手动逐跳最多 3 跳并逐跳校验主机、魔数识别 JPEG/PNG/WebP（仅 `RIFF....WEBP` 才认 WebP）、按真实格式落盘并按后缀返回 Content-Type；`test_z64_book_cover_guard.py`。
4. **通知创建限流与动态价格脱敏（第 4 项）**：`NotificationIn` 加长度与枚举闸（title 1~120、body ≤500、type 白名单 `expire/low_stock/update/loan_due`）；`POST /api/notifications` 按用户 UTC 日限 50 次 + 未读上限 200；`GET /api/houses/{id}/activity` 对 viewer 剔除 `meta.price` 并把摘要里的价格变更改写为「价格已隐藏」（写入侧不动，owner/editor 审计完整）；`test_z65_notification_activity_guard.py`。
5. **物品/空间/家庭级 404 文案收口（第 5 项）**：`RESOURCE_NOT_FOUND_DETAIL = 资源不存在或无权访问`，统一「不存在」与「跨家庭/无权访问」；`get_membership`（38 处调用共享）与各路由直写文案一并收口；`test_z66_404_oracle_unify.py`。
6. **只读角色「使用 +1」门控（第 6 项）**：新增 `UsageIncrementButton`，`canEdit=false` 时入口不渲染（fail-closed，无家庭/无角色同样隐藏）；服务端 viewer 改量/写属性 403 补断言；`usage_increment_role_test.dart` + `test_z67_quantity_source.py`。
7. **购物清单按家庭分 key + 全量集合 + 排除特殊空间（第 7 项）**：三个本机键改为 `shopping:<username>:<houseId>:<name>`，切家庭整套重载并一次性迁移旧键；低库存来源改走 `ItemProvider.getLowStockItems` 全量集合并排除待整理/垃圾桶/回收站；勾选后条目保留（显示勾选时间、可原地取消）不再永久过滤；登出清理新增 `shopping:` 前缀；`shopping_list_scope_test.dart`。
8. **设置备份补全 + 导入原子性（第 8 项）**：导出补 `extras`（提醒/显示/模块/热敏/图片五段）与整组购物清单，备份格式版本升到 2；高于当前版本整包拒绝、缺 version / version=1 旧版照常兼容；导入先整包预校验 + 失败整体回滚到快照，全部成功后才落导入时间戳，并重载设置与服务器档案内存态；`settings_backup_atomic_test.dart`。
9. **深链监听上提 + 防连点（第 9 项）**：深链监听从 `_AuthGate`（仅登录后挂载）上提到 `_BootFlowState`，未登录先暂存邀请码、登录后自动压入加入页；重复投递不叠页、退出加入页后复位；补 `onUnknownRoute` 兜底页与无效链接提示（启动阶段暂存、落到页面后 SnackBar）；500ms 防连点覆盖配置页/空态引导/成员页邀请码操作；`deep_link_auth_gate_test.dart`。
10. **图片解码内存约束（第 10 项）**：新增 `ImageDecodeBudget`（展示尺寸 × devicePixelRatio，上限 1600px）与 `BudgetedFileImage`，5 处裸 `Image.file`（AI 对话/AI 识图/表单封面/详情封面/空间头像）全部替换；`RemoteImage` 透传 `memCacheWidth/memCacheHeight`；`image_decode_budget_test.dart`（含全库禁止裸 `Image.file` 守卫）。
11. **改量流水 source 传参（第 11 项）**：服务端 `source` 白名单（`manual/scan/barcode/ai/import/loan`，`barcode` 保留兼容旧客户端），非法值由「静默落回 manual」改为 `422`；客户端 `ItemsApi.quantityBody` 用 null-aware 元素透传，`incrementQuantity`/`decrementQuantity` 默认 `manual`、`restockItem` 默认 `import`、购物清单勾买显式 `import`；`test_z67_quantity_source.py` + `quantity_source_test.dart`。
12. **订单提取数值解析修整（第 12 项）**：`parseInt`/`parseDouble` 改严格数字 token 提取（前导负号/小数点/科学计数法），日期串不再被当成数量、`1.5` 不再变 `15`，NaN/Infinity 一律 null；退款/退货行直接过滤；按「订单号 + 行号」去重；price 只认单价字段；prompt 补规则 7/8；确认入库页单价改走 `parseDouble`；`order_extract_numbers_test.dart`。
13. **契约清理 + 文档口径（第 13 项）**：space.type / attribute.type / notification.type 三类白名单（非法 `422`，特殊空间仍 `400`）；全量端点对账无删除型死端点，`docs/API.md` 新增「兼容与弃用标注」并按实现订正 `POST /api/houses/join`、`POST /api/houses/{id}/leave`、`DELETE /api/houses/{id}/activity`、物品属性 merge-upsert 与 404 文案；`docs/DEPLOY.md` 防爆破与 CORS 两段按现行实现重写；`docs/DATABASE.md` 补「SQLite 层外键 + 应用层级联」边界；`app/README.md` 补家庭协作功能清单；客户端家庭动态未知动作兜底「发生了动态变更」；`test_z68_contract_cleanup.py` + `contract_regression_test.dart`。

## v1.13.11

借出/数量语义与幂等收口、删除与转移残留清零、导入语义、用户名归一化、成员生命周期与审计、AI 配额时区钳制、客户端登出隔离与提醒对账、无障碍补全、扫码与图书资损收口：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11；新增 `idempotency_keys` 表由 `create_all` 首启自动补建）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时幂等键、成员生命周期闸、登出隔离等新口径不生效，请同批升级。

此版本更新内容包括：

1. **PUT 改数量补借出下限闸（第 1 项，M-1）**：`PUT /api/items/{id}` 改走写事务；`quantity` 与库内值不同且低于未归还借出量 → `409`；PUT 允许落 0（纯编辑语义，不移垃圾桶）、仍不写 `quantity_logs`；存在未归还借单时禁止 `tracking_mode` 互切（`409`）；`test_z52_put_quantity_guard.py`。
2. **数量增减幂等键（第 2 项，M-2 剩余）**：新增 `idempotency_keys` 表与 `app/idempotency.py`（`normalize_key` / `replay` / `save` / `purge_expired`，TTL 7 天）；`POST /api/items/{id}/quantity` 接可选 `Idempotency-Key`，同 `(用户, 端点, key)` 重放首次响应，幂等域含物品 id（同 key 换物品不串响应）；不传 header 行为不变；`test_z53_quantity_idempotency.py`。
3. **借还幂等键（第 3 项，T303）**：`create_loan` / `return_loan_line` / `extend_loan` 统一接可选 `Idempotency-Key`，重放回首次响应快照（建单不重复、归还含 `lost` 不二次扣库存、延期不改到期日且不追加事件）；`test_z54_loan_idempotency.py`。
4. **删除级联收口（第 4 项，M-3）**：`spaces._descendant_ids` 加 `house_id` 过滤（脏数据下删空间不再连带删他家空间）；`delete_house` 先按物品物理删除同口径取消活跃借单（写事件 + 通知借用人），再同事务清 `loan_events` / `loan_lines` / `item_loans`；永久删除的引用计数补 `users.avatar_file`（仍在用的头像不再被误删）；`test_z55_delete_cascade.py`。
5. **空间跨家庭转移残留（第 5 项，M-4）**：`spaces._do_transfer` 根空间换家庭后清掉指向源家庭的 `parent_id`（子树内部层级随 id 保留）；历史流水与借单事件按定稿不迁移；`test_z56_space_transfer_residual.py`。
6. **导入语义收口（第 6 项，M-11）**：备份包 `schema_version` 高于服务端备份格式版本（5）→ `400` 拒绝（缺字段/非数字放行兼容旧包）；同名字典（分类 / 二级分类 / 标签 / 属性）按自然键复用库里现存行（换机恢复不再撞 name 唯一约束整包 500），复用行不覆盖现值；导入主循环前先建好 id 重映射，物品 / 属性引用列改写为复用后的真实 id；`test_z57_import_semantics.py`。
7. **用户名归一化（第 7 项，M-7）**：注册与邀请码注册先 strip 再判长度与唯一性（落库存归一化后的原大小写）；唯一性与登录查找统一 `_find_user_by_username`（精确匹配优先兼容存量 `alice`/`ALICE` 并存，未命中按 casefold 兜底）；新注册撞归一化重名 → `400 用户名已被使用`；`test_z58_username_normalize.py`。
8. **成员生命周期与审计（第 8 项，G3）**：`remove_member` / `leave_house` 前置校验名下活跃借单 → `409`（外部借用人不阻塞）；`remove_member` 落 `member_remove` 动态、`patch_member` 角色变更落 `member_role_change` 动态（含角色前后快照），只改显示名不写；客户端借单详情事件流水补操作者署名（查不到显示「已离组成员」）；`test_z59_member_lifecycle.py` + `loan_detail_timeline_test.dart`。
9. **AI 配额时区钳制与借出提醒时机（第 9 项，M-12 切片）**：家庭未配可信时区时客户端偏移仅在 `|offset| ≤ 14h` 且与服务端本地时区相差 ≤ 60 分钟才采信，否则钳到服务端本地偏移并 WARNING（容差取 1 小时而非 1 天）；借出到期提醒仅在「到期日 − 3 天 ≤ 今天」写入 `loan_due`，延期复用同一窗口（延期后不再立刻弹「已到期」）；`test_z60_quota_tz_loan_due.py`。
10. **登出 / 换账号本地数据隔离（第 10 项，F7）**：新增 `LogoutCleanup`（个人态键 + 前缀键 `activity_last_seen_` / `category_fix_done_` + 通知全部取消），设备级偏好（显示模式、模板、热敏配对、提醒开关）保留；`ServerProfile.key` 改为「地址|账号」支持同服务器双账号；登出经 `_AuthGate` 复用 401 根回退路径；`logout_isolation_test.dart`。
11. **提醒自愈与全量对账（第 11 项，F3）**：`expire_scheduled_ids` 记录上次排程 id，`expireIdsToCancel` 差分取消过期提醒；逾期补发仅 30 天内；借出重排抽纯数据 `loanReminderPlan`，启动时 `refreshLoanReminders` 真正被调用（此前仅定义无调用方）；`reminder_reconcile_test.dart`。
12. **无障碍补全（第 12 项，a11y）**：全库 93 处 `IconButton` 补齐 tooltip、4 处 FAB 补 tooltip；5 处小触达目标扩到 48×48（OverflowBox / Align 外扩）；分类色板 11 色 + 兜底色调整到浅页底 ≥3.4:1、纯白 ≥3.8:1、深底 ≥3.0:1；新增 `utils/a11y.dart` 把 textScaler 钳到 1.3 倍并透传 `boldText` / `highContrast`；`a11y_tooltip_test.dart`。
13. **扫码 / 图书资损收口（第 13 项，F2 切片）**：客户端 `image_url` 仅接受 https 公网地址 + 5MB 上限 + JPEG/PNG/WebP 魔数，命中后先落本地、保存时才上传（`utils/remote_image_guard.dart`）；`isbn.py` 清洗收紧为只去空白与连字符并补 ISBN-10 mod-11 校验位；图书 search / subject 计入服务端日配额（超限 `429`），lookup 配额改为 `min(客户端值, 服务端 env)`；扫码 proxy 增加 `TIDY_BARCODE_DAILY_LIMIT` 日配额（默认 200，超限 `429`）；`test_z61_scan_book_quota.py` + `remote_image_guard_test.dart`。

## v1.13.10

图片三档归属闸、AI 上游内网闸、借还与数量语义收口、写事务入口统一、改密限速与登录时延对齐、分类历史数据批量修复：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时图片归属闸、AI 内网闸、借出/移动/数量新口径与分类批量修复端点均不生效，请同批升级。

此版本更新内容包括：

1. **图片三档归属闸（第 1 项，M-8）**：`/api/images/{original,medium,thumb}/{filename}` 由「登录即可读」改为按 stem 反查引用——命中 `items.image_file` / 空间图 / 头像（本人或同家庭）要求调用者属于对应家庭，本次进程内的上传者保留一段预览窗口（先传图后绑定的既有流程）；无权与不存在统一 `404 图片不存在`（不区分，防枚举）；`maintenance` 改调内部 `_serve_medium/_serve_thumb` 复用同一闸；`test_z44_image_acl.py`。
2. **AI 上游 SSRF 闸（第 2 项，E-5）**：`ai-config` 与 `ai/proxy` 的上游 `base_url` 先做主机校验（字面 IP 直接判、域名解析后逐地址判），命中私网 / 回环 / 链路本地 / 保留地址一律 `400 接口地址不允许指向内网`；单机自托管本地 Ollama 等确需内网地址时显式设 `TIDY_AI_ALLOW_PRIVATE_NETWORK=1` 放行（默认关闭，`docs/DEPLOY.md` 有安全提示）；自定义请求头禁止覆盖 `authorization`/`host`/`content-length`/`transfer-encoding`；DNS 解析失败不按 SSRF 拦截（交由上游报错）；`test_z45_ai_ssrf.py`。
3. **物品 id 格式闸（第 3 项，F1）**：`POST /api/items` 显式传 `id` 时必须是合法 UUID，否则 `400 物品 id 非法`（此前任意字符串可自选主键）；客户端恒发 `Uuid().v4()`，无兼容影响；`test_z46_item_id_format.py`。
4. **属性缓存写入守卫（第 4 项，H-8 残留）**：`ItemProvider` 增加代次校验 `_stale(gen, houseId)`，`_fixMissingCategoryIds` 与 `_loadItemAttributes` 在每段 `await` 之后与 `catch` 分支都先判代次，家庭已切换则直接返回，旧家庭请求不再把属性/修复标记写回新家庭缓存；`item_attribute_generation_test.dart`。
5. **特殊空间借出闸（第 5 项，T422）**：物品所在空间为特殊空间（`pending`/`trash`/`recycle`）时创建借出 `409 该物品已在特殊空间，无法借出`；`test_z47_loan_special_space.py`。
6. **减库存借出下限（第 6 项，T417）**：`POST /api/items/{id}/quantity` 的 `delta<0` 分支先算未归还借出量 `used`，`0 < 现存量+delta < used` → `409 库存低于未归还借出数量（在库 X，借出中 Y）`；显式清零（结果 = 0）豁免，清零后由第 5 项借出闸兜住；`test_z48_quantity_loan_floor.py`。
7. **单件跨家庭移动闸（第 7 项，T418）**：`move_item` 目标家庭不同时先查该物品的活跃借单（`409 物品存在未归还借单…`）与源家庭同空间未结束的盘点（`409 源家庭存在未完成的盘点任务…`）；`check_item` 补物品归属复核（物品已不存在时仍允许勾 `missing`，保留快照语义）；`test_z49_cross_house_move.py`。
8. **写事务入口统一（第 8 项，T419）**：`change_quantity` / `move_item` / `move_space_house` 改 `Depends(get_db_write)`（`BEGIN IMMEDIATE` 读前取写锁），并发读-判-写不再双双成功，口径为「最终一致**或**一方 409」；`test_z50_write_txn.py`（双线程直连 session 真并发）。
9. **附件落盘失败补偿（第 9 项，T451）**：`documents` 上传两阶段（写 `.tmp` → commit → `os.replace`），`os.replace` 失败时清理 tmp、用独立会话删除已提交行（commit 已成功，rollback 撤不掉），并释放名额；失败仅 `log.warning` 不掩盖 500；`test_z27::test_08`。
10. **改密限速与登录时延对齐（第 10 项，M-7）**：新增 `password_limiter`（5 次 / 锁 5 分钟，按 `pwd:{user_id}` 维度），`change_password` 旧密码连错 5 次后 `429 原密码错误次数过多，请 5 分钟后再试`（校验通过即清零）；`login` 用户不存在时也跑一次 bcrypt 占位哈希，两分支同文案 401，抹平「账号是否存在」的时延侧信道；`test_z51_password_guard.py`。
11. **`due_date` 真实日历日期校验（第 11 项，M-12）**：`LoanCreateIn` / `LoanExtendIn` 的 `due_date` 用 `date.fromisoformat` 校验，`2026-02-31` 等不存在的日期 `422 到期日不存在`（此前只校验格式）；`test_z47::test_03`。
12. **分类历史数据批量修复（第 12 项）**：新增 `POST /api/items/fix-missing-categories`（editor+，`get_db_write`），body 为 `[{"item_id","category_id"}]` 数组，单事务校验+写入返回 `{"fixed": N}`（跨家庭/无权 403、分类不存在 400）；客户端 `_fixMissingCategoryIds` 由「逐件 PUT」改为一次提交，失败不落标记、成功本地回写并落标记；`test_z32_fix_missing_categories.py`。
13. **文档四处口径订正（第 13 项，M-23）**：`scripts/backup.sh` WAL 注释改为与实现一致（停机打包已覆盖 `-wal/-shm`，无需额外 checkpoint）；`docs/USER_GUIDE.md` 附件章节「不剥离 EXIF」改为 v1.13.8 实际口径（含 GPS 定位信息的图片附件被拒）、备份表述 v4/17 表 → v5/18 表；`docs/API.md` 导出包 v4/v5 说明拆分；`THIRD_PARTY_NOTICES.md` 补 `httpx` 条目。

## v1.13.9

越权链跨引用闸与实例管理员收口、damaged 核销、三处 P1 回归（vision 类型丢失 / 备份页零家庭入口 / 每日汇总不重排）与客户端加固：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时导入跨引用闸、实例管理员闸、bind 空列表、配额 Retry-After 分型等新口径不生效，请同批升级。

此版本更新内容包括：

1. **导入跨引用归属闸与导出通知收窄（第 1/11 项）**：子表（`loan_lines`/`loan_events`/`inventory_checks`）改按父行归属校验，引用列（`space_id`/`item_id`/`loan_id`/`assignment_id`/`line_id`/`session_id`）逐列验父行归属，父行存在但跨家庭一律 403/400；`owned_item_ids` 改为只认 DB 真实归属（`trusted_item_ids`），reuse 前比对现存行 `house_id`，新建 Item 动态入集合（堵 T450 伪造 manifest 注入他人物品 id 链）；通知创建与导入校验 `item_id` 归属（T438）；导出通知收窄为 `owner_id == user.id`，不再导出同家庭成员私有通知（T439）；`test_z41_import_crossref_guard.py`。
2. **GC 与全局字典写闸改实例管理员（第 2 项）**：`TIDY_ADMIN_USERNAMES`（env，逗号分隔）优先，未配置回退「注册时间最早且当前仍是任一家庭屋主」，且须至少一个家庭 editor+（防 viewer 借通配越权）；启动打 `log.info` 认定日志；`docs/DEPLOY.md` 补说明；`test_z42_instance_admin.py`。
3. **damaged 归还同事务核销（第 3 项）**：与 `lost` 同口径扣减 `items.quantity` 并写 `quantity_logs(source='damaged_writeoff')`，损坏件不再可全量再借；`test_z37` 补断言。
4. **异常映射细分与日志（第 4 项）**：只读/权限类先判 `503`（SQLite 只读库同属 `OperationalError`，此前被 409 先截获），锁库 `409`，两分支补 `log.warning` 带请求路径；配额类 `429` 的 `Retry-After` 改为指向家庭本地次日 0 点；`test_z34` / `test_z40`。
5. **AI models 白名单补 `type`（第 5 项）**：修 v1.13.8 引入的数据损坏回归（客户端 `type ?? 'chat'` 把 vision 模型静默降级为 chat）；`test_z40`。
6. **bind 允许空列表（第 6 项）**：空 `attribute_ids` 语义 = 清空该分类全部属性绑定；客户端分类保存与默认属性播种补 `ApiException` 容错；`test_z33`。
7. **备份页零家庭恢复入口（第 7 项）**：备份/恢复区块门控由 `isOwner` 改为 `canRestoreEntry`（屋主或当前没有任何家庭），零家庭用户可见导入 JSON/CSV 入口，导出等写侧仍仅屋主可见。
8. **每日汇总按时区版本号强制重排（第 8 项）**：prefs 存 `daily_summary_tz_version=Asia/Shanghai`，版本号不一致时无视 `unchanged` 短路强制重排（存量用户一次性迁移）。
9. **CSV 公式注入转义（第 9 项）**：导出前对以 `=` `+` `-` `@` 或制表符/回车开头的字符串单元格前置单引号，导入时按前缀精确剥离还原原文，预览提示带转义前缀的单元格数。
10. **安全头 `no-store` 收窄（第 10 项）**：图片三档与文档下载（GET + 200）改 `private, max-age=86400, immutable`，恢复客户端/反代图片缓存；其余 API 与 HTML 动态响应维持 `no-store`。
11. **台账与 CHANGELOG 双平台口径（第 12 项）**：`docs/RELEASE_STATE.md` v1.13.8 行补 Linux CI 与 Windows 本地两套 pytest 数字（4 skip 为平台差异用例）。
12. **booksvc 24h 负缓存永不写入修复（第 13 项）**：`all_definite` 初始值写反导致 `TTL_MISS` 负缓存恒不写入、未收录图书每次全链打上游；改为初始 True、仅源超时或 `definite=False` 时置 False；`test_z43_booksvc_negative_cache.py`。
13. **api_client 401 闩锁补全（第 14 项）**：`getBytes` 401 走同一把闩锁，`clearToken` / `switchServer` 复位闩锁（登出重登、切换服务器后的首个 401 能重新通知）。

## v1.13.8

v1.13.7 回归止血、越权与提权链收口、备份恢复链与错误/迁移契约加固、第七/八轮实证高危与性能一致性修复：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时 CAS 基准、二级分类 PUT、提权链/字段闸、备份 v5、GZip 与 health 版本契约等新口径不生效，请同批升级。

此版本更新内容包括：

1. **普通编辑 CAS 回归止血与真实路径回归测试**：`save_flow.dart` 两处构造 `updatedAt` 改为沿用原记录值，`ItemProvider.updateItem` 的 CAS 基准改从 provider 缓存按 id 取原 `updatedAt`（与请求体解耦，调用方误传 `DateTime.now()` 也不会必 409）；补真实构造路径测试。
2. **二级分类改名改走 PUT**：客户端由「删除+重建」改为 `PUT /api/subcategories/{id}`，保持 id 与物品 `subcategory_id` 关联，不再静默清空该分类下所有物品关联；`docs/API.md` 补 PUT 契约。
3. **越权链与提权链收口（H-1/H-5 + H-2/H-3/H-4）**：`items.move_item` 补目标家庭 editor+ 与同家庭闸；`attributes.bind` 补 `_require_editor`；导出 `item_attributes` 按本人屋主家庭物品过滤、`app_notifications` 只导本人/owned 家庭；导入行级归属校验、zip 图片只写被引用且不存在/属本人 stem、覆写审计字段；新增 `.dockerignore` 与 `test_z33` / `test_z38_privilege_chain.py`。
4. **入库字段闸与超额消耗记账（9.2）**：`ItemIn` 对 `quantity`/`price` 数值域与有限性（拒 NaN/Inf）、`name` 长度、存在的 `category_id/subcategory_id` 做校验；字符串负价不再清洗成正数；`change_quantity` 清零流水记录实际变化量；`test_z39_item_schema_guard.py`。
5. **AI proxy 资损闸与 Key 暴露面收口（9.3 / 9.4 / 9.6）**：`AiProxyIn` 字段白名单、上限与拒 stream/tools/n>1、上游 200 即计数并后置 `limiter.clear`；`models` 数组白名单脱敏；设置备份导出明文 Key 警告、Manifest `allowBackup=false` 与 `dataExtractionRules`；分类/二级分类名 ≤20 字禁换行非空；附件上传拒绝 GPS EXIF、下载补 `nosniff` 与带扩展名文件名。
6. **错误契约与迁移安全**：422 剥 `input` 防回显密码/Key，429 补 `Retry-After: 300`，全局异常处理器将锁库映射 409、只读/权限类映射 503 并给中文文案（v1.13.8 时 SQLite 只读库仍会被 409 先截获，v1.13.9 第 4 项已改为只读优先判 503）；迁移改事务边界、高版本库拒绝启动、有数据先备份、备份清理按 mtime 排序；`/docs` 默认关闭（`TIDY_DOCS_ENABLED=1` 显式开启）、安全响应头；`booksvc` 加 `trust_env=False` 防 `NO_PROXY` 括号 IPv6 拖垮 lifespan；`test_z34_error_and_migration_guard.py`。
7. **备份恢复链 v5**：导出含 `quantity_logs` / `app_notifications` / 三档派生图与 `schema_version`，导入零家庭恢复支持 owner 重映射、覆写审计字段与归属闸前移，`scripts/backup.sh` 补 WAL 整目录备份警示；`test_z35_backup_restore_chain.py`。
8. **GZip 与 health 版本契约**：`GZipMiddleware(minimum_size=1024)`；`/api/health` 支持 GET/HEAD 并返回 `version`/`schema_version`/`min_client_version`；客户端带 `X-Tidy-Client-Version` 头、权限默认 fail-closed；`test_z36_health_gzip_contract.py`。
9. **性能与一致性**：价格卡 4 处 `FutureBuilder` 改同步读 `_itemAttributes` 缓存（build 阶段不再逐件发请求）、401 通知闩锁并发只触发一次、每日汇总时区启动设 `Asia/Shanghai`、AI 原始响应日志清理、头像对比阈值 0.5→0.18；`lost` 归还同事务核销 `items.quantity` 并写 `quantity_logs(source='lost_writeoff')` 防库存复活，新增 `test_z37_lost_return_no_revive.py`。

## v1.13.7

可信代理与限流加固及密码策略统一、删家庭附件生命周期、上传安全加固、跨家庭转移边界、盘点裁决统一、借还通知与延期提醒、普通编辑 CAS、家庭切换代次保护与版本一致性门禁：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时部分新口径（可信代理 IP、账号维度限流、CAS 冲突提示、盘点裁决）不生效，请同批升级。

此版本更新内容包括：

1. **可信代理 IP 识别与限流加固**：`client_ip()` 默认忽略 `X-Forwarded-For` 直连取对端地址；仅当 `TIDY_TRUST_PROXY` 开启且来源在 `TIDY_TRUSTED_PROXIES`（默认 `127.0.0.1,::1`）白名单内时，才解析 XFF 并从右往左取首个非可信地址（伪造头无法绕过限流）。`FailureLimiter` 增过期清理与容量上限；新增账号维度登录限流（同一账号跨 IP 连续失败 5 次锁 5 分钟，429 文案一致不泄露账号存在性）；`invites.py` 与 `auth.py` 占码失败统一复用 `client_ip`。
2. **三入口密码策略统一**：注册 / 邀请码注册 / 自助改密统一为「≥6 字符、≤72 UTF-8 字节（bcrypt 上限）」，超限 400 中文文案；`PasswordChangeIn` 与客户端改密弹窗同步长度校验。
3. **删家庭级联清理附件与默认家庭作用域收窄**：`DELETE /api/houses/{id}` 同事务删本户 `item_documents` 记录，commit 后清磁盘附件文件（此前永久孤儿）；`create_house` / `update_house` 的 `is_default` 重置收窄为「仅当前用户所属家庭」，默认家庭读取按成员过滤。
4. **图片与附件上传安全及原子发布**：上传分块读取、超 10MB 立即 413；解码设 `TIDY_MAX_IMAGE_PIXELS`（默认 40MP），解压炸弹 400；图片三档先写临时文件再整体发布，失败清理残留；附件改为「写 `.tmp` → commit 成功 → `os.replace`」，失败回滚并清临时文件；PDF 附件下载强制 `Content-Disposition: attachment`，图片附件保持 inline 预览。
5. **跨家庭空间转移业务边界**：子树内存在 active 借单、或源家庭存在 active 盘点任务时 409 拒绝转移（不批量改写借单/事件/通知归属）；短码冲突时先解绑源端再绑定目标端。
6. **盘点裁决统一与批量查询**：列表进度、差异报告统一取 `checked_at` 最新的一次确认（`_effective_checks`）；`list_sessions` / `session_diff` 批量预取分派、确认、物品与活跃借单，消除按件 N+1；`create_session` / `close_session` 走写事务，关闭为条件更新 `WHERE status='active'`（并发仅单次成功，其余 400 任务已关闭）。
7. **借还通知精确清理、延期提醒同步与借出列表预取**：`_clear_loan_notifications` 增加「同借用人与物品无其它 active 借单」守卫；`extend_loan` 同事务内先标旧通知已读、再按新到期日写新提醒；`list_loans` 批量预取物品名。
8. **普通编辑统一 CAS 与 409 草稿保留**：`ItemProvider.updateItem` 走 `updateCas`（带 `expected_updated_at`），服务端 409 抛 `ItemConflictException`，详情页提示「该物品已被其他成员修改，请刷新后重新编辑」并保留表单草稿，不再静默覆盖。
9. **家庭切换异步竞态防护**：6 个家庭作用域 Provider（物品 / 空间 / 借出 / 盘点 / 家庭 AI / 家庭扫码源）增 `_generation` 与 `_loadedHouseId`，`await` 后比对代次，旧家庭迟到的响应直接丢弃（A→B→C 乱序返回仅保留 C 数据）。
10. **版本一致性门禁与文档收口**：`scripts/release.py` 新增 `_check_version_consistency`（pubspec / FastAPI / README / CHANGELOG / docs 当前版本口径，不一致拒绝发版）；`build-apk.yml` 的 `backend-tests` 门禁增版本一致性步骤并补全 `paths`（`README.md` / `CHANGELOG.md` / `docs/**` / `scripts/release.py`）；README 版本双轨卡与当前 APK 行、API / DEPLOY / ARCHITECTURE / FAMILY_SHARING / USER_GUIDE 六份文档同步 v1.13.7（里程碑条目按口径不新增）。

> 兼容口径：服务端 + 客户端双端升级，无数据库迁移、schema 仍 v11；NAS 需 `docker pull ghcr.io/skandy03/tidy:1.13.7` 并重启（正式部署推荐固定版本 tag），服务端与 APK 版本号须一致。

## v1.13.6

安全入口治理、自助改密与会话撤销、家庭动态管理员删除、AI 429 结构化信号、借出逾期本地日界与全量文档债清理：**服务端与 APK 需同步升级，无数据库迁移（schema 仍 v11）**，NAS 需 pull 新镜像并重启；旧服务端配新 APK 时 v1.13.6 新接口返回 404，请同批升级。

此版本更新内容包括：

1. **登录失败限流 + CORS 白名单 + 公网 HTTP 风险提示**：`/api/auth/login` 按 IP（优先 `X-Forwarded-For` 首段）连续失败 5 次锁 5 分钟，401 文案不变、成功登录清零；服务端 CORS 改由 `TIDY_CORS_ORIGINS` 配置来源白名单，默认 `*` 不再与 `allow_credentials=True` 同开；客户端添加/编辑服务器地址对公网 `http://` 显示非阻断风险提示，局域网 / Tailscale / IPv6 ULA 与任何 `https://` 不提示。
2. **自助改密与撤销全部会话**：新增受保护 `PUT /api/auth/password` 与 `POST /api/auth/revoke-all`，复用既有 `token_version` 令旧 token 全端点即时 401；「系统设置」新增「账号安全」卡，改密或「退出所有设备」成功后清本地凭证并经根状态机回登录页（不走 `pushNamedAndRemoveUntil`）。
3. **家庭动态管理员删除多条 / 全部**：新增 owner-only `DELETE /api/houses/{id}/activity`（`ids` 或 `all=true`，强制 `house_id` 过滤，普通成员 403、非成员 404）；屋主动态页新增「选择多条 / 清空全部动态」入口，选择模式逐条原始日志勾选、二次确认后仅删动态记录，不影响物品数据、不产生新动态日志。
4. **家庭 AI 429 结构化信号**：配额 429 新增响应头 `X-Tidy-Rate-Reason: quota`，经 `ApiException.headers` → `AiGateway.postCompletion` 透传至 `isQuotaExceeded`，客户端优先认头、旧服务端无头时沿用中文文案兜底；失败熔断 429 不带头。
5. **借出逾期本地日界参数补齐**：`LoansApi.list()` 的 query 与 `LoansApi.extend()` 的 body 补传 `tz_offset_minutes = DateTime.now().timeZoneOffset.inMinutes`，东八区到期日次日 00:00 即判逾期，不再晚 8 小时；`due_date` 仍为墙上日期，服务端零改动。
6. **工程一致性与 README 安全文案**：`FastAPI.version` 同步为 `1.13.6`、路由 import 移回文件顶部；`ARCHITECTURE.md` 版本/schema/CORS 与 README 安全段同步。
7. **docs 全量文档债清理**：用户指南 / 家庭共享 / 部署 / API / 数据库 / 时区评估 / 视觉规范按 v1.13.6 实盘收敛，订正 AI 配额原子预占与家庭可信时区语义、外键汇总 14 条、热敏折叠入口、镜像回退示例与两处代码注释。

> 兼容口径：服务端 + 客户端双端升级，无数据库迁移、schema 仍 v11；NAS 需 `docker pull ghcr.io/skandy03/tidy:1.13.6` 并重启，服务端与 APK 版本号须一致。

## v1.13.5

热敏入口收敛、孤儿图片提醒、录入习惯排序与搜索触控目标批次：**纯客户端升级，服务端零改动、无数据库迁移（schema 仍 v11）**，NAS 无需 pull 镜像或重启，旧服务端配新 APK 完全兼容。

此版本更新内容包括：

1. **58mm 热敏入口折叠 + 未验证标注**：打印中心纸张档去掉「58mm 热敏」平铺选项，改为默认折叠的「标签机直印（尚未真机验证）」行，展开后才露出配对按钮与 58mm 开关；单张标签页 AppBar 去掉实心热敏打印按钮，改在预览下方折叠入口；配对面板首行新增「尚未完成真机验证」警示与「失败时请改用系统打印」说明。58mm 预览 / 1-bit 点阵直印 / 未配对提示 / 系统打印兜底逻辑完全不变。
2. **孤儿图片提醒与成员隐藏入口**：「我的 → 系统设置」卡二「通用」中「图片清理」行对成员角色隐藏（`HouseProvider.isOwner` 判定），屋主进入静默预检一次，确有孤儿图时副标题显示「N 个无引用文件，共 X」；无孤儿图或预检失败保持原副标题，不弹错误态、不自动删；点进 `ImageGcPage` 清理后返回数字即时归零。「我的」页系统设置副标题按角色动态（屋主含「图片清理」、成员不含）。
3. **录入页按习惯排序 + 未配置 AI 降级**：五张录入卡（AI识图 / AI聊天 / 扫码 / 订单导入 / 手动）记住上次选择的录入方式并置顶，其余保持相对顺序；未配置的 AI 卡自动排到已配置卡之后（保留「未配置」角标）；偏好键 `lastEntryMode` 存 `PrefsStore`，重启即生效。五种入口均可正常进入，表单与提交链路不变。
4. **搜索框清除按钮触控目标 48dp**：清除按钮命中区由 24×24dp 扩到 48×48dp（`OverflowBox` 方案，不参与父布局高度计算，搜索框视觉高度仍 48dp），防抖取消与 `setSearchQuery('')` 行为不变；全库 36dp `IconRoundButton` 口径未受影响。

> 兼容口径：纯客户端，服务端零改动、schema 仍 v11，NAS 无需升级。

## v1.13.4

UI 细节一致性与首页稳定性批次（真机走查 + 仓库分析收敛）：**纯客户端升级，服务端零改动、无数据库迁移（schema 仍 v11）**，NAS 无需 pull 镜像或重启，旧服务端配新 APK 完全兼容。

此版本更新内容包括：

1. **单选菜单选中态统一为右侧对勾**：首页与统计页家庭选择器菜单去掉浅绿胶囊底色，改为选中项行尾绿色对勾（18dp），与显示模式 / 排序菜单同一语言；家庭名过长省略号收尾，不再把对勾挤出菜单。
2. **空间管理左缘 16dp 同轴**：面包屑 home 图标去水平 4dp 内边距（左缘 20→16dp）；「物品 (N)」标题在列表 / 网格、有无子空间四种组合下统一 16dp 左缘，与下方卡片同轴。
3. **首页筛选行间距收敛**：分类行与标签行之间多余的 8dp 删除，搜索框 / 分类 / 标签三段视觉间距统一 16dp 基准（48dp 命中区首尾相接不重叠）。
4. **统计页维度选择器间距收敛**：维度 chip 行上下视觉间距由 24dp 收敛到 16dp，与统计页其余 block 一致。
5. **家庭动态页 block 化**：新增顶部「近期动态概览」统计卡（动态总数 / 今日动态 / 添加·编辑·移动·删除计数，按当前筛选纯内存统计）；动态列表按日聚合成「一日一卡」（日期卡头 + 「N 条」胶囊 + 条目细线分隔）；筛选行对齐 16dp 基准；空态 / 错误态收敛 EmptyStateView / ErrorStateView。
6. **空间层级操作区收敛**：行尾 4 个圆按钮收敛为「移动」+「更多」2 个（搬家箱 / 快照导出 / 跨家庭转移收进「更多」菜单）；标题区 141→217dp；左侧展开箭头视觉占位 40→32dp（命中区仍 48dp），图标与头像间距 7→14dp。
7. **首页稳定性修复**：修复任意重建时整棵应用子树被卸载导致导航栈与页面状态丢失（启动 Key 改稳定 ObjectKey）；搜索空间匹配与物品过滤同用 250ms 防抖词；空间结果限高 28% 屏高内部滚动不再挤没物品列表；空间路径省略号收尾；空间重命名后路径缓存即时刷新。
8. **首页监听器对称清理**：搜索焦点监听器 dispose 时对称移除（无行为变化）。

> 兼容口径：纯客户端，服务端零改动、schema 仍 v11，NAS 无需升级。

## v1.13.3

UI 视觉细节与交互一致性收尾（真机走查 15 项缺陷收敛）：**纯客户端升级，服务端零改动、无数据库迁移（schema 仍 v11）**，NAS 无需 pull 镜像或重启，旧服务端配新 APK 完全兼容。

此版本更新内容包括：

1. **备注字段标识常驻与高度收敛**：录入页与详情页备注框 `hintText` 改 `labelText: '备注'`（输入后标签浮到左上角常驻，与「维护周期」「提醒标签」同规格），并移除 `prefixIcon`，初始高度回落约 48dp，长备注可少折一行。
2. **录入方式页 AI 卡角标避让**：「AI 识图」「AI 聊天」两卡的「家庭 / 本机 / 未配置」角标移入标题行（标题 `maxLines:1 + ellipsis`），与 `>` 箭头水平分离，五卡箭头纵向对齐、标题不再换行溢出。
3. **保存设置按钮左对齐**：详情页「保存设置」由 `Alignment.centerRight` 改 `centerLeft`，与借出卡内「借出」按钮同侧，整页视觉统一。
4. **打印中心按钮层级收敛**：AppBar「打印」由带文字的 `FilledButton.icon` 收敛为 `IconButton`（`AppIconSize.lg` 图标与转圈 + `tooltip: '打印'`）。
5. **模板重命名与删除**：新增 `ItemTemplateStore.renameTemplate`（trim 后空名 / 与已有模板重名 / 原模板不存在均拒绝返回 false，改名保序且其余字段不变）；弹层改 `StatefulBuilder` 局部刷新（`maxHeight 0.6×屏高`），重命名二次弹输入框、删除走 `showActionConfirmDialog(danger)`；新增 4 例单测。
6. **封面提前与编辑角标**：录入页封面由折叠组提为独立卡（`AppShape.card(AppRadius.lg)` + 卡头「封面」），有图态右下角常驻 `edit_outlined` 角标，点击弹出「裁剪 / 旋转 / 重新选择 / 删除」四项菜单。
7. **图书扫码测试拆卡置底**：测试块拆为独立卡（卡头圆底图标 + `titleMedium`），与配置卡之间补 `Divider(height: 24)`，两卡纵向平铺。
8. **提醒设置 Chip 网格与备份说明对齐**：两组 Chip 各 3 列等宽（`(maxWidth-16)/3`，`Wrap(spacing:8, runSpacing:8)` + 文本居中）；「备份提醒」说明并入卡头 `subtitle` 并 `titleAlignment: top`，去掉独立 Padding。
9. **商品扫码副标题收敛**：「主源 · 备源 · 国际源」删「· UPC」。
10. **空间大图标模式补 gutter**：大图标模式两处裸 `SliverList(topItems)` 包 `SliverPadding(horizontal: AppSpacing.gutter)`，与默认视图 16dp 边距一致。
11. **统计 / 我的 / 首页卡外缘收敛 16dp**：统计页 10 卡、我的页 6 卡、首页 1 卡补 `margin: EdgeInsets.zero`（外缘由页面 padding 承担），统计页 block 间距 `xl24 → lg16`。
12. **「我的」页头像相机角标移除**：头像改 `Semantics(button: true, label: '更换头像')` + `GestureDetector` 直接渲染，去掉常驻相机角标，保留读屏与长按提示。
13. **深色徽标去白描边**：成员头像徽标描边与家庭页头像堆叠外圈描边改 `AppColors.cardSurface(context)`（浅 `surface` / 深 `surfaceContainerLow`），深色态不再出现白色描边。
14. **空态收敛（8 处）**：AI 设置提供商卡、服务器连接已保存地址弹层、分类编辑二级分类与属性两处、AI 聊天模型选择弹层、附件卡共 6 处单行「暂无」升级为 `EmptyStateView(compact: true, expand: false)`；空间页空态改 `EmptyStateView`（96dp 圆 + 64dp 图标，页面级居中）；打印中心 260×200 固定预览框内「暂无标签」按豁免保留单行样式不改。
15. **按钮层级与零视觉变化 token 收敛**：「测试通知」页 3 按钮收敛为 2 个 `FilledButton` + 1 个 `OutlinedButton`（消除 M3 已淡出 `ElevatedButton`）；`EmptyStateView` / `ErrorStateView` 4 处三元间距与 2 个下拉项宽度 token 化（`AppSpacing.sm/md/xl`），数值零变化。

> 兼容口径：纯客户端，服务端零改动、schema 仍 v11，NAS 无需升级；二维码白底与照片浮层白色图标按固定色豁免保持原样。

## v1.13.2

真机视觉缺陷修复与 UI 规范偏差收敛：**纯客户端升级，服务端零改动、无数据库迁移（schema 仍 v11）**，NAS 无需 pull 镜像或重启，旧服务端配新 APK 完全兼容。

此版本更新内容包括：

1. **P0 首页「今日待办」底纹与全 0 折叠修复**：新增 `AppColors.cardSurface(context)` 作为 L1 卡面唯一口径（浅 `surface` / 深 `surfaceContainerLow`），修复四格摘要与未选筛选 Chip 浅色态与 L0 页面底同色而隐形；修复「四项全 0 折叠单行」分支被无条件覆盖的问题。
2. **P1 列表 gutter 与详情页双重 gutter 修复**：空间列表默认视图补 `SliverPadding(horizontal: AppSpacing.gutter)`，与同页物品列表 / 分类管理 / 首页对齐；物品详情页按已裁决方案 A 一次做到严格 `gutter16`（9 张 Card `margin.zero`）、全页无描边、内边距统一 `lg16`、标题图标 20dp，顺序调整为「展示类信息 → 借出/归还 → 保修状态 → 周期维护 → 数量流水（只读历史）→ 附件」。
3. **使用+1 归位与头部附件数**：「使用+1」迁入「数量与价格」卡标题行（仅分类绑定「使用次数」属性时显示），数量流水回归纯只读；头部名片封面右侧仅在附件数 > 0 时显示「附件 N」胶囊，复用附件区加载计数、零额外请求，旧服务端隐藏与复制/拆分场景不显示。
4. **搜索栏与输入框栅格收敛**：搜索栏 44dp → 48dp，聚焦态 2dp `primary` 边框且底色不变；`inputDecorationTheme.contentPadding` 与 4 处裸覆写统一到 `AppSpacing.md(12)`，输入框统一 48dp 命中档；扩展信息文本属性默认单行 `minLines:1 / maxLines:3`、条目间距 `md12`。
5. **形状族与 token 全量收敛**：`AppTheme.cardTheme.shape` 迁至 `AppShape.card`，12 处 Card 自身显式 RRB 全部迁移（全库 Card 自身无 RRB 残留）；23 处业务淡底收敛至 `AppDataPalette.tintSubtle(0.10)` / `functionIconTint(0.12)` / `tintSoft(0.15)`，保留 15 处逐条登记的豁免与设计值；150 处 `Icon(..., size:)` 收敛至 `AppIconSize`（`xs16 / sm18 / md20 / lg24 / display64`）。
6. **规范与单测**：`docs/redesign-vision.md` 同步 §3.1/§3.3/§3.4/§4.4/§4.10/§4.10.1/§9/§10.3，新增 `app_colors_card_surface_test.dart`、`data_palette_test.dart`、`app_icon_size_test.dart` 与 `app_shape_test.dart` 静态断言，守住 L1 卡面底、alpha 豁免清单、Icon 尺寸阶梯与 Card 形状族。

> 兼容口径：纯客户端，服务端零改动、schema 仍 v11，NAS 无需升级；真机回归待人工按 APK 走查。

## v1.13.1

视觉规范同步与体验升级（M3 Expressive 渐进收敛）：**纯客户端升级，服务端零改动、无数据库迁移（schema 仍 v11）**，NAS 无需 pull 镜像或重启，旧服务端配新 APK 完全兼容。

此版本更新内容包括：

1. **视觉规范同步**：`docs/redesign-vision.md` 补 §1.1 单一数据源、§1.2 `surfaceContainerHighest` 与 8 个 M3 派生 role、`AppDataPalette`、`ExpiryInfo`、形状族/动效/首屏摘要/录入渐进披露规则与 §10 token 全量点检（15 组 HEX / 8 级字阶 / 间距圆角逐位一致）；`ui_review/redesign-vision.md` 标记归档。
2. **图标与圆角 token 收尾**：统一 9 处描边图标（`check_circle_outline` / `error_outline` / `home_outlined`）；`AppRadius` 扩 `xxs=2` / `xs=4`，17 处裸圆角收敛至 token（仅输入框 24dp 组件形态留例外注释）；成员页长名补 ellipsis。
3. **统计数字等宽**：新增 `AppText.statNumber`（`FontFeature.tabularFigures()` 单入口），统计卡、金额与计数统一等宽对齐。
4. **AppMotion 单弹簧入口**：`SpringDescription(mass:1, stiffness:1400, damping:64)`（阻尼比 ≈0.86）替换 3 处 `Curves`，系统「减弱动态效果」时回退 `Curves.linear`；新增 4 例单测。
5. **搜索结果定位强化**：以防抖后的 `itemProvider.searchQuery` 判定搜索态，物品行/卡片追加可点击「所在空间路径」微标（L2 底 + 文件夹图标 + `labelSmall`），点击直达空间；非搜索态零变化。
6. **核心卡超椭圆与选中态 morph**：引入 `AppShape`（`RoundedSuperellipseBorder`），核心物品卡、统计卡、空间卡与头图同族裁切避免角缝；网格多选徽标与打印中心纸张档落地 `md12 → pill` 形状形变（0.2s 走 `AppMotion.curve`）；新增 4 例单测。
7. **首屏「今日待办」四格摘要**：替换原两张大统计卡 + 购物清单卡，2×2 紧凑四格（已过期 / 临期 / 待购 / 借出未还）数据源全部现成，借出模块关闭时收敛三格，四项全 0 折叠单行「今天没有需要处理的物品」；价格模式统计卡保留在摘要下方。
8. **录入渐进披露**：默认仅露「名称 * + 位置 * + 分类（默认）+ 数量」与前置「套用模板」按钮，封面/二级分类/追踪模式/低库存提醒/价格/标签/备注收进「更多详情（选填，已填 N 项）」；模板/扫码/AI 预填命中选填项或校验报错时自动展开，不改字段、校验规则与提交 payload。

> 兼容口径：纯客户端，服务端零改动、schema 仍 v11，NAS 无需升级；无图插画资产不做（沿用 `ItemThumbnail` 与网格头图的分类色淡底圆 + `CategoryIcon` 兜底）。已知限制沿用 v1.13.0 段。

## v1.13.0

服务端并发与写锁加固 + 热敏 / 扫码健壮性收尾 + 文档与版本材料统一：**APK 与 NAS 必须同步升级，含 schema v10 → v11 数据库迁移**（旧库自动备份 `tidy.db.pre-v11-*.bak` 后迁移）。

此版本更新内容包括：

1. **服务端 · AI 配额可信日界时区（schema v11）**：`house_ai_config` 新增 `tz_offset_minutes` 列（家庭维度，屋主写、成员只读；不再依赖客户端每次自报偏移），服务端按可信时区计算配额「自然日」日界，消除东八区 00:00–08:00 跨日消费记前一日、配额早 8 小时才重置的偏差。
2. **服务端 · 写锁与事务串行化**：AI 配额读-判-写串行化；附件并发超限；400 配置类错误不计入失败限流；迁移备份时机前移到建表之前，并补齐 v8→v9 回放测试。（XLSX 解压预算检查前置于 decode 与测试包 `server/tests/__init__.py` 已于 v1.15.0 补齐。）
3. **CI · 注入修复**：`build-image.yml` workflow_dispatch 的版本输入改经 `env` 注入并加 semver 校验，阻断 `1.13.0; touch /tmp/pwn` 式手动输入注入。
4. **客户端 · 热敏与扫码健壮性**：热敏权限 / 配对 / 汇总与扫码源异步刷新；短码归属兜底文案抽取为顶层纯函数（跨家庭拒绝「打开」/「移库」）。
5. **客户端 · 资源与测试债**：网络请求同源收紧、临时文件与 `http.Client` 回收；新增物品模板、App Links join、短码归属等测试。
6. **文档与版本材料**：六份文档统一至 v1.13.0 / schema v11 / 迁移备份 `tidy.db.pre-v11-*.bak`；热敏五处一致标注真机联调状态；快照口径补「含用户手填备注」。

> 兼容口径：服务端与 APK 必须同时升级到 v1.13.0+，NAS 执行 `sh deploy.sh upgrade` 会自动跑 schema v10→v11 迁移（迁移前备份 `tidy.db.pre-v11-*.bak`）；旧服务端配新 APK 时 AI 配额可信时区与写锁加固不生效（接口仍兼容，新功能不可用）。

> **已知限制**：
> 1. 58mm 热敏直印尚未完成真机联调，BLE 实机稳定性未验证，入口保留。
> 2. CI 拉取 Maven Central 可能 429，需人工重跑 workflow。
> 3. `deploy.sh` 数据库恢复需手动执行（脚本不自动改库）。
> 4. `tidy://join` scheme 可能被其它声明同名 scheme 的应用抢注。
> 5. `ai_gateway.dart` 的 `_isQuotaExceeded` 以中文文案匹配 429 配额提示。
> 6. 旧客户端 ≤v1.12.2 删除自定义属性键在新服务端（属性 merge-upsert）下不生效，需升级。

## v1.12.2

图书免 Key 本机兜底 + 58mm 热敏标签机直印：**纯客户端升级，服务端零改动、无数据库迁移（schema 仍 v10）**，NAS 无需 pull 镜像或重启，旧服务端配新 APK 完全兼容。

此版本更新内容包括：

1. **图书 · 仅免 Key 源的本机兜底**：新增 `BookLocalFallbackService`（只接收 ISBN-13，不带 `X-Book-Config`、不读 `BookSourceConfig`、不下发或内嵌任何 Key），按「豆瓣（m.douban.com rexxar）→ OpenLibrary」顺序查询、10 秒总预算、命中即停；仅当主服务不可达（`BookSvcUnavailable`）或解析失败（`lookup == null`）时触发，服务端明确 `found=false` 视为查无、不重复打外部源；两源均失败维持原有「查书服务未连接，可手动填写」提示并正常手填。命中结果带「本机兜底」来源角标；`cover_book.dart` 对 `doubanio.com` 封面补 `Referer: https://m.douban.com/` 且不携带任何 token。图书扫码设置页新增「本机免 Key 兜底查书」开关（默认开），进设置备份往返（旧备份缺字段默认开）。
2. **热敏 · 58mm BLE 直印地基与入口**：新增 2 个依赖 `flutter_blue_plus` / `image`（`pubspec.lock` 同步），AndroidManifest 补蓝牙扫描/连接权限（`neverForLocation`），配对面板进入时用 `permission_handler` 运行时申请（Android 11- 补定位权限）；`ThermalPrinterService` + `BleThermalTransport` 实现扫描/配对/记忆 MAC（仅存本机 `PrefsStore`，不进服务端）、BLE 分包 ≤180B 逐包 await + 20ms 间隔、自检标签；`ThermalLabelCard` 为 58mm 203dpi 独立紧凑版式（384×340 dots、200 dots QR、白底黑字 1-bit 二值化）；ESC/POS `GS v 0` raster 编码自实现，不引入 `esc_pos_utils_plus`。
3. **热敏 · 打印中心与单张标签页接入**：打印中心纸张规格新增「58mm 热敏（直印）」档与配对状态行，未配对时提示「未配对热敏打印机，请先配对，或切换为系统打印」，可切回系统打印；单张标签页增「直印热敏（58mm）」按钮；A4 / 60×50 / 50×30 / 自定义四档与系统打印兜底保持不变。

> 兼容口径：纯客户端，服务端零改动、schema 仍 v10，NAS 无需升级，旧服务端配新 APK 全部功能可用。图书本机兜底仅访问免 Key 公共源，主服务在线时优先走主服务；热敏直印需 58mm BLE 打印机（支持 ESC/POS `GS v 0`），配对 MAC 仅存本机；**尚未完成真机联调，BLE 实机稳定性未验证，入口保留**（真机联调按用户指南 §十四 逐项走查）。

## v1.12.1

家庭 AI 日配额本地日界小修：**服务端 + 客户端双端升级，无数据库迁移（schema 仍 v10）**，NAS 需 `docker pull ghcr.io/skandy03/tidy:1.12.1` 并重启（旧库原样可用，无需备份）。

此版本更新内容包括：

1. **服务端 · 配额按客户端本地自然日归零**：`POST /api/ai/proxy` 请求体与 `GET/PUT /api/houses/{id}/ai-config` query 新增可选 `tz_offset_minutes`（`-840..840`，缺省 0 = UTC 自然日，东八区=480）；`_usage_day` / `_today_usage` / `_record_usage` 统一按 `utc_now_naive() + timedelta(minutes=offset)` 取日历日，消除东八区 00:00–08:00 消费记在前一天、配额在早上 8 点才重置的偏差。429 文案改为「请明日 0 点后重试」。
2. **服务端 · 防透传**：`ai_proxy` 转发上游 OpenAI 前显式剔除 `house_id` 与 `tz_offset_minutes`，不污染上游请求体。
3. **客户端 · 全链路带本地偏移**：`AiGateway` 代理请求带 `tz_offset_minutes`；家庭 AI 配置 GET 带同口径 query，`ai_daily_used` 与配额判定同日；直连 OpenAI 的 body 不变。

> 兼容口径：新 APK + 旧服务端（v1.12.0）多传字段被 `AiProxyIn(extra="allow")` 接收但旧逻辑忽略，仍按 UTC 日、不出错；旧 APK + 新服务端缺省 0，行为不变；不迁移 `ai_daily_usage` 历史行。

## v1.12.0

文档附件 + 搬家箱 + 商品扫码服务端双路 + 只读清单快照 + 周期维护提醒：**服务端与 APK 双端升级，schema v9 → v10**（自动备份 `tidy.db.pre-v10-*.bak`），备份升 v4，NAS 需 `docker pull ghcr.io/skandy03/tidy:1.12.0` 并重启。

此版本更新内容包括：

1. **服务端 · schema v10 两表两列 + 旧 App 写保护**：新增 `item_documents`（物品文档附件）与 `house_barcode_config`（家庭公用扫码源配置，含 Key 永不进导出）两表，`spaces` 加 `is_box` / `box_no` 两列；`update_space` 改按 `model_fields_set` 仅更新请求体显式字段，旧版 APK 全字段 PUT 不清搬家箱标记；物品跨家庭移动与空间整树转移同步 `item_documents.house_id`。
2. **服务端 · 物品文档附件 5 端点**：上传 / 列表 / 原样下载 / 改名 / 删除；魔数白名单 JPEG / PNG / WebP / PDF，单文件 ≤20MB、每件 ≤3 个；`path.write_bytes(data)` 原样直存（不压缩、不重编码、不剥 EXIF，SHA-256 一致），`display_name` 自定义展示名 + `FileResponse(filename=...)` 中文下载头；软删与删空间不动附件，仅物品永久删除清行与文件；GC 引用集纳入 `item_documents.filename`。
3. **服务端 · 导出导入 v4**：`TABLES` 16→17 张（新增 `item_documents`），zip 打包/导入增加 `documents/`，解压预算 400MB/2000 条 → 800MB/4000 条；`house_barcode_config` / `house_ai_config` 永不进导出。
4. **服务端 · 商品扫码双路 4 端点**：`GET/PUT /houses/{id}/barcode-config` + `/test` + `POST /api/barcode/proxy`；配置读端点 Key 一律脱敏为 `******`，屋主可写、成员 403；代理三级链（主国内源 → 备国内源 → OFF 四库 → UPCitemdb），`FailureLimiter(5 次 / 300s)` 仅连续上游异常/未配置计失败。
5. **客户端 · 附件区 / 快照 / 搬家箱 / 扫码双路 / 周期维护**：详情页附件区（复用已有 `file_selector`，旧服务端 404 静默隐藏）+ 孤儿清理页 `documents` 类；全员可见纯客户端只读清单快照（全家庭 / 单空间含子树，文本或 PDF，不含附件与 PII）；搬家箱标记 / `BX-XXXX` 箱号端点 / 箱内清单 / 四档标签打印 / 取消保留箱号；扫码线路双勾 + 家庭公用扫码源卡 + 设置备份 `useLocal/useServer`；周期维护四档（每周/每月/每季/每年，完成即重置）+ 详情页独立区 + 四条写路径保全 + 每日巡检汇总去重 + 设置开关。

> 兼容口径：服务端与 APK 需同时升级到 v1.12.0+（schema v10）；旧 App（v1.11.9）配新服务端既有功能可用且搬家箱标记不被旧版 PUT 清掉，新附件区静默隐藏；旧备份 v1/v2/v3 仍可导入。

## v1.11.9

纯客户端功能补齐批：**物品模板（另存 / 套用 + 备份）+ 资产清单 PDF 报告 + 低库存补货建议降级增量 + `tidy://join` 外部唤起 + DEPLOY 环境变量补全**。无服务端改动、无数据库迁移（**schema 仍 v9**），NAS 不升级、tag 不触发 build-image。

此版本更新内容包括：

1. **客户端 · 物品模板（改动 1）**：新建 `item_template_store.dart`（SharedPreferences 持久化，键 `item_templates_v1`，`version=1` 兼容写法）。物品详情页「另存为模板」按钮（`canEdit` 可见）提取字段预设（复用 `Item.toJson()` 核心子集，**排除** id / 空间 / 归属 / 时间戳 / 图片 / 遗留 `minStock`；低库存阈值由 `customAttributes._low_stock_threshold` 覆盖）；录入页卡头「套用模板」按钮，**只填空字段不覆盖已输入**，分类套用触发二级分类联动，品牌 / 储藏 / 保质期 / 保修并入备注（表单无独立控件）；设置备份增 `itemTemplates` 段（旧备份缺字段默认空，不破坏兼容）。模板为个人本机数据，不做家庭共享。
2. **客户端 · 资产清单 PDF 报告（改动 2）**：新建 `asset_report_service.dart`，按 `pw.Document` 生成封面（家庭名 / 日期 / 币种）+ 汇总（件数 / 总价 / 分类分布）+ 分项明细表（名称 / 分类 / 空间 / 数量 / 单价 / 小计 / 购买与保修到期）；**口径与「物品总价」页一致——只导 `price` 非空的已估值物品**，总价 `(price ?? 0) × quantity`；入口在统计 Tab →「物品总价」详情页 AppBar 右上角 PDF 图标（仅非选择态显示，不干扰批量操作）；输出走 `SharePlus.instance.share(ShareParams(files: [XFile(...)]))`（全库既有范式），本地生成先落盘再分享、全程不上传云。中文字体打包 Noto Sans SC **GB2312 一级字库子集**（SIL OFL 授权，约 1.1MB，pdf 包 `rootBundle` 读字节），字库外字符降级为 `?` 不崩；字体缺失时降级 Helvetica。
3. **客户端 · 低库存补货建议（改动 4，降级增量）**：每日巡检汇总文案「低库存 N 件」改「建议补货 N 件」（与家庭共享购物清单措辞区分）；低库存页加「导出补货建议」按钮，导出物品名 + 待购数文本（待购数 = 阈值 − 现有数量 + 1，最低 1，与购物清单同口径），走 `Share.shareXFiles` 分享。**不新建清单、不共享、购物清单行为零变化**。
4. **客户端 · `tidy://join` App Links（改动 5）**：`AndroidManifest.xml` MainActivity 加 VIEW intent-filter（`scheme=tidy` + `host=join`）；新增 `app_links` 依赖（**同步更新 `pubspec.lock`，CI `--enforce-lockfile` 通过**），`main.dart` 的 `_AuthGate` 监听 initialLink + uriLinkStream，复用 `invite_scanner_page.dart` 的 `parseInviteCode` 解析邀请码，导航到 `ServerSettingsPage(initialInviteCode: code)` 走现有加入流程（未登录天然落到登录 / 加入引导页）；去重处理后台恢复重复投递；与 App 内扫码识别并存互不干扰。
5. **文档 · DEPLOY 环境变量补全（改动 7）**：补全 9 个此前未列的环境变量——`AI_DAILY_QUOTA`、`BOOKSVC_DATA_DIR` / `OFFLINE` / `DAILY_LIMIT` / `SHOWAPI_APPID` / `SHOWAPI_SECRET` / `ISBNWORK_KEY` / `JUHE_KEY` / `GOOGLE_KEY`，并说明图书源 Key 可选、家庭 AI Key 在 App 内配不走环境变量。

> 兼容口径：纯客户端，服务端零改动、无 schema 迁移，NAS 无需 pull 镜像（v1.11.9 的 tag 同样按 `build-image.yml` tag-first 流程触发服务端镜像构建，但服务端代码未变，不升级亦可）；旧服务端配新 APK 全部功能可用。物品模板 / 补货建议导出为个人本机数据，不随家庭共享；PDF 报告为本地生成分享。

## v1.11.8

家庭 AI 日配额 + 盘点 / 删除写锁补强 + 延期下限时区化 + 客户端体验与视觉收尾批：**服务端写事务补强（盘点确认 / 删除联动）+ 家庭 AI 日配额（schema v9）+ 客户端可访问性 / 表单校验 / 危险防抖 / 文案与视觉 token 化**。有数据库迁移（**schema v8 → v9**）。

此版本更新内容包括：

1. **服务端 · 家庭 AI 日配额（D2）**：新增 `ai_daily_usage` 表（`house_id` + `day` + `used`，唯一索引 `(house_id, day)`）与 `house_ai_config.ai_daily_quota` 列（NULL = 环境变量 `AI_DAILY_QUOTA` 默认 100、0 = 不限、>0 = 上限），schema 升至 **v9**（22→23 表 / user_version 8→9）；`POST /ai/proxy` 按上游 HTTP 200 计数、超限返回 429（家庭配额 429 立即停，不误当上游限流换候选）；`GET/PUT /houses/{id}/ai-config` 读写扩 `ai_daily_quota` / `ai_daily_used` 字段；新增 11 用例（`test_z12_v1118.py`），schema 断言同步
2. **服务端 · 盘点 / 删除写锁补强（B3 / E1）**：`check_item`（盘点确认）与 `delete_item`（物品删除联动）读前 `BEGIN IMMEDIATE` 取 SQLite 写锁、锁超时 409；`check_item` 补 IntegrityError 幂等兜底；新增删除 × 归还并发用例（ThreadPoolExecutor 模式）
3. **服务端 · 延期下限时区化（B1）**：`LoanExtendIn.tz_offset_minutes` + `loans.py _local_today(body.tz_offset_minutes)`，借出延期下限按家庭时区计算；API.md 措辞同步
4. **客户端 · 体验 14 项**：可访问性 7（订单导入 / 录入卡片 / 二维码打印 / 批量预览 / 空间层级 / 购物清单 / 盘点结果读屏语义）、表单校验 3（盘点清单 / 借出 / 订单 CSV 字段级 inline 校验）、危险语义 / 防抖 2（屋主转移确认 + 借出结果弹窗计数校验）、文案 4（AI 设置计费说明 / 三处异常友好化 / 启动超时措辞 / 无家庭引导重试）
5. **客户端 · D2 配额 UI**：家庭公用 AI 卡加「每日 AI 用量上限」输入（0~100000 整数、空 = 服务端默认、0 = 不限、>0 = 剩余显示），成员只读用量说明；`ai_gateway` 家庭配额 429 立即停
6. **客户端 · 视觉 5 类（N-P3-1/3/5/6/7）**：卡头 token 逃逸 4 处（序号圆点 / 图标 chip / 徽章统一 `surfaceContainerLow` + 标题走 `AppText` + 间距 / 圆角走 token）；off-grid 字面量（间距 2/3/6/10dp、圆角 10、图标 11、`AppSpacing` 误当 radius）9 文件改 token；scrim（图片预览 `barrierColor` 改 `colorScheme.scrim`，图片浮层控件 `black54` 补 §9 第 6 类豁免注释）；门面绕过（titleMedium / labelSmall / bodySmall 改 `AppText`）；filled 图标与 tertiary 越界（`check_circle` / `error` / `chevron_right` / `arrow_drop_down` 改 outlined，识图角标与同步按钮 tertiary 改 primary）
7. **文档 · 契约入库（F2 / D3）**：`redesign-vision.md`（含 §9 第 6 类豁免）同步进 `docs/`；`RELEASE_STATE.md` 标题下加「当前版本」行

> 兼容口径：**服务端与 APK 需同步升级**（服务端 ai / inventory / items / loans / schema 均有改动）；**有数据库迁移、schema v8 → v9**，NAS 需 `docker pull` 新镜像并重启（首次启动执行 v9 迁移，旧库自动备份 `tidy.db.pre-v9-*.bak`）。旧服务端配新 APK 接口仍兼容，但家庭 AI 配额与盘点 / 删除写锁不生效。

## v1.11.7

第八 / 九轮点检合并修复批：**服务端写事务串行化（借出 / 归还并发正确性）+ 服务端发版链 / 部署 / 测试缺口加固 + 客户端 UI 修整与两项裁决 + 文档口径纠错**。无数据库迁移（**schema 仍 v8**）。

此版本更新内容包括：

1. **服务端 · 借出 / 归还写事务串行化**：`database.py` + `deps.py` 新建独立写引擎（autocommit，复用 WAL / busy_timeout / foreign_keys PRAGMA）与 `get_db_write()`（yield 前 `BEGIN IMMEDIATE` 读前取锁、兜底 rollback / close）；`loans.py` 四个写端点（借出 / 归还 / 延期 / 取消）把「读可用量 → 判定 → 写 loan / line / event」整段置于同一写锁内，锁超时转 409 友好提示。修复三类并发竞态——两人并发借同一物品不再超借、两人并发归还同一明细不再重复结算、归还与取消并发不再把已 `returned` 改回 `cancelled`；新增 3 个真实多线程并发用例 + conftest 限速器自动 reset fixture
2. **服务端 · 发版链 / 部署 / 测试缺口加固**：`build-image.yml` `workflow_dispatch` 加 `version` 必填输入（手动触发禁止回退 `0.1.0`）、`promote` job 仅 tag push 才跑（dispatch 不再覆盖 `latest`）；`items.py` `_parse_cas` 按 naive / aware 分支（`+08:00` 输入不再 spurious 409）+ 3 用例；`deploy.sh` 把 `docker compose up --force-recreate` 包进回滚块并补 DB 备份恢复提示；补 v6→v7 两步骤迁移回放测试与 xlsx 三预算用例
3. **客户端 · UI 修整**：8 处异常直出统一 `friendlyErrorDetail`；盘点批量改顶部线性进度 + 计数 + 取消按钮 + 逐项成功 / 失败汇总（catch 不中断后续项）；头像对比色公开复用（去硬编码 `Colors.white` 与固定字号）；逾期语义改 `error` + `surfaceContainerLow`，与「今天到期」深浅可区分；7 处裸绿收进 `AppDataPalette`；「借出中」角标走 `AppText.labelSmall` + `AppRadius` / `AppSpacing` token；4 处筛选 Chip 换共享 `AppFilterChip`（读屏可识别选中态）；服务器连接页空态对比度 `Colors.grey` → `onSurfaceVariant`
4. **客户端 · 两项裁决**：`AppText` 新增 `titleSmall` 门面（具名排版 role 由 8 级补为 9 级），13 处直用 `Theme.of(...).textTheme.titleSmall` 改走门面；`AppDataPalette` 新增 `functionIconTint`（统一 alpha 0.12）身份色淡底 token
5. **客户端 · 知识债 O1 / O2**：扫码页注释与 `codes.py` 家庭过滤口径对齐（服务端 resolve 已按家庭过滤、客户端比对为兜底）；`main.dart` 缩进修正
6. **文档 · 口径纠错**：README 删「内置 Key」三级宣称，改「本机自填 Key / 家庭公用 Key」两级并注明「两者均未配置即未配置」；`FAMILY_SHARING.md` 协作入口改「系统设置 → 协作模块卡（v1.11.2 起）」与 USER_GUIDE 对齐；README 拆清「边界层格式规范化（v1.10.0 已做）」与「服务端内部 naive UTC 改造（未做）」两个概念、APK 名更新至本版；`RELEASE_STATE.md` 台账行序修正与 v1.11.1 补时分

> 兼容口径：**服务端与 APK 需同步升级**（服务端 loans / database / items / deploy 均有改动）；**无数据库迁移、schema 仍 v8**，NAS 需 `docker pull` 新镜像并重启。旧服务端配新 APK 接口仍兼容，但借出 / 归还的并发修复与发版链加固不生效。

## v1.11.6

AI 模型下拉统一 + 扫码两卡收拢 + 同步按钮移入家庭卡：**候选链与默认模型下拉统一为单行「模型名 (提供商) + [聊天|识图] 角标」+ 家庭公用线路括号显示真实提供商名 + 扫码设置页 API 提供商卡与 API Key 卡观感收拢 + 「从本机同步到家庭」按钮移入家庭卡顶部。** **纯客户端、APK 单发**——无服务端升级、无数据库迁移（schema 仍 v8，NAS 不升级）。

此版本更新内容包括：

1. **模型下拉样式统一**：候选链菜单项由两行（模型名重复出现两遍）改为单行 `模型名 (提供商)` + 右侧 `[聊天 | 识图]` 角标；默认模型下拉同步加角标，两处下拉观感一致；家庭公用线路括号内显示真实提供商名（服务端 ai-config 已下发 provider name，客户端补映射）
2. **扫码设置页两卡轻量收拢**：「API 提供商」卡与「API Key」卡不做成一张大卡，只观感收拢——卡间距 `lg→sm`，Key 卡卡头降为卡内小节标题，额度说明去重（详情卡「免费额度」行已含完整额度）
3. **「从本机同步到家庭」按钮移入家庭卡顶部**：按钮从 AI 设置页两卡之间的居中悬浮位，移到家庭公用 AI 卡卡头之后第一项（左对齐，屋主可见），消除语义错位与 GlobalKey 跨页调用

> 兼容口径：纯客户端改动，**无需升级服务端**；schema 仍 v8、NAS 无需 pull。

## v1.11.5

AI 候选链与家庭卡修整批：**候选链模型下拉独占一行（长模型名不再截断）+ 家庭卡三区块重排 + 输入框背景色统一 + 默认模型与候选链差异 UI 说明 + 扫码设置页主源备用源切换器前置与卡头范式统一 + 详情页借出归还卡移到扩展信息之后。** **纯客户端、APK 单发**——无服务端升级、无数据库迁移（schema 仍 v8，NAS 不升级）。

此版本更新内容包括：

1. **候选链模型下拉独占一行**：候选链单项由单层 `Row` 改为两行 `Column`——第一行 = 序号 + 线路下拉 + 删除（右对齐），第二行 = 模型下拉独占整行（全宽 `isExpanded`），展开菜单宽度 ≈ 350dp，与本机默认模型下拉同宽；`MiniCPM-V-4.6-Instruct` 等长模型名不再截断（此前被线路下拉 + 删除按钮挤窄至约 200dp）
2. **家庭公用 AI 卡三区块重排**：A 身份概览（共用说明与「当前家庭配置」统计合并为一句副标题）/ B 线路选择（provider 下拉 helper 精简）/ C 编辑表单（「接口与 Key」「模型与默认」两组，组间轻量小标题），消除连堆多段小字的杂乱感
3. **输入框背景色统一**：家庭卡 `_fieldDec` 底色回全局基准 `surfaceContainerHighest`，消除「输入框底色比别处浅」的不一致
4. **默认模型与候选链差异 UI 说明**：本机卡补「仅当下方 AI 候选链留空时生效；填了候选链则完全按候选链顺序执行」；家庭卡默认聊天 / 识图 helper 对齐口径「候选链为空时生效」；候选链段头「命中即停」前置突出
5. **扫码设置页主源备用源切换器前置**：`主源 / 备用源` 分段切换从三张 Key 卡内提到页面最上方（页面级作用域选择器），第一屏即可看清当前在配对象；三处重复控件收敛为一处
6. **扫码设置页卡头范式统一**：6 处手写卡头收敛为 `_buildCardHeader`（34px 圆底图标 chip + titleMedium 标题 + 副标题 + 徽章），与「我的页」/家庭卡同款；诊断与备用源说明句上移进卡头副标题
7. **详情页借出 / 归还卡后移**：借出 / 归还卡从数量价格卡与补充卡之间，移到扩展信息卡之后（展示类信息连续在前、借还操作沉到其后）；复制 / 拆分场景仍不显示该卡

> 兼容口径：纯客户端改动，**无需升级服务端**；schema 仍 v8、NAS 无需 pull。

## v1.11.4

AI 设置与扫码设置修整批：**国际源改真父子层级（撤销 v9 UPC 独立语义）+ 候选链模型下拉两行显示 + 家庭多 provider 下拉切换 + 扫码 Key 配置对象切换 + 商品扫码全链路诊断 + AI 设置页三段化（删家庭段头）。** **纯客户端、APK 单发**——无服务端升级、无数据库迁移（schema 仍 v8，NAS 不升级）。

此版本更新内容包括：

1. **撤销 v9 UPC 独立语义（国际源真父子层级）**：新增「国际源」总开关（`barcode_intl_master_enabled`，默认开）作为 **OFF 四库与 UPCitemdb 的父级**——总开关关闭时，两个子开关即使开着也不发任何国际请求；总开关开启时，两子项各自仍可独立开 / 关。**v1.11.3 v9 拍板的「国际源关、UPC 仍可补查」独立语义就此作废**；扫码设置页三按钮改为层级排布（国际源 + 缩进 OFF 四库 / UPCitemdb），总开关关时子项文字置灰但保留开关状态
2. **候选链模型下拉两行显示**：候选链模型下拉的菜单项由单行截断（`MiniCP...`）改为**两行菜单项**（友好名 ≤2 行 + 提供商 · modelId + 类型角标，`minWidth: 260`），完整模型名不再被截断；按钮收起态仍保持单行
3. **家庭多 provider 下拉切换**：家庭公用 AI 卡新增**下拉式选择器**（两行菜单项），家庭配置多个提供商时逐个切换查看 / 编辑，保存不丢其他 provider；下拉仅在拥有者可见
4. **扫码 Key 配置对象切换**：商品扫码「API Key / rollapi」卡新增**「配置对象：主源 / 备用源」分段切换**——Key 写入当前对象自己的 key 槽（主源与备用源 Key 分开存，互不覆盖）；新增 `isBarcodeKeyReady(provider, key)` 供配置状态判定
5. **商品扫码全链路诊断**：设置页测试卡改「**全链路诊断**」——依次独立跑满四级（主源 / 备用源 / OFF 四库 / UPCitemdb），**不受真实扫码链「命中即停」限制**，逐行显示「来源 · 状态徽标 · 命中商品名 / 失败摘要」+「4 级中 N 级可用」汇总；任一级异常只记本行失败、不中断其余级；只自检，**不写扫码缓存、不改扫码角标**。附「国内示例 / OFF 示例 / UPC 示例」三类条码快捷填充
6. **AI 设置页三段化**：删「家庭公用 AI」段头（卡即段、无段头），四段 → 三段（① 本机 AI → ② 启用线路 → ③ 候选链）；同步按钮上提、文案与 helper 修正；家庭卡去掉绿色描边（与全局 CardTheme 无边框基准统一）
7. **设置备份兼容**：`barcode` 段新增 `intlMasterEnabled`（缺字段默认开）；旧备份导入不报错、缺字段保持本地现值

> 兼容口径：纯客户端改动，**无需升级服务端**；schema 仍 v8、NAS 无需 pull。升级后国际源默认开（行为与 v1.11.3 一致），仅「总开关关 + UPC 开」的旧组合会被新层级纠正（UPC 随之关闭）。

## v1.11.3

商品扫码备用源批：**扫码查询改走「本机三级链」——主源 → 国内备源 → OFF 四库轮询 → 可选 UPCitemdb 兜底，纯客户端实现**。**纯客户端、APK 单发**——无服务端升级、无数据库迁移（schema 仍 v8，NAS 不升级）。

此版本更新内容包括：

1. **本机三级链**：`BarcodeService.queryBarcodeWithFallback()` 按「主源 → 国内备源 → 国际源 → UPCitemdb」顺序逐个尝试、命中即停、**不合并**；任一级异常（超时 / 429 / 非 200）吞掉后继续下一级；全失败返回 `found=false` 不抛错。国内备源默认 `apizero-pro`（复用该源已配 Key），设为 `none` 或等于主源时跳过
2. **OFF 四库轮询（国际源）**：主源与备源均未命中且「国际源」开关开时，轮询 Open Food Facts 四库——food / beauty / product / petfood（`world.openfoodfacts.org` 等四域名，**必须带自定义 UA**）；跨库 404 由 `status_verbose` 里的 `different product type: <type>` 路由（`food`→FOOD、`beauty`→BEAUTY、`product`→PRODUCTS、`petfood`→PETFOOD，实测 token），队列 + `visited` 防循环；四库全 miss 静默返回。免 Key、仅英文原名、中文自填
3. **UPCitemdb 可选兜底（默认关）**：UPC 开关与「国际源开关」**互不依赖**（v9 独立语义）——国际源关但 UPC 开，四库段整体跳过、仍直接补查 UPC；UPCitemdb 命中按 `items[0]` 映射（`title`→商品名、`brand`→品牌、`images`→图等）。需 VPN；trial endpoint 约 100 次/天
4. **来源溯源 + 商品表单角标**：`BarcodeResult.source` 与 `BarcodeScanResult.source` 全链路透传；商品名旁显示来源角标（`本机·apizero` / `本机·OFF` / `本机·美妆` / `本机·日用品` / `本机·宠物` / `本机·UPCitemdb`，按 §4.5 命名），提示「国际源英文原名可修改」；书籍 / 手工录入（`source==null`）不显示角标
5. **扫码缓存**：SharedPreferences 单键 `barcode_cache_v1`，按「源组合」隔离（换主源 / 备源 / 国际源开关 / UPC 开关不读旧缓存）；命中 30 天、未命中 7 天 TTL、500 条 LRU、`queriedAt` UTC
6. **扫码设置页拆分**：「我的 → 通用设置」的「扫码设置」拆为「商品扫码」「图书扫码」两个独立入口（不做页内 TabBar）；商品扫码页保留主源 + 备用源下拉 + 国际源开关 + UPC 兜底开关（默认关）+ 清除缓存按钮 + 本机测试卡；图书扫码设置独立成页（数据源开关 / Key / 日上限 / ISBN 测试），两侧状态互不串扰
7. **设置备份兼容**：`barcode` 段新增 `backupProvider` / `intlFallbackEnabled` / `upcitemdbEnabled`（UPC 缺失按 false 恢复）；旧备份导入不报错，缺字段用默认值；保留 `bookSvcUrl` / `bookSourceConfig` 往返
8. **署名**：商品扫码设置页底部与 `USER_GUIDE.md` 注明「商品数据来源：Open Food Facts 等（ODbL 授权）」

> 兼容口径：纯客户端改动，**无需升级服务端**；schema 仍 v8、NAS 无需 pull。升级后旧配置不丢（新增字段有默认值）；书籍扫码链路（服务端 booksvc）不动。

## v1.11.2

UI 修整批：**协作模块入口移位 + AI 候选链显式化 + AI 设置页四段重排与美化**。**纯客户端、APK 单发**——无服务端升级、无数据库迁移（schema 仍 v8，NAS 不升级）。

此版本更新内容包括：

1. **协作模块入口移位（改动一）**：「我的」页通用设置卡底部的「协作模块」分区删除，迁到**系统设置页**独立卡片（三卡分区：服务器 / 通用 / 协作模块，各带图标 chip + 标题 + 副标题页头）；协作模块卡含「借出归还」「分工盘点」两个开关（`enable_loans` / `enable_inventory`），切换后家庭协作卡入口相应显示 / 隐藏——**零逻辑变更**，仅换位置
2. **AI 候选链显式化（改动二）**：聊天 / 识图各一张**最多 3 项有序列表**，取消 v1.11.1 的「默认 / 备用 / 自动」三层隐式编排。每项 = 线路（本机 / 家庭）+ 模型（纯下拉选已配置模型）；**候选链只显示已启用线路**——关掉的线路连文字带模型都不出现、不占 3 项槽、数据保留；已填禁用线路项整行隐藏，重新勾选后恢复。模型失效 / 线路关闭的项自动跳过，后续项补位；**空链回退旧逻辑**（默认模型打头 + 自动顺延，升级不失效），显式链非空但全部失效则不回落、按线路状态给具体文案
3. **「我的 → AI 设置」入口徽章接候选链（改动三）**：显式链已配置时徽章显示「本机 / 家庭 / 混合」（按实际线路构成），不再只看默认模型；候选链非空也计为「已配置」
4. **模型下拉类型角标（改动四）**：候选链模型下拉每项右侧带「识图 / 聊天」角标——`vision` 型可识图+文本（超集）、`chat` 型仅文本；聊天链两种都列、识图链只列 vision；角标不影响选中与提交（仍提交 modelId）
5. **AI 设置页四段重排 + 美化（改动五，零逻辑变更）**：页头（标题 + 副标题）→ ① 本机 AI（大模型提供商 + 默认模型）→ 「从本机同步到家庭」居中按钮（上提，逻辑不变）→ ② 家庭公用 AI → ③ 启用线路（两组勾选）→ ④ 候选链（两张链卡 + 失败自动换源 Switch）；统一「序号 + 图标 chip + 标题 + 副标题」段头、候选链每行独立描边小卡；严守冻结色板 + `AppText`/`AppSpacing`/`AppRadius` token，不引入新色 / 渐变 / 阴影
6. **设置备份兼容**：备份导出含显式候选链（`aiCandidates`）；旧版本备份（只有默认模型字段）导入不报错，恢复为候选链第 1 项

> 兼容口径：纯客户端改动，**无需升级服务端**；schema 仍 v8、NAS 无需 pull。升级后未手动配置候选链时 AI 聊天 / 识图仍按 v1.11.1 旧逻辑可用，不失效。

## v1.11.1

AI 多源回落批：**AI 识图 / AI 聊天 / 订单截图抽取四个 AI 调用点统一改走「本机 + 家庭双路」自动换源**。**纯客户端、APK 单发**——无服务端升级、无数据库迁移（schema 仍 v8，备份仍 v3）。

此版本更新内容包括：

1. **回落编排层**：`AiGateway.postCompletionWithFallback()` 按候选链顺序逐个尝试、成功即停；候选链 = 本机 → 家庭（内置档当前无 Key，自动跳过）。失败可回落：`401 / 429 / 5xx / 网络超时 / HTTP 200 解析失败`；`400 / 403` 参数或权限错立即停；**`429` 只回落一次即停**（避免家庭代理 `proxy_limiter` 加速锁 5 分钟）
2. **候选链组装**：`AiCandidateChain.build()` 读设置页两组线路勾选 + 本机模型池 + 家庭脱敏模型列表，产出 `(provider, modelId, type)` 候选；**双勾时本机段只留主 + 1 备、第 3 槽留给家庭主**（决策 3：整体最多 3 项，最坏 3×60s）；**本机段候选池 `enabledModels` 不过滤 type**（聊天默认模型可为 vision 型）
3. **四个调用点全部改**：识图页（`ai_vision_scan_page`）、表单内识图（`vision_flow`）、AI 聊天录入（`ai_chat_page`）、订单截图抽取（`order_extract_service`）。聊天走 chat 候选链；识图页 / 表单识图 / 订单抽取**共用同一条 vision 候选链**。均去掉旧 `effective*ModelId` 单路硬判决
4. **跨能力换源重建消息体**：`bodyBuilder(c)` 按候选 `type` 重建 messages——`vision` 型带 base64 图 + 视觉 prompt、`chat` 型纯文字（图片仅作封面不进 messages），跨能力换源不再触发 400
5. **设置页「AI 多源回落」卡片**：聊天线路 / 识图线路两组勾选（各 本机 + 家庭，默认双勾）+ 全局「失败自动换源」Switch（默认开）；单组都不勾显示关闭提示；家庭线路（含家庭识图）经 NAS 中转、消耗屋主模型额度，页面如实提示
6. **统一提示口径**：候选链为空时按线路状态给出具体原因（「本机未配置自填 Key」/「家庭线路不可用」/「未启用 AI 线路」），不再笼统报「请先配置 Key」；备用源尝试时状态栏显示「正在尝试备用源 N/M」
7. **顺手修复**：`package:http` `Response` 中文 body 在无 charset 头时按 Latin1 编码崩溃——响应头统一用**小写 `content-type` + `charset=utf-8`**（此前家庭代理返回中文错误文案时会崩溃）

> 兼容口径：纯客户端改动，**无需升级服务端**；schema 仍 v8、备份仍 v3，旧 APK / 旧服务端均不受影响。AI 来源角标照常显示实际来源（本机 / 家庭），发生回落时标「已换源」；回落不写回默认模型、不改写勾选或开关状态。

## v1.11.0

家庭协作增强批：**A 分工盘点 + B 借出归还**，服务端与 APK 需同时升级（**schema v7→v8 迁移，旧库自动备份 `tidy.db.pre-v8-*.bak` 后迁移**），无 iCal/邮件/SMTP/FCM 新提醒通道。

此版本更新内容包括：

1. **schema v8 / 22 表**：新增 6 张表——盘点三表（`inventory_sessions` / `inventory_assignments` / `inventory_checks`）+ 借出三表（`item_loans` / `loan_lines` / `loan_events`）；`items` 加 `tracking_mode`（`qty` 按数量 / `serial` 逐件，默认 `qty`；serial 强制 `quantity=1`）
2. **A 分工盘点**：对一个空间发起轻量盘点，快照分派给成员；三条确认路径（扫码 / 手输物品短码 / 清单勾选）逐件三态确认 `present/missing/skipped`，进度与差异（`InventorySessionDiff`：total/found/missing/skipped）一律按分派快照计算，借出中物品计入 `skipped`；盘点不写 `quantity_logs`
3. **B 借出归还**：借出主单（`item_loans`）+ 逐行明细（`loan_lines`，serial 型一行一件 / qty 型一行一批）+ 事件流水（`loan_events`，只追加）；借用人可为家庭成员或仅填名字（外部借用人名字快照）；逐行归还 / 部分归还 / 外部代还；归还、延期、取消、丢失均留痕；**借出/归还不写 `quantity_logs`、不直接改 `items.quantity`**，可用量由服务端实时计算
4. **客户端入口**：家庭协作卡新增「盘点」「借出归还」入口 + 路由 `/inventory` `/loans`；物品详情页「借出 / 归还」区块（活跃借用列表 / 发起借出 / 跳转借出详情）；物品列表「借出中」角标（列表副标题 / 价格卡 / 网格图左上，`enableLoans` 关闭即隐藏）；物品表单与详情页「计数方式」选择（`tracking_mode` 从模型 → provider → 表单/详情保存全链路贯通）
5. **提醒与开关**：复用现有本地提醒通道，新增借出到期提醒（到期前 2 天 + 到期当天，固定 id 先取消再排）；巡检汇总可勾选「借出中」；模块开关 `enable_loans` / `enable_inventory`（默认开）
6. **备份升 v3**：导出 manifest 兼容 v1 / v2 / v3；`TABLES` 由 10 张增至 **16 张**（新 6 表全进，按家庭过滤，`house_ai_config` / `users` / 凭据表仍安全排除），`schema_version=3`

> 兼容口径：新服务端 + 旧 App（≥v1.8.4）可正常读取既有功能；v3 备份需 v1.11.0+ 服务端导入，v1 / v2 备份长期兼容。**服务端与 APK 必须同时升级**：旧服务端（≤v7）配新 APK 时盘点 / 借出接口不可用。

## v1.10.0

时间字段规范化批：按国内主流 App「后端 UTC + 展示本地化 + 日历日期不换时区」实践，统一时间点语义与对外格式。涉及服务端 API 输出与备份格式（向后兼容），**服务端需与 APK 同时升级到 v1.10.0+；旧库无需数据迁移，v1.8.4+ 旧 App 仍可读取新服务端**。

此版本更新内容包括：

1. **服务端时间工具层**：新增 `timeutil.py` 统一时间入口，写库继续存 naive UTC（不改 schema、不迁移历史数据），API/备份输出统一走 ISO 8601 UTC `Z`
2. **API 时间点带 Z**：`created_at` / `updated_at` / `joined_at` / `expires_at` / `used_at` 等时间点字段输出 `2026-12-16T08:30:00.123456Z`；日历日期字段（购买/生产/过期/开封日期）保持原样，不补 Z、不做时区换算；CAS `expected_updated_at` 兼容 naive / Z / ±hh:mm 三种输入
3. **备份格式升 v2**：`schema_version=2`，新增 `time_convention` 声明，`exported_at` 改为 UTC `Z`；v1 旧备份继续可导入，时间点与日历日期往返不漂移
4. **客户端解析收口**：`parseServerTime()` 双读旧 naive 与新 Z，新增 `parseServerDate()` 处理日历日期；修正通知页在 UTC DateTime 下凌晨时段日期显示偏差；CAS 链路保持原样不受影响
5. **双时区门禁**：CI 增加 `TZ=Asia/Shanghai` 下全量 pytest，验证统计/过期/CAS/备份在 UTC 与东八区结果一致

> 兼容口径：新服务端 + 旧 App（≥v1.8.4）可正常读取；v2 备份需 v1.10.0+ 服务端导入，v1 备份长期兼容。详见 [docs/TIMEZONE_ASSESSMENT.md](docs/TIMEZONE_ASSESSMENT.md) 第 5 节。

## v1.9.12
代码结构批：四个巨石页面按职责拆分为多个分节模块，纯客户端内部结构重构，无服务端改动、无功能与界面变化，NAS 无需升级。

此版本更新内容包括：

1. **详情页分节化**：物品详情页 1673 行主文件拆为 5 个分节模块（摘要/分类/位置/数量/保存流程），主文件收至约 380 行
2. **录入表单分节化**：物品录入页 1940 行主文件拆为 4 个分节模块（视觉识别/基础字段/数量字段/提交流程），主文件收至约 500 行
3. **空间页分节化**：空间页 1625 行主文件拆为 5 个分节模块（批量操作/面包屑/空间卡/物品操作/弹窗），主文件收至约 440 行
4. **首页分节化**：首页 2190 行主文件拆为 6 个分节模块（统计横幅/搜索过滤/空状态/批量操作/滑动操作/家庭顶栏），主文件收至约 730 行

> 本版仅调整代码组织方式（同库 part + mixin 分节），方法体逐行原样搬移，行为、界面、数据零变化；对每个改动文件均有 CI 构建门禁把关。

## v1.9.11
性能快修 + 门面收尾批：优化列表高频操作与跨页统计的重复请求，纯客户端，无服务端改动，NAS 无需升级。

此版本更新内容包括：

1. **数量增减改增量更新**：+1/-1 与补货不再重新拉取整个物品列表，服务端返回的更新后条目直接替换本地对应项，列表滑动与图片卡不再整体重建；减至 0 自动移入垃圾桶的场景同步正确过滤
2. **跨家庭移动去重加载**：移动物品到其它家庭后，不再对本家庭重复加载两轮物品与空间数据，统一由切家钩子一次刷新
3. **低库存统计改读缓存**：首页/统计页的低库存件数不再逐件发请求，改读列表已批量带回的属性缓存（缓存不可用时自动回退旧逻辑）
4. **批量移动合并刷新**：批量移动/批量恢复到原位置由逐件刷新改为一次批量调用、末尾统一刷新一次
5. **详情页排版收尾**：剩余几处直写文字样式收口到 AppText 门面，视觉不变

## v1.9.10
视觉一致性 + 打磨收尾批：颜色语义与 token 化遗留收口，纯客户端，无服务端改动，NAS 无需升级。

此版本更新内容包括：

1. **家庭动态角标语义收口**：五类操作角标从裸十六进制色改为语义色（主色/警告/错误/中性），深浅两态均可辨；图标改用中性容器承托，不再用白描边白图标
2. **异常提示统一友好化**：数量调整、家庭动态、屋主转移、无家庭引导、封面旋转/裁剪、AI 识图等场景的错误提示统一走友好文案函数，英文技术串不再上屏（原文仅留调试日志）
3. **设置页图标底色统一**：关于/备份/提醒等页的淡色圆底图标改走 surfaceContainerLow 容器 + 身份色图标，不再手写透明度；头像首字母按底色明度自动切黑/白字，屋主星标改主题警告色
4. **拖拽反馈视觉统一**：属性/分类/标签管理、AI 配置、空间页共 6 处拖拽反馈去掉黑阴影与 elevation，改用浅色容器 + 1dp 描边，层级靠色阶不靠阴影
5. **排版与间距 token 收尾**：剩余裸写文字样式与间距字面量收口到 AppText / AppSpacing；新增《用户使用指南》，更新家庭共享文档与安装说明

## v1.9.9
交互正确性批：订单导入可取消、草稿离开有保护、登录失败不留脏状态、Excel 导入加解压上限（纯客户端，无服务端改动，NAS 无需升级）

此版本更新内容包括：

1. **订单截图提取可取消**：批量 AI 提取进度卡新增「取消」按钮，点后立即停止后续截图、不再发请求，并汇总「已处理 i/N 张后取消」；提取中重复点其它通道给出明确提示，不再无声无息
2. **订单草稿离开保护**：批量预览确认页的品名/数量/单价/日期/跳过任一被改动后，点返回会弹确认框，避免辛苦编辑的草稿误丢；入库成功后正常放行
3. **CSV 路径回退修正**：Excel/CSV 导入经列映射页进入确认页，入库成功后按来源精确回退到「添加」Tab，不再因少退一层停留在映射页
4. **多服务器登录失败回滚**：登录 / 注册 / 邀请码加入时，密码错或断网等失败不再留下「地址已改、档案未更新」的中间态——连接地址、凭证、档案整组回滚到操作前，避免后续请求一律 401
5. **Excel 导入解压上限**：xlsx 读取加文件大小 / 条目数 / 解压总量三重预算（50MB / 2000 条 / 200MB），超限给友好中文提示，防止恶意压缩文件占用手机内存

## v1.9.8
代码质量批：排版 token 全面收口，视觉零变化。

此版本更新内容包括：

1. **字阶门面统一**：全库业务文件不再裸写 `TextStyle(...)`，统一走 `AppText.<role>(context).copyWith(...)`；保留 11 处确需专用的样式（打印标签固定尺寸、头像动态缩放等）并加注释说明
2. **圆角 token 化**：所有标准圆角（8/12/16/999）改走 `AppRadius.sm/md/lg/pill`，共 156 处，值不变、观感不变
3. **间距 token 化**：`SizedBox` 与 `EdgeInsets` 的标准间距（4/8/12/16/24/32）改走 `AppSpacing.*`，值不变、列表节奏不变
4. **非标值保留说明**：紧凑微调间距（6/10/14）、命中区与占位尺寸（48/70/100+）等专用值保留原样，集中记录在裁决文档中

注：本版为纯代码重构，界面观感与功能均无变化。

## v1.9.7
图片清理页升级：全量列出 + 搜索筛选 + 真缩略图预览 + 点开看大图，孤儿图仅屋主可见（APK 与服务端需同时升级，无数据库迁移）

此版本更新内容包括：

1. **孤儿图片全量列出**：不再只显示前 20 条——服务端早已返回完整清单，本版把展示层的 20 条截断去掉，全部孤儿一屏可滚动浏览；顶部统计仍显示全量文件数与体积，采用懒加载列表，几百上千张也不卡
2. **文件名搜索与类型筛选**：新增搜索框（文件名模糊匹配、大小写不敏感）与「全部 / 原图 / 详情 / 缩略图」四类筛选，可叠加使用；筛选结果实时更新，一键清空恢复；统计数字不随筛选变化
3. **真缩略图 + 点开看大图**：孤儿图列表项现在显示真实缩略图而非固定图标，点任意条目进入全屏预览（可缩放），缩略图加载失败自动回退图标不阻塞列表
4. **孤儿图仅屋主可见**：新增屋主专属只读图片端点，非屋主访问返回 403；端点同时校验文件名必须在当前孤儿清单内，防止借接口探测其它图片。清理页入口与图片读取均仅屋主可用

> 注：本版包含服务端改动（1 个新端点 + 测试），NAS 需同步更新服务端代码；**无数据库迁移、无 schema 变更**。普通物品/空间图片读取保持原有登录即可读行为不变。

## v1.9.6
修复「本机未配置 AI、仅服务端配置」时「我的」页误显示「本机」（hotfix，纯客户端，无服务端改动，NAS 无需升级）

此版本更新内容包括：

1. **AI 来源显示修正**：本机未填 Key 时不再误报「本机」——有效配置判定改为「本机默认模型存在且该提供商已启用、有自填 Key」，与 AiGateway 的本机直连优先级严格一致；仅服务端配置时正确显示「家庭」
2. **家庭代理 modelId 修正**：本机无 Key 时，识图 / 聊天 / 订单导入 / 表单识图改用家庭配置的 modelId 走 `/api/ai/proxy`，不再误用本机 seed 模型的 ID 去匹配家庭配置

## v1.9.5
识图编辑改造 + 家庭 AI 打通 + 关于页美化（纯客户端，无服务端改动，NAS 无需升级）

此版本更新内容包括：

1. **识图录入编辑合并**：裁剪 / 旋转 90° / 移除图片合并为右下单一「编辑」入口（与详情页封面一致）；编辑只更新预览，满意后手动点「识别」才发请求，可连续裁转、不再每次编辑都重复计费
2. **家庭公用 AI 真正可用于识图与聊天**：本机未配 AI 时，AI 识图 / AI 聊天 / 订单导入 / 表单内识图自动走服务端家庭代理，Key 仅存服务端不下发；本机优先、家庭回退，两者都配时本机直连不受影响
3. **AI 状态显示来源**：录入卡片与「我的」页 AI 设置显示当前生效来源——「本机」/「家庭」/「未配置」，一眼看清用的是哪套配置；切换家庭后即时刷新
4. **关于应用页美化**：说明文案按当前实际功能重写（多服务器、家庭动态、家庭公用 AI 等），三段分层排版，图标统一淡色圆底，分享文案同步更新
5. **恢复「检查更新」**：仓库已公开，关于页恢复检查更新入口与启动自动检查；发现新版显示红点并写入应用内通知，只提示不下载、引导前往 Release 页

## v1.9.4
真机反馈第四批：间距统一、头像同步、模型清理、多服务器地址与识图裁剪（纯客户端，无服务端改动）

此版本更新内容包括：

1. **家庭动态筛选间距**：三行筛选 chip 间距与首页分类行统一（8dp），不再拥挤
2. **当前家庭卡头像同步**：更换头像后家庭管理页「当前家庭」卡与列表卡头像同图（此前当前家庭卡吃旧缓存）
3. **识图提示说明优化**：已配置家庭公用 AI 但识图页提示「未配置」的问题——提示分三态说明识图使用本机 AI 设置、家庭公用 AI 不用于识图，不再误导
4. **详情页封面编辑合并**：封面四角标合并为右下单一「编辑」入口，点开菜单可更换/裁剪/旋转/删除
5. **默认模型可清空**：AI 设置页默认聊天/识图模型下拉增加「未配置」选项，可随时清除默认
6. **左滑按钮等高**：物品列表左滑操作按钮与卡片本体等高（此前比卡片高 12dp）
7. **小节标题统一基准**：全库设置类页面小节标题统一为共享组件，上下间距对称（此前上 4 / 下 12）
8. **AI 设置页作用域区分**：拆「家庭公用 AI」「本机 AI」两小节 + 徽章 + 色彩锚点，一眼分清哪些全家共享、哪些仅本机
9. **内置过时模型清理**：移除 9 个已下线/过时的内置模型（AIHubMix 4、商汤 3、智谱 2），老设备升级自动清理，自建模型不受影响
10. **多服务器地址管理**：可保存多个服务器地址（内网/公网）并命名，下拉快速切换，各地址的登录凭证独立保存互不串号
11. **识图图片可裁剪**：识图录入页与添加物品表单封面均可自由比例裁剪，突出主要物品

## v1.9.3
真机反馈集中修复与全面美化：动态页筛选、设置导入、头像统一、裁剪与封面编辑（纯客户端，无服务端改动）

此版本更新内容包括：

1. **家庭动态筛选区修正**：筛选区不再整体居中偏移（左缘与时间线齐平）；成员/行为/时间三行筛选改单行横滑，「近 30 天」不再折行；去掉「行为」「时间」小节字样，观感更简洁
2. **设置导入修复（重要）**：「恢复设置」导入 JSON 后大模型 API 配置立即生效——此前只写存储不刷新内存，界面看不到，且之后在 AI 页任何保存会把刚导入的 Key 覆盖抹掉；导入完成提示「已恢复 N 个 AI 提供商 · M 个模型」，可核对
3. **头像三页统一**：无图时我的页/成员管理/家庭管理页头像统一为「大写首字母 + 同配色」（此前一处人形图标、一处大写 S、一处小写 s 且颜色不同）；上传头像后家庭管理页成员头像即时更新（此前显示旧缓存）
4. **裁剪头像页顶栏修复**：对勾/叉号不再顶进状态栏与时钟电量重叠（Android 15+ 全面屏适配）
5. **详情页封面可裁剪**：封面新增「裁剪」角标（与旋转对称），自由比例矩形选区拖动缩放，突出主要物品；裁剪结果重新上传，另一设备可见
6. **AI 设置页美化**：输入框统一圆角填充风格，模型列表格式说明不再被截断，Base URL 与接口路径合并一行，卡头图标圆底 + 描边徽章
7. **提醒设置页美化**：阈值档位与步进器分行排布，卡片图标统一淡色圆底，备份提醒卡收敛为单行信息 + 规整下拉
8. **备份与恢复页美化**：图标统一淡色圆底，顶部提示卡收敛为单条入口，本机设置卡两按钮等宽排布
9. **确认**：本版不含服务端改动，无需升级 NAS

## v1.9.2
动态感知 + 家庭 AI 整包带入 + 头像统一联动 + 设置类页面美化（纯客户端，无服务端改动）

此版本更新内容包括：

1. **家庭动态红点与感知**：「我的」页家庭动态入口在有他人新动态时显示小红点（看过即清）；动态页新增按成员筛选；每日巡检汇总新增可选「家庭动态」段（默认关闭，提醒设置内开启）
2. **家庭 AI 一键从本地同步**：家庭公用 AI 卡新增「从本地 AI 同步」——把本机已配置的多个 AI 提供商（多选，默认全选）连同 Key、模型列表、默认聊天/识图模型整包带入家庭配置，家人共用；保存时不再误清其它提供商
3. **头像四页统一联动**：配色改按用户 id（改名不换色）、动态页署名取名更稳、成员/转屋主弹窗头像补齐、「我的」页头像接入服务端（服务端头像 > 本地 > 默认人形），换头像/移除全端即时同步
4. **头像上传微信式裁剪**：拍照/相册选图后先进入 1:1 圆形遮罩裁剪页（可拖动缩放），确认才上传；取消不改动头像
5. **详情页封面可旋转**：已上传封面的详情页新增「旋转 90°」角标（此前只有录入表单页能转），字节级旋转重新上传、另一设备可见
6. **筛选条收敛**：首页/统计/家庭动态/打印中心共用筛选胶囊从 36dp 收敛到 32dp（对齐 Material 3），触摸命中区保持 48dp
7. **家庭动态时间线美化**：动态条目带行为彩色角标（添加绿/编辑蓝/移动橙/删除红）、目标名加粗、时刻右置、条目细分割线；相邻同操作自动合并显示「共 N 次」；时间维度扩为 全部/今天/昨天/近 3 天/近 7 天/近 30 天
8. **管理页与设置页观感**：属性管理页选项过多的属性卡不再撑高（显示前 3 项 +「等多项」，完整选项编辑弹窗可查）；系统设置页新增连接状态指示、信息两行式、服务器地址等宽显示 + 点击复制；我的页与系统设置页图标统一淡色圆底
9. **确认**：本版不含服务端改动，无需升级 NAS

## v1.9.1
协作补齐：成员自助退出 / 屋主转移 / 家庭昵称 + 动态头像署名 + EXIF 可选保留。**本版含服务端新端点，APK 与 NAS 必须同时升级**（无数据库迁移、无新备份；旧 v7 数据原样保留）。

此版本更新内容包括：

1. **成员自助退出家庭**：非屋主在成员页点自己即可「退出此家庭」（危险确认）；退出后若你还有其他家庭会自动切到下一个，没有家庭才显示空态引导；退出后本家庭立即失去访问权（需重新邀请）
2. **屋主转移（密码二次确认）**：屋主可把屋主身份转给家庭内其他成员，须输入本人登录密码二次确认防误触；转移后新屋主获得管理入口、原屋主降为成员，**双方都需重新登录**（含操作者本人）
3. **家庭内昵称自助修改**：成员可给自己改家庭昵称（如「妈妈」），改后立即在成员页与家庭动态署名生效；他人昵称仍仅屋主可改；改名不会让你掉线
4. **家庭动态显示真实头像**：动态 tile 的署名头像改用成员真实头像（此前一律首字母）；成员已退出时历史动态回退首字母不影响查看
5. **头像跨设备同步提示**：从旧版升级后若本机有头像但服务端还没有，进入「我的」页会提示一次是否上传（不静默上传），确认后其它设备即可看到
6. **照片拍摄信息可选保留（EXIF）**：「系统设置」新增开关，默认关闭；开启后上传的图片原图不再自动剥离拍摄信息（详情图与缩略图仍剥离）。注意：当前 App 上传前会压缩图片，真机上原图一般已无拍摄信息；该开关主要面向不经压缩的上传场景
7. **确认**：本版含服务端新端点但无数据库迁移，请按 `docs/DEPLOY.md` 升级 NAS（`sh deploy.sh upgrade`）后再更新 APK；旧 App 配新服务端可用，新 App 配旧服务端时退出/转移会提示先升级服务端

## v1.9.0
大版本：家庭公用 AI 配置（代理式）+ 头像服务端化 + 两项服务端加固。**本版含服务端改动，APK 与 NAS 必须同时升级**（升级前数据库自动备份 `tidy.db.pre-v7-*.bak`，保留最近 3 份）。

此版本更新内容包括：

1. **家庭公用 AI（Key 不上设备）**：屋主在「我的 → AI 设置 → 家庭公用 AI」填一次接口地址/Key/模型，家人清空本地 Key 后 AI 识图、聊天、订单导入照常可用；Key 只存服务端、永不下发，成员看不到地址与 Key。优先级：**本地自填 Key > 家庭公用 > 内置 Key**；屋主可「测试连接」，Key 输入框已配置时留空即不修改
2. **头像跨设备同步**：换头像后自动上传服务端，成员管理页、家庭管理头像堆叠等处其它设备可见；换头像/移除即时同步，无图仍回退首字头像；离线时保留本机头像、联网后再换即同步
3. **跨家庭转移不再 500**：目标家庭存在相同短码的空间/物品转移时自动解绑冲突短码（可重新绑码），不再报服务器错误；转移成功提示会显示有多少短码被重置
4. **导入 zip 安全加固**：导入包单文件解压上限 100MB、总量 400MB、条目数 2000，超限给出明确中文提示，防止特大压缩包耗尽 NAS 资源
5. **体验小修**：空间编辑「放弃修改」改为红色危险确认并说明不可恢复；打印中心渲染失败的标签不再计入「已生成」；家庭加载失败显示友好文案而非异常堆栈；层级页点末级空间卡可直接进编辑页、左侧留白收紧；跨家庭转移提示重置数量
6. **确认**：本版含服务端 v7 迁移，请按 `docs/DEPLOY.md` 先升级 NAS（`sh deploy.sh upgrade`）再更新 APK；旧 App 配新服务端可用，新 App 配旧服务端时头像/家庭 AI 自动降级为本地行为

## v1.8.4
真机反馈第三批快修：家庭顺序固定 + 动态时间/筛选 + 界面细节（纯客户端，无服务端改动）

此版本更新内容包括：

1. **家庭顺序不再随选中漂移**：家庭列表固定为创建顺序（当前家庭不再自动置顶），新增长按拖动调整顺序（仅本设备生效，杀进程保留）；首页/统计页小房子菜单同步同一顺序，切换家庭只高亮不乱序
2. **家庭动态时间修正**：23 点的操作显示 23 点（此前差 8 小时显示 15 点）；动态按「今日/昨日/日期」分节；新增行为筛选（添加/编辑/移动/删除）与日期筛选（今天/近 7 天）；成员页「加入于/邀请有效期」同步修正
3. **±1 反馈**：滑动「+1/-1」后新增轻触感 +「数量 2 → 3」提示条，失败也会提示原因；「移至回收站」「扔掉物品」确认框改为红色主按钮（与滑动「扔掉」按钮同色），读屏提示「可在回收站找回」
4. **价格贴右**：价格模式卡片价格不再挤压标题，固定贴右缘显示（首页+空间页同时生效）
5. **空间页滑动按钮与首页统一**：按钮底色对齐；查看角色在空间页不再滑出写操作按钮
6. **一层空间也能传封面照片**：「箱子 1」等一层空间编辑页开放「封面图片」入口（此前只有二层容器可传）
7. **筛选 chip 高度统一**：首页与统计页筛选胶囊统一为 36dp（此前首页被容器压到 32dp、统计页 40dp，两页观感割裂），触摸命中区保持 48dp
8. **提醒设置副标题**：改为「过期提醒 · 巡检汇总 · 备份提醒」，与页内实际功能对应
9. **确认**：本版不含服务端改动，无需升级 NAS

## v1.8.3
真机反馈快修批：网格价格溢出 + 动态独立页 + 图片方向（纯客户端，无服务端改动）

此版本更新内容包括：

1. **网格卡价格不再溢出**：总价（如 ¥200.00）画到卡片外的 bug 修复——卡内图片区改为弹性高度，价格多一行时图片自动缩一行高
2. **家庭动态独立页**：「我的」→ 家庭动态打开后只有动态内容（含一键撤销），不再混成员和邀请；成员管理页只剩「成员 / 邀请」两个选项卡
3. **封面图片方向调整**：封面预览区新增「旋转 90°」按钮（服务器图与本地新选图都支持）；新拍/新选图自动应用拍摄方向（EXIF 校正），竖照不再横置
4. **扫码查不到 → AI 识图直达**：未查到提示卡新增「AI 识图录入」快捷按钮，一键进入拍照识别
5. **邀请码删除自检**：点删除后若记录仍存在（服务端过旧未执行物理删除），明确提示「请将 NAS 升级到 v1.8.1 及以上」，不再默默无反应
6. **确认对话框观感**：删除/退出等二次确认框正文与按钮字号提升、最小宽度对齐 Material 3 默认，解决「字小框小」
7. **层级页操作钮统一**：空间卡片的「移动 / 转移家庭」按钮改为浅圆底样式，与全局风格一致
8. **确认**：本版不含服务端改动，无需升级 NAS（但邀请码物理删除需 NAS ≥ v1.8.1）

## v1.8.2
打磨批：体验细节 + 无障碍 + 视觉收口（纯客户端，无服务端改动）

此版本更新内容包括：

1. **报错更友好**：列表加载失败不再显示"Exception: ..."技术原文，统一归类为"网络连接失败/连接超时/加载失败"等友好文案（购物清单、分类、断舍离、低库存、统计、物品编辑等页面）
2. **层级页移动弹窗**：空间很多时可滚动、不再撑爆屏幕，最后一项不再被底部遮挡
3. **空间编辑**：空名称保存改为输入框内红字提示（不再只弹提示条）；选择图片来源弹窗补"取消"按钮
4. **购物清单勾选**：点按后勾选框立即打勾（入库失败自动回退），不再"点了没反应"
5. **读屏优化**：空间层级卡、标签预览、两个下拉选择器、扫码模式切换补齐读屏语义；库存剩 1 时的"减少数量"滑动钮读屏正确念出"移入回收站"
6. **触摸区域**：打印中心打印按钮/纸张选择、空间编辑保存按钮触摸区域加大到 48dp
7. **危险确认统一**：删除标签/分类/属性/模型/邀请记录、清理孤儿图片、退出登录等 10 处确认框统一为同一套样式（取消在左默认聚焦、危险操作红色主按钮 + "无法撤销"读屏提示）
8. **视觉收口**：成员页邀请码字重/字号回归规范；打印按钮与标签页统一为实心主按钮；拖拽反馈改降饱和变灰（不再半透明穿透）；预览白纸加淡边框；选择器补淡底色；全部派生色标注或归一
9. **启动失败页**：不再直出异常原文，改为友好提示
10. **确认**：本版不含服务端改动，无需升级 NAS

## v1.8.1
验收点检批：安全修复 + 真机反馈 6 项 UI 打磨（无数据库迁移，服务端升级即生效）

1. **安全修复**：修复导出功能在"屋主名下无图片"时会把服务器上全部图片打包进导出包的越权缺陷（现导出范围严格限于自己家庭）；扫码打开空间标签补家庭归属校验，防跨家庭同码串台
2. **邀请码管理**：已撤销/已加入/已过期的邀请记录现在可以删除了（成员页「邀请」Tab 的「删除」按钮，二次确认）；有效邀请码仍只能撤销不能删，防误删
3. **限速更公平**：凭码加入成功后清除此前输错码的失败计数、并发抢码失败也计入尝试次数——与注册路径同一套规则，不会因一次成功或竞态被误锁
4. **首页价格不再溢出**：数量为 1 的物品卡不再重复显示"单价 × 1件"和大号总价两行相同内容；长价格自动缩放适配卡片宽度
5. **我的页拆分**：「成员与家庭动态」拆成「成员管理」和「家庭动态」两张入口卡，各自直达对应页面
6. **每日巡检可挑内容**：汇总通知拆出「过期到期 / 保修将至 / 库存待购」三个独立开关（时间仍共用一个），关掉低库存还能省流量
7. **饼图占比看得清**：占比标签移到扇区外侧（卡片底色上显示），不再有深色扇区上黑字看不清的问题
8. **详情页对齐**：备注行补「备注」标签、品牌/颜色等属性行去掉等宽字体，全部统一为「标签加粗弱化 + 值紧随」的同一套结构
9. **其它**：跨家庭转移后原家庭列表不再被错误清空；转移成功但视图切换失败时不再误报"转移失败"（防重复转移重试）；筛选 chip 触摸区域加大到 48dp；连接页「初始化」入口增加说明卡片
10. **帮助文档修正**：撤销说明更正为"撤销动作不可再撤销"；各文档明确「服务端与 APK 必须同时升级」强前置

## v1.8.0
家庭共享协作：成员邀请 + 视图/编辑权限（v6）

此版本更新内容包括：

1. **邀请家人加入**：屋主在「我的 → 成员与家庭动态」生成 4 位邀请码 + 二维码（默认 72 小时有效、单次使用；查看角色可开"多次使用"最多 5 人）；家人扫码或手输码即可加入，支持未登录"邀请即注册"与已登录凭码加入两条路径
2. **三级角色**：屋主（全部权限）/ 成员（可录入编辑）/ 查看（只读浏览）——界面按角色自动显隐录入、左滑动作、打印中心、分类标签属性管理、导出导入等写入口；服务端二次裁决，改权限立刻生效
3. **成员管理**：屋主可改成员角色与昵称、移除成员；角色变更/移除后对方旧登录立即失效（需重新登录），防越权
4. **家庭动态留痕**：谁在什么时候加了/改了/删了/移了什么，全部记录（保留 90 天、每家庭上限 2000 条，约 1~2 MB 服务器空间）；支持游标分页看更早记录
5. **一键撤销**：删除→恢复、移动→移回、编辑→回写旧值；物品已被他人再次修改时会提示"已被他人修改"，防误覆盖；撤销本身也留痕
6. **空态引导**：登录后没有家庭时不再凭空自动建家，改为「扫邀请码加入 / 输入邀请码加入 / 创建我的家庭」三按钮引导
7. **加入安全**：邀请码 4 位 Crockford Base32；同一网络连错 5 次锁定 5 分钟；`tidy://join?c=` 二维码扫码识别
8. **Profile 身份显示**：我的页顶部显示昵称 + 所属家庭 + 角色；家庭管理页显示"N 位成员 · 我是屋主"与成员首字头像堆叠
9. **购物清单仍仅本机**：清单数据存各自手机、不与家庭成员共享，页面已加标注说明
10. **帮助文档**：新增 docs/FAMILY_SHARING.md 使用指南（角色说明/加入步骤/动态撤销/FAQ）
11. **服务端升级**：数据库 v6 迁移自动执行（升级前自动备份）；`sh deploy.sh upgrade` 升级服务端后生效，APK 与服务端需同时升级

## v1.7.26
欠账清理批：空间树行为完整性 + 购物清单可恢复 + 保修提醒（第六轮点检二轮）

此版本更新内容包括：

1. 空间层级页：进入默认展开首层；父空间拖向自身后代被拒绝（防成环）；新增「移动」按钮作为拖拽的读屏/键盘等价入口；移动成功带「撤销」一键回到原位置
2. 空间编辑页：保存加成功/失败提示、异常不再直出；有未保存修改时返回弹「放弃修改？」确认
3. 购物清单：「只记不入库」勾选后可撤销，底部新增「查看/恢复已勾选（N）」入口，切换模式前二次确认——勾选条目不再永久隐藏找不回
4. 保修到期提醒：按购买日期+保修月数自动算到期日，并入每日巡检汇总（「保修将至 N 件」），无需服务器改动
5. 打印与标签：降级 UUID 深链字号与对比度提升；打印预览浅色下加淡边框（不影响打印像素）；纸张行窄屏自动换行
6. 细节打磨：层级页圆角回归全局主题、展开箭头命中区补到 48dp、错误分支补标题栏；断舍离筛选 chip 收口到统一色板

## v1.7.25
点检修复批：短码归属安全 + 打印中心 + 空态与无障碍（第六轮点检 · 最小可发版集合）

此版本更新内容包括：

1. 扫码短码归属校验：扫到短码时比对命中对象的家庭与当前家庭，不一致拒绝打开物品详情 / 拒绝移库，防止跨家庭串号
2. 绑码失败不再静默：单张标签页与打印中心发码失败时明确提示「已用可扫的深链标签替代，可在详情页重新生成」，并打印日志便于排查
   （如仍看不到 4 位短码，请在服务器执行 `sh deploy.sh upgrade` 升级服务端镜像——APK 更新不会自动升级服务端）
3. 打印中心「暂无标签」占位去掉深色模式白块，改走主题色；分组标题字重收口到统一字阶
4. 打印取消即停：点取消后不再继续生成 PDF，并汇总「已生成 X 张后取消」；成功时汇总未生成短码的张数
5. 共享空态卡片底色修正：浅色下与页面同色的问题修复，一次覆盖 14 个页面
6. AI 提供商详情「暂无模型」空态卡片居中
7. 空间层级页反馈修复：跨家庭转移失败改友好文案、拖拽移动加成功/失败提示与异常捕获；展开按钮补读屏语义
8. 打印中心 / 空间层级 / 空间编辑 / 二维码标签四页补无障碍语义（读屏可识别打印、子树选择、纸张、展开、图标选择器）

## v1.7.24
UI 细节体验批：搜索框居中 + 网格头图 + 摘要区对齐（真机反馈 5 项）

此版本更新内容包括：

1. 首页搜索框提示文字居中修复：收紧图标区默认约束、图标与文字行等高，hint/输入文字/清除按钮垂直居中
2. 大图标网格视图改为全宽 4:3 头图式（对齐主流做法）：图片撑满卡片宽度、cover 裁切、上圆角；无图用分类图标区块兜底，不再两侧大片留白
3. 物品详情页摘要胶囊减重：位置/分类/标签胶囊底色调浅，与首页筛选 chip 视觉口径统一，保留分层语义
4. 详情页摘要区图标对齐：位置/分类/标签/备注/属性各行图标与文字分别成列，不再参差
5. 卡片无过期日期时不再显示「—」占位横线，卡片尾部更干净（设了过期的物品照常显示状态）

## v1.7.23
UI 体验修复批：滑动手感 + 首页空间 + 细节收口（真机反馈 11 项）

此版本更新内容包括：

1. 物品卡滑动修复：压缩动画改为作用于整卡（含白底），滑动按钮真正露出、不再被白底遮挡或「变宽」
2. 空间卡滑动修复：拖拽排序列表 key 错位导致的滑动时文字消失；动作按钮高度与卡片对齐不再上下溢出；按钮圆角成对（首按钮左圆、末按钮右圆）
3. 滑动动作色板：中性动作（-1/复制/拆分）底色由 surfaceContainerLow 提一档到 surfaceContainerHighest，不再与页面背景撞色
4. 筛选 chip 统一修复：高度锁死 32（首页曾虚撑到 36 与统计页不一致）；修复有界宽度下撑满整行的问题（打印中心筛选曾竖排成一列）
5. 打印中心加「范围 / 标签类型」组标题，筛选层次更清晰
6. 首页搜索框收矮（52→44dp 标准高度）
7. 详情页名称下方空白修复（名称单行时不再固定占 3 行高，长名仍支持最多 3 行）
8. 网格卡图片随卡宽 80% 自适应（上限 120），大卡两侧不再空出 ~32dp
9. 单张标签页按钮文案精简为「分享 / 保存」不再换行
10. 备份指引高级节新增 backup.sh 脚本用法（上传 / 首跑验证 / 群晖任务计划与飞牛 crontab 定时 / 14 份轮转说明）
11. 首页头部滚动优化：统计卡与购物清单随内容滚走，搜索框与筛选 chips 常驻钉住，物品可视区扩大约 1 倍

## v1.7.22
扫码组合拳：标签短码体系 + 打印中心 + 扫码移库

此版本更新内容包括：

1. 标签短码体系：每个空间/物品可绑定 4 位短码（Crockford Base32，去 0/O/1/I/L/U 易混字符），二维码统一为 tidy://bind/{短码}，标签底部印人可读短码；同家庭唯一、跨家庭隔离，扫码解析新接口 resolve-code 未绑定返回空类型由扫码页统一提示
2. 标签打印中心：空间层级页与首页多选菜单新增入口，支持按范围（全家庭/空间子树/多选）×标签类型（空间/物品/全部）筛选打印；纸张四档（A4/60×50/50×30/自定义）自动排版分页；空白标签打印时服务端自动发码绑定
3. 标签版式重排：删除品牌头，名称上移到二维码上方；副标题补齐信息——物品显示「家庭名 · 完整位置路径」，空间显示「家庭名 · 父链」；footer 拼打印日期；未绑定对象打开单张标签页时自动绑定短码（失败降级 UUID 深链）
4. 扫码页新增「扫标签」模式：与商品查价模式切换；扫到短码按模式分派——查价模式直接跳转对应空间/物品，移库模式解析物品后选位置转移（空间标签提示请到层级页）
5. 服务端：spaces/items 新增 short_code 列与 (house_id, short_code) 联合唯一索引（schema v5，旧库自动迁移）；新增 bind-code / resolve-code 接口与 4 个短码测试用例

## v1.7.21
空间/物品跨家庭转移 + 备份指引重构 + 详情页摘要上移

此版本更新内容包括：

1. 空间/物品跨家庭转移：位置选择弹层支持切换家庭并跨家庭转移物品（底部确认条防误触）；空间层级页每个空间新增「移到其他家庭」入口，整棵子树与其中物品一并转移；首页多选模式新增「移到其他家庭」批量转移（回收站物品自动跳过）
2. 服务端加固：全量编辑不允许把物品挪到其他家庭的空间（跨家庭只走移动通道）；新增空间跨家庭转移接口，特殊空间（待整理/垃圾桶/回收站）不可转移
3. 备份指引页重构：顶部新增「备份什么/怎么备/怎么恢复」三问速览；高级命令按群晖 DSM / 飞牛 OS 分开列出各自路径；补充项目自带备份脚本说明；轮转口径对齐 14 份
4. 物品详情页：摘要区上移显示标签、备注、扩展属性（有内容才显示，扩展属性最多 4 行）；封面放大到 128×192（1:1.5 标准书封比例），图源清晰度档位不变
5. 提醒设置入口从「物品管理」卡迁入「通用设置」卡（扫码设置之后）

## v1.7.20
物品详情页修复批 P1-P9：详情页观感与联动 + 备份页重构 + 扫码设置整合

此版本更新内容包括：

1. 物品详情页：头部「位置/分类」摘要与标题左对齐、间距收紧；分类摘要展示二级分类（有则「一级 / 二级」，无则省略）
2. 封面角标：更换/删除按钮改为 24dp 半透明黑纱底小图标，印在图片内部不再悬出遮挡画面；删除封面增加二次确认弹层
3. 数量与价格：填写单价与数量后总价实时联动计算（此前要保存后才显示正确总价）
4. 首页分类/标签圆框高度再收小（36→32dp，只收竖直方向；统计页维度圆框同步统一）
5. 备份页重构：改名「备份与恢复」，页内分「服务器数据 / 物品数据 / 本机设置」三块；删除「含图片 ZIP 备份/恢复」入口（服务端能力保留，推荐服务器备份）；备份提醒卡迁入「提醒设置」页；本机设置卡标题加图标与分割号，副标题明示扫码配置含商品/图书两类
6. 扫码设置：商品扫码「选择服务商」与「服务商信息」合并一卡；图书卡标题改「图书数据源配置」，说明文案精简；图书测试对齐商品连通性测试形式（ISBN 输入框预填样书号 + 彩色结果横幅，可换成自己的书号验证数据源覆盖）

## v1.7.19
我的页重构 + 搜索升级 + 部署加固

此版本更新内容包括：

1. 我的页：「数据管理」改名「通用设置」；「服务器设置」升级为「系统设置」——不再显示已配置徽章，省流量模式与图片清理收编进页内「通用」区块，「我的」页不再重复入口
2. 扫码设置：入口说明追加图书数据源；页内分「商品扫码 / 图书扫码」两大块，查书服务卡简化为「数据源配置」
3. 关于页：移除「检查更新」（服务器私有环境下该功能永远无法联网检查），启动时也不再弹更新通知
4. 首页搜索升级：搜索结果新增空间分组（显示层级路径，点击直达空间页）；新增搜索历史（最近 10 条，聚焦时下拉展示、一键清空）
5. 部署文档工具化：新增 backup.sh 一键备份（14 份轮转）与 deploy.sh 运维脚本（status/logs/restart/upgrade），compose 加健康自检，DEPLOY.md 增加离线兜底与 AI 部署助手章节

## v1.7.18
真机修正批 P1-P8：首页/统计页观感统一 + 服务器登录闭环修复 + CSV 家庭多选

此版本更新内容包括：

1. 首页搜索框：点击后出现内外两圈边框的问题根治（主题聚焦描边漏关）；分类/标签筛选行外框再收窄一档
2. 首页统计卡高度 88→72dp，与购物清单入口卡完全等高
3. 统计页：物品总数等 6 指标卡、等待估值/库存不足/近30天消耗四类方块统一为 72dp；饼图上方「按分类/按房间/按标签」切换去掉对钩，样式与首页筛选 chips 完全一致
4. 服务器设置：地址完整显示不再截断，点击可复制；退出登录后出现「重新登录」按钮（原来只能靠触发同步被动跳登录）
5. 登录闭环修复：登录过期/退出后重新登录成功不再卡在登录页——现在自动回到软件内且数据全部重载
6. CSV 导出：可勾选多个家庭合并导出（新增「家庭」列标明归属）；导入含多个家庭的 CSV 文件时明确提示「将全部导入当前家庭，归属不保留」（JSON/ZIP 本就是全量含所有家庭，行为不变）

## v1.7.17
真机 UI 修正批：搜索框/详情页/订单导入/统计卡/备份页 五组真机反馈修正

此版本更新内容包括：

1. 首页搜索框：底纹溢出搜索框圆角的问题根治；分类/标签筛选 chips 更紧凑（高度与间距收紧）
2. 物品详情页：名称最多三行完整显示不再截断；封面图加高（96→124）；分类与位置信息各占一行，与标题左对齐更清晰
3. 订单导入：截图提取与文件导入通道卡的说明小字不再截断（单行→两行）
4. 首页统计卡整体压低（96→88dp），过期/临期两卡与购物清单入口观感更统一
5. 备份与迁移页：「本地设置」改名「本机设置备份与恢复」并前移；备份提醒说明更明确——提醒针对全量数据（家庭/空间/物品的 JSON 或含图 ZIP 导出计入，CSV 不算），本机设置不纳入提醒

## v1.7.16
快修批：新页观感修正 / 工程 P1 四连修 / 空态与交互打磨

此版本更新内容包括：

1. 订单导入三页观感修正：浅色模式下列映射/预览/导入页卡片与页面底色无层级的问题修正；文件解析、入库失败等报错改为友好提示（不再显示原始异常文字）
2. 断舍离助手两处修正：「移入回收站」不再标记为危险操作（可恢复的软删除）；「使用次数」属性启用但物品没记录次数时不再按 0 次误判，改为不进入候选清单（避免常用老物件被误伤）
3. 发版流程加固：debug 构建无法误发版；资产先落地再更新说明，不再出现「有文案无安装包」的半成品
4. 空状态全面升级：全局空态页图标更大、层级更清晰、按钮更醒目，覆盖 14 个页面
5. 订单导入体验补全：入库成功弹窗可直接「查看清单」，入库失败可一键重试；ZIP 风险弹窗主次对调（推荐 JSON 升为主按钮）；更新检查请求头显式声明应用标识

## v1.7.15
订单导入批：截图 AI 提取 / CSV·Excel 列映射 / 批量预览确认（全通用，零平台预设）

此版本更新内容包括：

1. 订单导入：添加页新增入口卡（第五张，与 AI 识图/AI 聊天/扫码/手动同列），支持从订单截图或导出文件批量生成物品草稿，确认后才入库
2. 截图 AI 提取：多选订单截图逐张识别（进度条逐张显示），AI 读出品名/数量/价格/日期生成草稿，单张失败不中断整批
3. CSV/Excel 列映射：任意来源导出文件，列头+示例值展示后手动指定映射（品名/数量/单价/购买日期），映射按列头组合记忆，同格式下次自动映射零操作
4. 批量预览确认页：成功/缺字段/跳过三态行，行内可编辑补全，缺字段行不进确认总数（补全才入库），同空间同名查重提示，确认后单事务导入
5. 添加页一屏收紧：边距/图标块/卡距/标题留白四处收紧，五卡一屏全见无需滚动，扫码卡描述精简单行

## v1.7.14
生活场景批：购物清单 / 断舍离 / 每日巡检 / 更新检查 / 备份归并（纯客户端更新）

此版本更新内容包括：

1. 购物清单：首页新增入口卡（带待购数角标），按分类分组勾买，勾买即入库补货，也支持「只记不入库」双模式，手动添加一气呵成
2. 断舍离助手：统计页新增入口，双阈值筛选（购买超一年且使用次数 ≤2），三态处置（留着/犹豫/断舍），断舍软删进回收站可恢复，附释放价值统计
3. 每日巡检汇总推送：提醒设置页新增开关（默认关）与时间设置（默认 08:00），每天一条过期/低库存概括通知，计数以 App 内实时数据为准
4. 应用内更新检查：启动自动检查（24h 缓存节流）+ 有新版本时通知中心提示，「关于」页新增手动检查入口
5. 设置归并：「备份设置」与「导入导出」合并为「备份与迁移」页（备份提醒分组一并迁入），「服务器设置」独立成页并瘦身，我的页入口改名防混淆

## v1.7.13
详情页视觉降噪 + 列表滑动打磨（纯客户端更新）

此版本更新内容包括：

1. 全局输入框降噪：全库表单统一「浅灰填色底 + 无描边」，聚焦/报错才显示细边——详情页、录入页、设置页一次变干净，深浅色自动适配
2. 字段标签弱化：物品编辑相关字段的骑线浮动标签改为框内提示文字，辅助说明移到框下小字（物品名称 / 数量 / 单位 / 单价 / 总价 / 备注 / 阈值等）
3. 列表左滑收窄：滑动操作区宽度占比 0.4 → 0.32（每钮约 69px，仍高于 48dp 命中标准），长品名不再被挤压成两三字一行的细条
4. 列表卡品名截断：常规卡与价格卡品名最多两行、超出省略号——左滑打开时不再折成细面条或一行切尽
5. 详情页名片头部升级：物品名称改为无框大字点击即编辑，位置/分类摘要改为两枚弱化胶囊 chip

## v1.7.12
物品表单体验重构 + UI 二/三轮打磨（纯客户端更新）

此版本更新内容包括：

1. 物品详情页重构：头部改为「物品名片」（封面角标圆钮替代裸文字链接），大卡拆分为归属 / 数量与价格 / 补充三张分组卡，数量与价格进页一屏可见
2. 详情页分类收进弹层：表单只留一行分类入口，点开弹层选一级/二级分类（录入页分类 chips 保持不变——录入是高频主动选择）
3. 空态统一：新增共享空态组件并收口 10 个页面，图标对比度与视觉规格全库一致
4. 字重收敛：全库 56 处手写加粗（w700/bold）统一为设计规范的 w600，强调层级一致
5. 无障碍：通知行补语义标签（未读状态读屏可感知）；首页统计数值适配系统字号缩放并量化到字阶；首页「-1」滑块在数量为 1 时语义如实播报「移至回收站」
6. 通知页打磨：未读底色改语义色并加圆角；「全部清除」命中区提升到 48dp
7. 扫码页新增主题色取景框角标，扫码区域一眼可辨
8. 查重弹窗「查看已有」获默认焦点，键盘/遥控直接确认
9. AI 识别完成反馈带品名摘要（「识别完成：XX」）
10. 保修状态「未过保」不再使用强调色（强调色只留给已过保警示）
11. 细节回正：家庭管理卡多余阴影移除、AI 提供商禁用态文字色回正、启动加载页间距 token 化

## v1.7.11
第三/四轮点检修复：发版工程加固 + 导入审计 + 界面一轮打磨（纯客户端更新）

此版本更新内容包括：

1. 发版工程加固：统一发版脚本修复「假绿」——资产缺失、构建失败、说明不一致时现在会明确报错退出；网络请求自动重试；构建只认本次触发；发版成功后自动回写版本台账
2. 导入安全：导入备份中的创建/修改人字段不再信任文件内容，统一归属当前操作用户；导入失败时异常详情只记服务端日志，不再回传客户端
3. 数量流水修正：物品清零回收时「变更前数量」改为实时读库，并发操作下流水不再记录错值
4. 浅色主屏层级修复：录入页入口卡与首页搜索框底色恢复卡片层级，不再与页面同色「隐形」
5. 删除防误触：总价值页「-1」在数量为 1 时先弹确认（与首页一致），不再静默移入回收站
6. 关于页深色 Logo：新增深底版品牌图，深色模式不再露出刺眼米色方块
7. 饼图文字对比度：扇区标签深字改纯黑（粉扇区对比度提升至达标），副图标签字号提一档
8. AI 识图解析失败弹窗友好化：不再直出原始异常与响应，提供「重试识别 / 手动录入」出口
9. 异常文案全量收敛：13 处用户可见的原始错误串改为可操作指引，技术细节转入调试日志
10. 确认弹窗统一：家庭管理删除、导入导出确认收敛为全站标准组件（取消默认焦点 + 危险操作语义标签）
11. 超时口径：AI 推理 60 秒 / 探测 30 秒抽为命名常量，与家服务端 20 秒口径明确区分
12. 文档纠错：README 二维码标签能力描述如实（单张标签已上线，A4 分页/标签机未实现）、更新说明两处措辞修正
13. 单价图标修正：录入/编辑、补货、统计等 5 处单价图标由美元符号 $ 改为纸币图标，消除币种歧义

## v1.7.10
界面复查第三轮：品牌资产修正 + 视觉语言统一（纯客户端更新）

此版本更新内容包括：

1. 深色模式 Logo 修正：双色叠箱恢复黄金比层次（顶/底亮度比精确 1.618），顶箱颜色归一到设计色板，深色启动屏、原生首帧、App 内加载页全部重出，深色下不再是糊成一块的浅绿方块
2. 图标风格统一：全站 382 处图标从实心改为线稿（outlined）风格，页面视觉重量一致不再「拼装感」；底部导航选中态保留实心以表达「线稿→实心」的选中反馈
3. 录入页配色收敛：同屏彩色从 4 种收敛到 3 种以内（AI 入口统一 AI 色、扫码用主题色、手动录入中性色），圆角、内边距、标题字重全部对齐全局规范，第一屏不再「偏花」
4. 查重弹窗主次对调：检测到可能重复录入时，「查看已有」升级为主按钮引导复用，「仍要添加」退为次要出口，减少重复建档

## v1.7.9
界面复查两轮修复（视觉层级 + 对比度 + 文案口径）

此版本更新内容包括：

1. 卡片视觉层级统一：全局 cardTheme（浅色 surface / 深色 surfaceContainerLow、零海拔、透明染色），全站 186 处 Card 一处配置全站生效，浅色模式下卡片不再浮突
2. 对比度修复：通知、AI 服务详情、AI 设置、条码设置 4 页正文/说明文字由 outline 色改用 onSurfaceVariant，弱可读问题消除
3. 饼图标签配色优化：扇区标签文字颜色改为随扇区亮度自适应（占比低于 18% 的小扇区用深色文字），修正浅色标签落在浅色扇区上看不清的问题
4. 异常提示文案收敛：14 处 SnackBar 不再直接展示原始错误串，统一为可操作的指引文案（物品添加失败、切换家庭失败、分类保存失败、备份图片回收等场景）
5. 查重弹窗指引修正：「列表左滑点 +1，或详情页编辑数量后保存」，指引路径真实可达
6. 低库存页加载态：修复加载瞬间闪现空态的问题
7. 确认弹窗语义统一：4 个页面的自定义确认框统一为标准危险/普通确认组件，深浅色样式一致
8. 细节收口：录入页字段高度统一 48dp、保修状态描述口径修正、关于页版本号颜色与卡片零散样式清理
9. 深色模式启动图补齐：低密度（mdpi）深色启动图按品牌色重绘，不再降级到浅色图

## v1.7.8
工程质量收口（点检报告第二梯队）

此版本更新内容包括：

1. 删除空间时物品移入回收站会记住原位置，「从回收站恢复」能回到原来所在的空间/子位置（此前恢复后丢失原位置信息）
2. 首用户注册改为原子抢占：并发提交注册只会有一个成功，杜绝极端情况下出现两个管理员账号
3. CSV 导出提速：属性改为一次批量拉取（此前逐物品请求，物品多时明显变慢），批量失败自动回退逐物品模式
4. 发版硬门禁：Release 构建找不到 CHANGELOG 对应版本段落时直接失败，不再生成兜底说明的发布
5. 文档口径修正：架构图数据卷路径统一 /app/data、上游许可证表述统一 AGPL-3.0、第三方声明去除硬编码版本号、CHANGELOG 重复段落去重、Roadmap 已完成项（二维码标签/EXIF 剥离）勾选标注
6. 新增契约回归测试：AI Provider Key 键名与升级禁用决策、跨月/当日历日过期口径、设置备份导出导入往返（含换机模型 ID 重映射），后端删空间恢复语义与注册原子性回归

## v1.7.7
重复录入防护 + CSV 导入事务化（服务端有更新，自托管 NAS 建议同步重新部署）

此版本更新内容包括：

1. 同空间同名物品查重提示：手动录入、AI 对话录入、补货改名三种场景保存前自动检测，命中弹非阻断确认框，可一键跳转已有物品「+1」累计数量，也可选择「仍要添加」放行（分放多处的合法场景不受影响）
2. 同条码强提示：家庭内已有相同条码物品时，提示升级为「该条码已录过」，同一商品二次扫码不再静默重复建档
3. CSV 导入服务端化：客户端解析后整体打包提交，服务端单事务写入——中途任何一行出错自动整体回滚，不再留下半截数据；导入速度也因不再逐行请求而显著提升
4. 导入语义明确化：JSON/ZIP 界面明确标注「全量恢复（含所有家庭）」，CSV 标注「当前家庭新增 + 单事务回滚」，不再混淆
5. 服务端导入健壮性：客户端生成的清单中 ISO 字符串日期自动解析，导入流程对日期格式更宽容

## v1.7.6
安全与数据正确性修复（服务端有实质更新，自托管 NAS 需重新拉取部署）

此版本更新内容包括：

1. 安全修复：图片文件名入口校验，防路径穿越（非法文件名直接拒绝；删除环节再加双保险，杜绝构造文件名删除服务器任意文件的可能）
2. 数量增减改为数据库原子操作：多端同时「使用+1/-1」不再可能互相覆盖丢失更新
3. 消耗统计时区口径统一：按手机本地日历日分组（此前服务器与用户时区不一致时，凌晨时段的消耗会被算到错误的一天）
4. 删除家庭时同步清理数量流水与关联通知，不再留孤儿数据
5. 内置 AI Key 下线的升级体验闭环：升级后若内置 Key 已清空且未自填 Key，对应 AI 服务自动关闭，引导前往申请页注册（不再出现「开关开着却不能用」）
6. 部署文档修正：热备命令更换为可实际执行并附验收方法的版本；API 文档认证例外与密钥路径口径修正
7. CI 质量门禁：后端 pytest 全量纳入自动构建，红灯不出包

## v1.7.5
图标黄金比定稿 + 深色启动页修复 + AI 设置修正

此版本更新内容包括：

1. App 图标黄金比定稿：顶底箱高度比 1:φ²（42:110）、对勾短长臂比 1:φ（精确黄金臂）、顶箱亮度按黄金比 φ 拉开（#65AC90 对基准品牌绿 #3B6E5A），几何与配色全部有数学依据
2. 启动页修复：修复启动页对勾缺失的绘制 bug（缩放漏乘导致对勾画到画布外），图形整体按比例缩小，观感更透气
3. 深色模式启动页修复：加载页改建于主题树内，深色模式下不再出现底色错配、文字看不清的问题
4. AI API 导入完整生效：导入设置时自动映射新旧模型 ID，「默认模型」等 AI 偏好不再因 ID 变化而静默丢失
5. 面壁智能内置 API Key 下线：共享 Key 已失效，设置页改为引导注册个人 Key（申请页 platform.modelbest.cn），老设备升级后文案自动刷新

## v1.7.4
用户反馈问题修复 + 滑动体验重构 + UI 细节收口

此版本更新内容包括：

1. 修复恢复设置后 AI API Key 丢失的问题（导出/恢复键名不一致导致恢复永远读空；现兼容两种格式，且备份中 Key 为空时不再覆盖本地值）
2. 左滑体验重构（压缩式滑动）：滑动时卡片内容原地压缩让位、动作按钮同步露出，文字与图形始终一起动，消除「文字在动、图形不动」和内容被屏幕边缘裁切的观感
3. 服务器设置地址示例更新为 8630 端口，并补充 IPv6 方括号写法示例（如 http://[fd00::1]:8630）
4. 导出文案如实：JSON/ZIP 明确标注导出服务器全部数据（包含所有家庭），CSV 明确仅当前家庭
5. 待耗价值页滑动动作统一（右滑 使用+1/数量-1，左滑 复制/拆分），「使用+1」同时下沉到物品详情页数量流水卡，入口不再只在一处
6. 全库危险操作确认框统一：批量删除/扔掉、单件删除、通知清除等 6 处改用统一确认框，批量删除前列出涉及物品
7. 批量操作反馈如实：完成提示按实际完成数汇报，中途取消时标注「已取消剩余部分」（原按计划数量谎报）
8. 通知页只保留一侧滑动删除并加二次确认，关联物品的通知点击可直接跳详情
9. 首页通知铃铛可点击跳转，长按/读屏可朗读未读数
10. 细节收口：系统字号放大钳制 1.3 倍上限防溢出、饼图标签色随扇区自适应、过期判定统一日历日口径、删空间文案如实、表单校验失败自动滚动到出错字段并转移焦点、多处文案与语义标签纠正

## v1.7.3
全新图标定稿

此版本更新内容包括：

1. 全新 App 图标：双色叠箱 + 大对勾图案（浅绿顶箱 + 深绿底箱），桌面图标、启动页、关于页三处视觉统一
2. 图标资源全密度重制：mdpi 到 xxxhdpi 五档桌面图标全部按新图案重绘，小尺寸下更清晰

## v1.7.2
视觉统一 + 全库左滑互斥 + AI 设置修正

此版本更新内容包括：

1. 图标视觉统一：桌面图标与启动图标底色统一为品牌米色（原为白底），与启动页、关于页完全一致
2. 全库左滑互斥：首页、空间页、过期页、通知页、统计页、AI 设置页等所有支持左滑的列表，划开任一条目时自动关闭其他已展开条目，不再出现多条同时展开
3. AI 设置修正：面壁智能 API 地址更正为 .cn 域名、Agnes AI 更正为中国站 .cn 域名、商汤速率限制说明补充「Flash-lite 系列单独积分池，与通用分别计算」
4. 资源清理：删除不再使用的旧版白底 Logo 与冗余启动图，包体小幅减小

## v1.7.1
用户反馈问题集中修复（6 项）

此版本更新内容包括：

1. 关于页面：App 图标显示为米色底品牌图，修复误显示白色图标的问题
2. 标签管理：修复条目拖拽排序时，被拖条目下方多出一条白色色块的问题
3. 属性管理：修复条目拖拽排序时的同类白色色块问题
4. 分类管理：修复条目拖拽排序时的同类白色色块问题
5. AI 设置详情页：修复模型列表全部显示为灰色方块、条目消失的崩溃问题（release 版构建期渲染异常）
6. 导入设置：修复导入旧版导出的设置文件时报错中断的问题（现已兼容旧格式键名）

另：新增 AI 设置详情页渲染回归测试，防止同类崩溃问题再次发生。

## v1.7.0
内部工程收口：全面重构去重，功能与交互零变化

此版本更新内容包括：

1. 物品卡统一：首页与空间页的列表卡/网格卡/价格卡三态收口为同一套组件，双份实现合一，视觉与交互完全一致
2. 表单与详情共享区块收口：标签、备注、价格、扩展属性、位置选择弹层等 13 处双份实现合并为共享区块，保留各自的语义差异（详情页移动二次确认、文本链接打开、时长换算方式）
3. 页面专属区块拆分：编辑页的封面图片链路与 AI 识别预填、详情页的封面/数量流水/移动搬移按钮拆分为独立模块，大文件瘦身（编辑页 2818→1879 行、详情页 1807→1350 行）
4. 状态订阅精细化：首页等页面按区块拆分重建范围，无关数据变化不再触发整页重建，滚动与操作更流畅
5. 本版本为纯内部重构，无新增功能、无交互改动；如遇异常欢迎反馈

## v1.6.0
品牌视觉焕新 + 自定义头像

此版本更新内容包括：

1. 图标与启动页换新：应用图标、系统启动页、关于页、应用内启动页统一重配色为品牌绿，与界面主题一致；深色模式下启动图标自动切换亮绿色
2. 冷启动闪屏底色对齐界面底色（浅色 #F3F4EF / 深色 #121512），不再出现白屏突兀
3. 模型列表左滑操作规范化：编辑/删除按钮与首页物品卡同规格（圆角、配色、读屏标签），删除改为红色实底并保留二次确认，色块不再溢出卡片圆角
4. 我的页支持自定义头像：点击头像可拍照、从相册选择或移除，图片压缩后保存在本机，重启保留

## v1.5.1
录入体验收尾（连续录入三件套）

此版本更新内容包括：

1. 位置沿用提示条：连续录入时，沿用上一件位置会在表单顶部显示「位置沿用"XX"」提示条（黄色提示点），可一键「取消固定」改为手动选择；手动选空间后提示条自动消失
2. AI 未配置角标：识图/聊天卡片在默认模型未配置时，右上角直接显示「未配置」角标，不再点击后才发现
3. 保存成功反馈：保存成功提示升级为「已添加"物品名"× 数量」（2.5 秒）；连续录入时提示在相机取景框顶部/识图页顶部展示，不再遮挡取景画面

## v1.5.0
全库视觉规范收口（深浅主题一致性里程碑）

此版本更新内容包括：

1. 全库颜色收口：约 380 处硬编码颜色（灰色阶梯、红/橙/绿/蓝/紫）全部改为 Material 3 语义角色，深浅主题自动适配，不再出现深色模式下的白块与灰字
2. 全库字号收口：约 180 处裸写字号统一到 7 级字阶（11/12/14/16/22/28/36sp），中文行高全应用一致
3. 新增数据身份色板：分类图标、属性类型、AI 模型类型、录入方式、统计图表的「类型身份色」集中管理，与主题色互不混用
4. 录入页卡片重做：AI 卡去掉渐变白字，与普通卡统一为浅表面 + 身份色图标块
5. 通知类型色语义化：临期=警示色、缺货=错误色、更新=主题色
6. 细节修复：深色下分类角标、反色代码块、连接状态指示等不再出现失效配色

## v1.4.3
批量操作进度升级与表单体验优化

此版本更新内容包括：

1. 批量操作（超过 3 件）新增顶部悬浮进度条：实时显示进度与「已完成/总数」计数，支持随时取消，已完成的操作保留不回滚
2. 混合批次删除更安全：第一阶段（移入回收站）取消后自动跳过第二阶段（彻底删除），不会违背意图继续删除
3. 表单必填项校验改为字段级提示：错误红字直接显示在对应字段下方，不再弹一整条提示；顶部汇总条可点击直达第一个未填项
4. 表单新增未保存离开保护：填写中途返回会弹出确认，防止误触丢失已填内容；扫码/AI 预填的内容同样受保护
5. 保存按钮主次对调：右键「保存继续」为主按钮（实色，提交中带进度），左键「保存返回」为次按钮（描边）

## v1.4.2
滑动操作全应用统一

此版本更新内容包括：

1. 滑动动作恒定映射：所有页面物品卡左滑 = -1/+1（过期物品为空）、右滑 = 复制/拆分（过期物品为 补货/扔掉），不再随页面或显示模式漂移
2. 首页价格模式右滑不再临时变成「使用+1」，与其他页面统一为 复制/拆分；使用+1 保留在全值列表页
3. 滑动区宽度统一：2 个动作固定 40% 宽、1 个动作固定 20%，消灭 0.25~0.55 的跳动
4. 低库存、待耗价值、过期物品页滑动按钮补齐图标与读屏标签，与首页/空间页观感一致
5. 全值列表「使用+1」按钮改用主题色，去掉硬编码蓝底
6. 空间卡滑动（编辑/删除）、回收站物品滑动宽度同步收口
7. CI 新增 flutter test 步骤：过期语义等单元测试在每次构建时自动执行

## v1.4.1
二维码标签、数量流水与小修合集

此版本更新内容包括：

1. 新增物品二维码标签：物品详情页一键生成标签图（含名称与位置），分享/保存打印后贴在实物或收纳箱上，App 内扫码直达该物品详情
2. 新增空间二维码标签：空间编辑页生成，扫码直达该空间物品清单
3. 扫码器支持识别简物标签二维码与商品条码并存；表单内扫码不受影响
4. 新增数量流水：每次加减数量自动记录，物品详情页可回顾消耗速度与来源
5. 统计页新增「近30天消耗」卡：总消耗、日均与逐日趋势图
6. 新增保修状态展示：保修类物品详情页显示「保修剩余 N 天 / 已过保 N 天」
7. 即将过期阈值默认从 30 天调整为 7 天（已手动设置过的用户不受影响），提醒设置页新增 7/14/30 天快捷档
8. 修复过期物品页批量移动逐条刷新慢的问题，与统计下钻页统一为批量移动 + 进度提示
9. 界面修正：首页与空间页网格卡片价格下方不再留大片空白；空间页「物品」标题与左缘对齐；空间管理页图标统一（显示模式与首页一致、层级管理改树形图标、布局切换移至最后）

## v1.4.0
全新视觉主题与数据安全修复

此版本更新内容包括：

1. 全新配色：应用主色换为鼠尾草绿，浅色模式底色换暖白，深浅色模式观感更协调
2. 统一主题定义：修复主题重复配置，全应用主题一处生效，深色模式下搜索栏、分类筛选、家庭选择器等不再出现突兀白块
3. 修复批量删除安全隐患：混合选择回收站内外物品时，不再整批被升级为永久删除——仅在回收站中的物品彻底删除，其余移入回收站，确认框明确列出两类数量
4. 回收站物品滑动删除补二次确认，防误触彻底删除

## v1.3.9
服务器备份指引（含 v1.3.8 列表提速 / 导入预览 / 图片清理）

此版本更新内容包括：

v1.3.9 新增：服务器备份指引
1. 新增「服务器备份指引」页：说明完整备份要包含哪些文件（数据库、密钥、原图）；图形界面备份按群晖 DSM / 飞牛 OS 分块给出停容器、打包、异地保存、重启步骤，命令行方式收进「高级」折叠区
2. 导入导出页顶部提示大量图片备份推荐走服务器备份；含图 ZIP 移入底部折叠区，保留但不占主入口
3. 备份设置页增加指引入口；含图 ZIP 明确标注适合少量图片/换设备迁移

v1.3.8 合并：列表提速、导入预览与图片清理
1. 列表加载改为一次批量属性请求，彻底去掉逐物品请求的 N+1；批量删除/移动只刷新一次列表并显示进度
2. 统计下钻页批量移动补齐进度提示；首页搜索输入加 250ms 防抖，几百件物品输入不再卡顿
3. 导入新增预检：先展示「新增 / 复用 / 跳过 / 图片」数量再确认；修复 ZIP 预检时图片误落盘、以及 ZIP 导入图片被全部跳过的问题
4. 新增完整备份提醒（默认 30 天，可改为 7/90 天或关闭），设置页显示上次备份时间
5. 新增孤儿图片清理：App 内手动预览/执行（24 小时宽限）；服务端定时扫描默认关闭，可用环境变量开启
6. 修复物品与空间共用图片时，删除物品误清空间封面；导出与清理并发时不再 500
7. 清理启动期临时诊断页与 72 处调试日志，release 包不再输出无用日志
8. 导出默认推荐 JSON（不含图片）；含图 ZIP 改为高级选项，导出前明确提示超时与 200MB 导入上限风险，超限 ZIP 不计入备份时间

## v1.3.8
（本版内容已整体并入上方 v1.3.9 段落的「v1.3.8 合并」部分，此处仅保留条目指向，避免双份维护）

## v1.3.7
修复网格视图的两个显示问题

此版本更新内容包括：
1. 修复网格卡片中价格数字溢出卡片、被裁切的问题
2. 修复网格卡片左滑/右滑时只显示色块、看不到操作文字的问题

## v1.3.6
列表支持大照片网格视图

此版本更新内容包括：
1. 首页物品与空间主页新增「列表 / 网格」切换，选择全局生效并记住
2. 网格卡片使用物品/空间照片作为大图标，无照片时回退原分类或空间图标
3. 空间网格支持拖住右上角手柄调整顺序，批量选择时卡片显示勾选框
4. 修正空间数量超过 10 个时的排序问题，以及列表向下拖拽错一位的问题
5. 编辑页与录入表单的小图改用缩略图，全屏预览统一为高清大图

## v1.3.5
优化图片加载与存储

此版本更新内容包括：
1. 图片缓存改为 100MB 容量上限与 30 天过期，按最近使用淘汰
2. 新增「省流量模式」开关，详情页只加载缩略图
3. 全屏预览改用 1080px 图片，不再下载原图
4. 图片统一 WebP 格式并兼容历史图片

## v1.3.4
修复空间封面照片无法保存的问题

此版本更新内容包括：
1. 修复拍照或相册选择的空间封面保存后丢失的问题
2. 修复移动空间、调整排序后已有封面被清空的问题

## v1.3.3
修复弱网假死并支持保存后继续录入

此版本更新内容包括：
1. 修复弱网环境下启动持续加载与页面假死的问题
2. 登录失败或过期时给出明确提示与重试入口
3. 连接服务器页新增「测试连接」按钮，无需登录即可点检服务器可连接性
4. 扫码录入保存后可直接继续扫下一件
5. 识图、AI 聊天录入保存后继承原录入方式
6. 连续录入自动沿用上一件的位置与分类
7. 在空间页选中空间后录入，物品位置默认选在该空间

## v1.3.2
新增每日查询上限、图书二级分类与回收站恢复原位置

此版本更新内容包括：
1. 扫码设置页支持设置每日图书查询上限（默认 300）
2. 扫码录入图书自动归类到「书籍」并尝试填写二级分类
3. 回收站物品支持「恢复到原位置」

## v1.3.1
图书接口适配主服务 + 批量删除崩溃修复

此版本更新内容包括：
1. 图书查询接口路径适配并入主服务后的服务端（/api/books/*）
2. 修复批量删除物品时上下文为空导致的崩溃

## v1.3.0
图书子服务并入主服务 + 扫码设置完善

此版本更新内容包括：
1. 图书查询子服务并入主服务端（/api/books/*，JWT 鉴权统一），不再需要单独部署查书服务
2. 扫码设置新增数据源开关与数据源密钥配置（随请求头下发）
3. 查书简介解码 HTML 实体并去除标签
4. 修复录入表单双击提交导致的重复物品
5. 发布流程加固：Release 缺失时自动创建后再上传资产

## v1.2.8-booksvc
ISBN 查书验证版（与 v1.2.7 并存安装，需单独配置查书服务地址）

## v1.2.7
组合图标角标加大 + 界面细节对齐

此版本更新内容包括：
1. 四类组合图标的角标圆圈加大：基准图标 24→28px，角标圆占比 48%→66%，手机上看更清楚
2. 统计页右上角家庭小房子与屏幕右缘间距对齐首页（16px）
3. 空间页当前家庭标识放大：图标 16→22px、文字 14→17px 半加粗

## v1.2.6
图标视觉与界面细节修正

此版本更新内容包括：
1. App 图标图案上移 5%，视觉重心居中（解决对号偏轻导致图案显偏下）
2. 启动页色调统一为纯白（页面底色、去灰图片、系统启动屏全对齐）
3. 四个分类合并图标：家居工具、衣物鞋包、玩具文具、户外出行
4. 修复 AI 提示条不自动消失的问题（4 秒自动关闭）
5. 统计页家庭切换图标移至右上角（与首页一致）
6. 家庭切换弹窗已选中家庭加深底色显示
7. 首页分类筛选文字垂直居中修正、家庭管理页列表条目放大
8. 拍照图片上传成功后自动清理本地临时副本（相册图片不受影响）

## v1.2.5
设置页信息如实 + 默认分类扩充

此版本更新内容包括：
1. 条码设置：每个提供商详情新增「返回数据」说明
2. 数据管理：移除多余的「同步设置（Supabase）」占位条目；「服务器与备份」修复为真实显示已配置/未配置状态
3. 关于应用：移除「检查更新」条目及后台每周检查
4. 我的页顶部显示登录账户名（未登录时显示简物用户）
5. 分类管理：编辑分类新增可编辑「涵盖内容」说明块；默认分类追加衣物鞋包/玩具文具/家居工具/户外出行/证件票据（共 12 个默认分类均带涵盖内容说明，已有分类自动补齐）
6. 统计页左上角新增家庭切换图标（当前家庭置顶，与首页一致）
7. 修复 AI 识图/聊天录入未配置模型时「去设置」跳转报错，现正确跳转设置页

## v1.2.4
全新图标与家庭列表体验

此版本更新内容包括：
1. 全新应用图标与启动页主视觉
2. 首页家庭切换与家庭管理列表：当前选中的家庭自动排在最上面
3. 移除「我的」页的捐赠支持/使用帮助/建议反馈入口

## v1.2.3
创建假死与缩略图修复

此版本更新内容包括：
1. 修复创建家庭/二级分类等弹窗报错（ProviderNotFound，双层导航树根因）
2. 修复物品封面缩略图不显示（服务端按文件名归一化定位缩略图，缺失时自动从原图生成）
3. 新建空间时顶层空间显示当前家庭名称
4. 安装包更名为 tidy-v版本号-arm64.apk
5. 清理诊断遗留代码

## v1.2.2
请求超时与默认书籍分类

此版本更新内容包括：
1. 所有请求加 20 秒超时，失败原因以红条提示
2. 修复创建家庭/二级分类「假死」
3. 启动诊断不再在运行期劫持界面
4. 新增默认「书籍」分类（含图标，旧服务器启动 App 自动补建）

## v1.2.1
首次启动崩溃修复

此版本更新内容包括：
1. 修复首次启动服务器配置页崩溃（Provider 未挂载导致必然异常）
2. 移除代码混淆使错误信息可读
3. 新增启动看门狗（20 秒未完成将显示卡点阶段）

## v1.2.0
真机启动卡死修复

此版本更新内容包括：
1. 启动链移至首帧后执行（addPostFrameCallback），真机不再卡系统启动图
2. 加载页显示实时启动阶段
3. 配置读取增加 10s 超时

## v1.1.3
启动卡死根因修复

此版本更新内容包括：
1. 经最小复现二分法确认，根因是 Flutter --split-per-abi 分包构建在部分机型（Redmi K80/HyperOS 2）上无法启动，与 App 代码无关
2. 本次改回整包构建（仅 arm64，约 38MB）

## v1.1.2
灰屏问题诊断版

此版本更新内容包括：
1. 启动错误直接显示在屏幕上（橙色诊断页），用于收集灰屏问题现场信息

## v1.1.1
修复小米机型启动白屏

此版本更新内容包括：
1. 禁用 Impeller 渲染引擎，回退 Skia（Redmi K80 / HyperOS 2）
2. 本次起仅提供 arm64-v8a 安装包

## v1.1.0
品牌化版本：万物至简，生活 Tidy

此版本更新内容包括：
1. 全新品牌「简物 Tidy」：新图标/启动画面/应用名
2. applicationId 由 com.nestback.shouna 变更为 com.tidy.app，与旧版不能覆盖安装（装过旧版请先卸载）

## v1.0.0
首个版本

此版本更新内容包括：
1. Flutter 客户端 + FastAPI NAS 后端（docker run 一条命令部署）
2. 安装包 tidy-arm64.apk（arm64-v8a），镜像 ghcr.io/skandy03/tidy:latest
