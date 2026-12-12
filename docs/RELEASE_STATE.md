# 发版台账（RELEASE_STATE）

> 记录每个 tag 的 commit、构建 run、资产与注意点。新版本发完由 `scripts/release.py` 流程补一行。
> 2026-12-09 全量回填：v1.0.0→v1.7.12 共 43 个 GitHub Release 逐一对齐 tag commit 与 build-apk run（数据源：Releases/tags API + 历史 dispatch 脚本 + `_old_releases.json`）。2026-12-11 全表改「发版时间（北京时间）」列：逐版本对齐 GitHub Release `published_at`（UTC 转 UTC+8，凌晨发版的日期较旧表前移一天）；同批补录 v1.7.22~v1.7.26 五行（commit/run/资产由 tags + build-apk runs API 对齐，备注摘自 CHANGELOG）。

| 版本 | 发版时间（北京时间） | commit | run | 资产 | 备注 |
|---|---|---|---|---|---|
| v1.9.1 | 2026-12-12 11:26 | c0f15b35a3 | 48924181912 | tidy-v1.9.1-arm64.apk (39MB) | 协作补齐批（**APK 与 NAS 必须同时升级，无数据库迁移**）：commit A 7b9df95837(服务端协作三：`POST /houses/{id}/leave` owner 400 防无主+删前快照家庭昵称 / `POST /houses/{id}/transfer-owner` bcrypt 密码前置校验错密码 403 零部分写入+两人 bump token / patch_member 成员自助改自己显示名 / activity 两条摘要函数) → B 2ab00d7c29(App 10 文件：family_api leaveHouse/transferOwner/patchSelfDisplayName、owner_transfer_confirm_dialog 密码二次确认弹窗（StatefulBuilder 校验错误就地显示）、leaveHouseAndSwitch 置空 currentHouse 自动切下一个家庭、成员页三入口、转移成功提示重新登录、动态页 _memberAvatars 本地 join、ProfileTab→StatefulWidget 一次性头像同步提示 avatar_sync_prompted、EXIF 设置开关+隐私确认、uploadFile fields+ImagesApi 读 SharedPreferences 调用点零改动) → C c0f15b35a3(images.py preserve_exif 仅原图档保留原始字节 JPEG/PNG/WEBP 真实后缀其余回落 WebP、详情/缩略图始终剥离、接口级 pytest 5 项；CHANGELOG/README/pubspec 1.9.1+76)。push 门禁 run 48921958161 绿（pytest 71 项含新增 13）；release 首 dispatch run 48922304043 被 runner 外部 shutdown 信号掐断（Gradle assembleRelease 787s 处 SIGTERM，非额度耗尽非并发顶掉——重试即成功）；release run 48924181912 success。EXIF 走方案 A：App 7 处上传点客户端已重编码（imageQuality/FlutterImageCompress/ImageRotate），真机上传图本无 EXIF，开关为面向未来不经压缩上传的管道；Tag/Release 由 _release_v191.py 建档（10:57），APK 11:26 落地 |

| v1.9.0 | 2026-12-12 09:31 | 82674e4510 | 48913363009 | tidy-v1.9.0-arm64.apk (39MB) | 大版本·服务端 AI 配置批（**APK 与 NAS 必须同时升级，v7 迁移自动备份**）：commit A 1f884025(v7 迁移 users.avatar_file+house_ai_config / 头像端点 / F1 跨家庭短码冲突兜底 / F2 zip 三重预算) → B 02c902e7(家庭 AI 4 端点+proxy，Key 永不下发，owner-only+家庭隔离+错误脱敏+429) → C 591c9a12(App 端 ai_gateway 统一路由 5 处直连、家庭公用 AI 卡、头像联动、F1 toast、遗留 L1-L4/L7) → C-fix 36d7b0d1(analyze warning) → D 82674e45(版本+文档+时间治理评估)。四段 CI 全绿；pytest 58 绿；release.py EXIT 0 / RELEASE_DONE；APK 39MB。NAS 升级：`sh deploy.sh upgrade`（v7 备份 tidy.db.pre-v7-*.bak 保留 3 份） |
| v1.8.4 | 2026-12-12 07:45 | fee837edd1 | 48898515821 | tidy-v1.8.4-arm64.apk (39MB) | 真机反馈第三批（纯客户端 9 组）：家庭顺序固定+拖动排序、动态时间 UTC 修正+日期分节+行为/日期筛选、±1 触感+数量提示、回收站确认红色化、价格贴右、空间页滑动统一、一层空间封面、chip 36dp 统一、提醒副标题；commit A e3af7177 一轮 CI 绿，release.py 全程 EXIT 0 |
| v1.8.3 | 2026-12-11 22:29 | 77e16ef2ed | 48802939366 | tidy-v1.8.3-arm64.apk (39MB) | 真机反馈快修批（纯客户端）：网格卡图片区改 Expanded 弹性——¥200.00 总价溢出卡外修复；家庭动态独立成页（family_activity_page）+成员管理回归成员/邀请两 tab；封面旋转 90°（image_rotate 共享服务+flutter_image_compress rotate）+压缩链 autoCorrectionAngle EXIF 校正；扫码未查到卡补 AI 识图录入直达；邀请码删除后校验+NAS 升级提示（93c2d1fe→3290749 bodyLarge 档→6a0d2311 warning 清理）；确认框观感提档（bodyLarge 16sp+最小宽 280）；层级页操作钮浅圆底统一 |
| v1.8.1 | 2026-12-11 17:53 | 98d68ac394 | 48758328266 | tidy-v1.8.1-arm64.apk (39MB) | 验收点检批（点检终稿 P0/P1 + recheck7 UI 点检）：S1 export 空集短路跨家庭图片泄露→空集零导出 + S2 join 限速埋点对齐 + U1 扫码 space 分支 houseId 校验 + F3 邀请码 purge 删除（pytest 42 绿）；App：网格卡价格去重+FittedBox、成员管理/家庭动态拆两卡、巡检内容三开关、饼图占比标签外置、详情属性行统一、filter_chip 40/48、跨家庭转移防误报/列表清空、初始化入口说明卡（0418319bf3）；docs 撤销链修正+升级强前置；CI smoke 加 GHCR login、release.py 假绿清零（首发用加固版发布） |
| v1.8.2 | 2026-12-11 19:04 | af812eae16 | 48769492779 | tidy-v1.8.2-arm64.apk (40MB) | 打磨批（纯客户端，无需 NAS 升级）：ErrorStateView detail 分类友好串+debugPrint 留痕（6 页面受益）、层级页移动弹窗可滚动+安全区、空名行内 errorText、图片弹窗补取消、减少数量语义按库存切换、备份页结构化状态判定、购物清单 Checkbox 接真实勾选、下拉/层级卡/标签页 Semantics 补齐、48dp×3、危险确认 10 处收敛 danger_confirm_dialog（896cdd9527 + 逗号修复 db2a5792）、视觉点位 9 项（w700/裸18sp/白纸边界/textTheme 直用/elevation/描边/按钮权重/\$e）、派生色 29 处收口+豁免注释 |
| v1.8.0 | 2026-12-11 15:29 | 50a96ec5fd | 48736681626 | tidy-v1.8.0-arm64.apk (39MB) | 家庭共享协作（计划文档_v180_家庭共享协作.md）：施工批 b391a53(服务端24文件)/a1f8096(App 19文件)/43537bc(文档) + analyze 修复 d779549 + 版本 50a96ec——服务端三张新表(house_memberships/house_invites/house_activity_logs)+token_version 撤销+auth/join+全路由归属闸+v6 迁移(sqlite backup API+owner membership 回填)，pytest 38 绿；App 三入口连接页+邀请扫码 tidy://join?c=+空态三按钮引导(不自动建家)+成员页三tab(动态留痕/一键撤销CAS/邀请码QR)+角色矩阵UI(录入/左滑/打印/管理/导出按角色隐藏)+详情只读横幅；docs/FAMILY_SHARING.md；服务端镜像 build-image b391a53 success——APK 与服务端需同时升级 |
| v1.7.26 | 2026-12-11 11:51 | 6f3e64e0d9 | 48708929909 | tidy-v1.7.26-arm64.apk (39MB) | 欠账清理批（第六轮点检二轮）：空间层级页默认展开首层+父空间拖向自身后代拒绝（防成环）+「移动」按钮（拖拽的读屏/键盘等价）+移动成功可撤销；购物清单可恢复；保修提醒 |
| v1.7.25 | 2026-12-11 10:30 | a9a965a9d6 | 48698685139 | tidy-v1.7.25-arm64.apk (39MB) | 点检修复批（第六轮点检·最小可发版集合）：扫码短码归属校验（家庭不一致拒绝打开详情/移库，防跨家庭串号）+ 打印中心 + 空态与无障碍 |
| v1.7.24 | 2026-12-11 08:54 | 2bd3840770 | 48685612468 | tidy-v1.7.24-arm64.apk (39MB) | UI 细节体验批（真机反馈 5 项）：首页搜索框提示文字居中 + 网格头图 + 摘要区对齐 |
| v1.7.23 | 2026-12-10 19:36 | 5fddad7456 | 48537076806 | tidy-v1.7.23-arm64.apk (39MB) | UI 体验修复批（真机反馈 11 项）：物品卡滑动压缩动画改整卡生效（按钮不再被白底遮挡）+ 首页空间 + 细节收口 |
| v1.7.22 | 2026-12-10 17:52 | 2d30f05b0a | 48519019578 | tidy-v1.7.22-arm64.apk (39MB) | 扫码组合拳：标签短码体系（4 位 Crockford Base32 短码 + tidy://bind/{短码} 二维码统一）+ 打印中心 + 扫码移库 |
| v1.7.21 | 2026-12-10 14:45 | bb19483a4f | 48493472985 | tidy-v1.7.21-arm64.apk (38MB) | 跨家庭转移 + 备份指引重构 + 详情页摘要上移（计划文档_v1721_跨家庭转移.md）：commit A 4e4a6dac4a 13 文件（H0 items.py PUT 堵洞——目标空间归属校验 400 跨家庭只走 /move / H1 位置弹层家庭切换条 ChoiceChip+底部跨家庭确认条「将移至〈家庭〉·〈路径〉」防误触，mixin 新钩子 allowCrossHousePick/onCrossHouseSpacePicked——详情页 override 即时 moveItem(targetHouseId) 后 pop+snackbar，录入页默认锁当前家庭只读展示、调用点签名兼容零改动 / H2 spaces.py 新端点 POST /spaces/{id}/move-house 子树+物品 house_id 整树改写，特殊空间/特殊祖先/同家庭/目标家庭 404 四重校验，SpaceProvider.moveHouseToHouse+collectSubtreeIds+SpacesApi.moveHouse，层级页 IconButton 入口→家庭选择→代价确认（子空间/物品数）→完成后 switchHouse 跳目标家庭 / H3 首页多选「移到其他家庭」（home_work 图标）：回收站物品过滤提示+家庭/空间两级选择（取消时 loadSpaces 恢复当前家庭）+moveItems 带进度 / H4 提醒设置 tile 迁通用设置卡扫码设置之后（Consumer<SettingsProvider> 一拖二复用），物品管理卡降级 Consumer<CategoryProvider> 无 SettingsProvider 残留 / G1 备份指引：顶部三问速览（备份什么/怎么备/怎么恢复 _quickSummaryRow×3）+JSON/ZIP 去遗留+高级命令拆群晖/飞牛双 CodeBlock（/volume1 vs /vol1/1000）+轮转口径 14 份+scripts/backup.sh 指引恰 1 处 / G2 摘要上移：标签 pills _summaryTagPill+备注 2 行截断+扩展属性（_ 前缀过滤/名称映射/排序/上限 4 行「…等 N 项」）全条件渲染，G2c 封面 96×124→128×192（1:1.5 书封标准比例）三处 coverWidth/coverHeight 常量联动，tier medium 不变）+ test_z2_move_house.py 三用例（迁移含物品/特殊空间 400/目标家庭 404，全量 22 测试绿）+ commit B a09f745683 版本 1.7.21+64 + commit C bb19483a4f CHANGELOG。断言 51 项全绿（两初 FAIL 均断言口径：seg 取到 build 调用段/注释命中——非注释行口径复核通过）。**注意①：发版硬门禁拦了一次——commit A 漏了 CHANGELOG v1.7.21 段落，首轮 run 48489983357 failure（APK 已构建仅上传被拦），补 commit C 后 tag force 挪至 bb19483a4f 直发成功。注意②：CHANGELOG-only commit 不触发 CI（path 过滤），CI 等待段空转 10 分钟无 check-runs——补门禁的 docs commit 走直发（跳过 CI 等待段）。注意③：Category v17 起全局唯一不按家庭隔离，计划中「default_category_id 清空」按现实保留不清空（清空反而丢功能） |
| v1.7.20 | 2026-12-10 12:15 | 0104db8488 | 48470595940 | tidy-v1.7.20-arm64.apk (38MB) | 详情页修复批 P1~P9（计划文档_v1720_详情页修复.md）：commit A 18080e39f5 七文件（P1 详情页摘要左对齐+间距 8 / P2 封面角标 24dp 半透明内嵌+删除二次确认 / P3 数量改动总价实时联动（_isCalculating guard）/ P5 摘要分类 chip 展示二级分类 / P6 AppFilterChip 竖直 36→32 水平 12 不动（统计页同步）/ P7 备份页改名「备份与恢复」+三分块（服务器数据/物品数据/本机设置）+删含图 ZIP 入口（服务端能力保留）+备份提醒卡迁提醒设置页（P7f 方案 B）+本机设置卡标题·+图标+副标题（商品/图书）/ P8 扫码设置服务商两卡合一+图书卡标题「图书数据源配置」+删「已并入主服务」改「扫到图书 ISBN 时」/ P9 图书测试 ISBN 输入框预填样书 9787536692930+共享 _buildTestResultBanner 彩色横幅）+ 版本文件 0104db8488（1.7.20+63）。断言 33 项全绿，CI 一次绿无返工。注意：发版调度脚本首跑因 NOTES 闭合 4 引号语法错未执行（无副作用），ast.parse 预检后重跑成功 |
| v1.7.19 | 2026-12-10 10:17 | 4998e53cd3 | 48455291416 | tidy-v1.7.19-arm64.apk (38MB) | 组合批四 commit+fix（计划文档_v1719.md）：A 我的页重构 a9d0ec2224（P1 扫码入口副标题追加图书数据源+P2 扫码设置页分商品/图书两块+P3 服务器设置→系统设置收编省流量/图片清理+P4 数据管理→通用设置）/ B 删检查更新 8d94d106aa（update_service.dart 远端树删除）/ C 搜索升级 5244321b42（S1 空间进搜索结果分组卡+层级路径直达+S2 搜索历史 10 条持久化）/ D 部署加固 fddd68b219（backup.sh 14 份轮转+deploy.sh 子命令化+compose healthcheck+DEPLOY.md 离线兜底与 AI 部署助手节）/ 版本文件 af27094f07；CI 首跑 Analyze 红（home_tab duplicate_definition——S2 新增 initState 与原有 initState 重复）→ 合并单一 initState 修复 4998e53cd3 全绿入 tag。注意：update_service.dart 已删，仓库转公开前勿恢复检查更新入口 |
| v1.7.18 | 2026-12-10 09:13 | 465e107284 | 48446635082 | tidy-v1.7.18-arm64.apk (38MB) | 真机修正批 P1-P8（计划文档_v1718.md）：P1 搜索框补关 enabledBorder/focusedBorder 根治聚焦双层边框（主题三件套收口完结）+ P2 首页统计卡 88→72 与购物清单等高 + P3 chips 行框 44→40/vertical 4→2 + P4 统计页四类方块统一 72dp（指标卡 v8→12/入口卡间距 4→2）+ P5 新建 widgets/filter_chip.dart（AppFilterChip 共享组件，首页委托+统计页维度 ChoiceChip 换用去对钩）+ P6 服务器地址 maxLines:3+tap 复制 + P7 401 改根状态机切换（_AuthGate onUnauthorized 回调→_BootFlowState 卸载主界面树→登录页 onConfigured=_bootstrap 重建重载，修复退出→测试连接→登录成功后卡在登录页）+ 未配置态重新登录按钮 + P8 CSV 导出家庭复选（exportToCsv(List<House>)+家庭列）+ 导入多家庭归属不保留提示（previewCsv familyCount）。7 文件批 commit 5462453a9e CI 首跑 Analyze 红（P7 闭包误写 NestBackApp.build 作用域，6 error）→ 修正 bfce0e4ded 全绿；CHANGELOG+pubspec 随 465e107284 入 tag |
| v1.7.17 | 2026-12-09 23:23 | f5dcdd6e88 | 48335635146 | tidy-v1.7.17-arm64.apk (38MB) | 真机 UI 修正批两批合计五组：第一批 1b5cffa8b8e7（首页搜索框 TextField 显式 filled:false 根治全局 inputDecorationTheme 底纹溢出+chips 收紧 minHeight 48→36/水平 16→12/行高 48→44/间距 12→8 + 详情页名称 maxLines:3 分行完整+封面三处 height 96→124+摘要 chip Wrap→Column 各占一行 + 订单导入通道卡说明 maxLines:1→2）；第二批 02207d0db7（统计卡 minHeight 96→88 压高度不收宽——PIL 像素实测绿卡外缘与购物卡本已对齐差≤1px，用户观感拍板 + 备份页本机设置卡与备份提醒换位+改名「本机设置备份与恢复」+ 提醒文案明确全量数据口径、本机设置不纳入提醒）。两批 CI 各一次过；CHANGELOG+pubspec 随 f5dcdd6e88 入 tag。更新检查仍受仓库私有限制（匿名 releases API 404），暂不修 |
| v1.7.16 | 2026-12-09 20:10 | 20d11b983e | 48298948739 | tidy-v1.7.16-arm64.apk (38MB) | 快修批 11 项：新页观感三连修（订单导入三页伪卡 surfaceContainerLow→surface + $e 直出 friendly 化 + 断舍离 danger:false）+ 工程 P1 四连修（断舍离 usage 无值排除候选不再按 0 误判 + Publish build_mode 断言 + 资产先 upload 再 edit 说明 + UpdateService 显式 UA）+ UI 高 ROI 四项（EmptyStateView 页面级升规格覆盖 14 页 + 入库成功查看清单/失败重试 + ZIP 弹窗主次对调 + statChip 语义色收口）。A+B/C 两 commit（4faafa0ed947/35fd91b15b87）CI 一次过；CHANGELOG+pubspec 随 20d11b983e 入 tag |
| v1.7.15 | 2026-12-09 19:39 | ee9ad20739 | 48293551462 | tidy-v1.7.15-arm64.apk (38MB) | #154 订单导入批五项：订单导入主页（双通道入口+使用指引 sheet 从不自动弹）+ 截图 AI 提取（多选批量逐张进度+平台无关 prompt 严格 JSON 数组）+ CSV/Excel 通用列映射（示例值+手动映射+列头组合记忆 SharedPreferences，xlsx_reader 自研 archive4+xml，xml ^7.2.0 转显式依赖）+ 批量预览确认页（三态行+行内编辑+缺字段不进确认总数+同名查重+importOrderDrafts 单事务）+ 添加页一屏收紧（边距 24→16/图标块 64→56/卡距 16→12/标题留白 40→16，五卡 ~582dp 一屏全见）。功能链 4 commit（58c95b04/fbb3e13c/55835c9d/14704c1f7876）经一次 CI 修复（E4 漏推 order_extract_service，补推 e6f5e04f57ad）后全绿；CHANGELOG+pubspec 随 ee9ad20739 入 tag |
| v1.7.14 | 2026-12-09 18:28 | 6ed4d3acba | 48281421911 | tidy-v1.7.14-arm64.apk (37MB) | #153 生活场景批五项：购物清单（首页入口卡带待购角标+分类分组+勾买即入库 restockItem/只记不入库双模式）+ 断舍离助手（双阈值筛选+留着/犹豫/断舍三态+回收站软删+释放价值统计）+ 每日巡检汇总推送（提醒设置页开关+默认 08:00，zonedSchedule 每日重复，计数注明以 App 内为准）+ 应用内更新检查（releases/latest+24h 缓存+通知中心提示+关于页手动入口）+ 设置归并（备份设置+导入导出合并为「备份与迁移」，服务器设置独立瘦身）。功能批 4b204b487c8c 经两次 CI 修复（tz.location→tz.local、declutter unused warning）后全绿；CHANGELOG+pubspec 随 6ed4d3acba 入 tag |
| v1.7.13 | 2026-12-09 15:02 | 1a28ded296 | 48248634975 | tidy-v1.7.13-arm64.apk (37MB) | #152 快修批五项：全局 inputDecorationTheme 输入框降噪（72 处手写描边主题层收口）+ 物品编辑三面 labelText→hintText 标签弱化 + 左滑 extentRatio 0.4→0.32（19 处）+ 品名三卡 maxLines:2 截断 + 详情页名片头部（无框大字名称/弱化 chip 摘要） |
| v1.7.12 | 2026-12-09 12:09 | bd1917f44e | 48226315598 | tidy-v1.7.12-arm64.apk (37MB) | #151 详情页重构（名片头部+分类弹层+分组卡）+ #150 UI 二三轮打磨（EmptyStateView 收口 10 页/56 处字重 w600/无障碍/P3 十项） |
| v1.7.11 | 2026-12-09 09:50 | 1f0f424cc3 | 48209210192 | tidy-v1.7.11-arm64.apk (37MB) | 发版工程加固（假绿修复/重试/台账自动回写）+ 导入安全 + 数量流水修正 + CHANGELOG 43 段补全；CI 并发组拆分（#146）。tag 指向 5482f0e56f（该次 dispatch 被并发顶掉，资产实际构建自 1f0f424cc3） |
| v1.7.10 | 2026-12-09 08:32 | 27d6956a30 | 48196979904 | tidy-v1.7.10-arm64.apk (37MB) | UI 复点检第三轮：深色 Logo 黄金比重出（φ=1.618）+ 图标族 outlined 统一 + 录入页四色收敛 + 查重弹窗主次对调 |
| v1.7.9 | 2026-12-08 23:01 | d56548fc15 | 48088334592 | tidy-v1.7.9-arm64.apk (37.7MB) | UI 复点检两轮：全局 cardTheme + 4 页对比度 + 饼图阈值 + 14 处文案收敛 + 确认框统一 + 深色 mdpi 启动图 |
| v1.7.8 | 2026-12-08 21:31 | 19d6479998 | 48071128044 | tidy-v1.7.8-arm64.apk (37MB) | 工程质量收口：N5/T1/N6 小修 + CHANGELOG 硬门禁 + scripts/release.py 收敛 + 文档口径 + Flutter 契约测试；**本版起由统一脚本发版** |
| v1.7.7 | 2026-12-08 21:09 | 26b3ee5bb3 | 48067173888 | tidy-v1.7.7-arm64.apk (37MB) | 同空间同名/同条码查重（三入口）+ CSV 导入服务端化单事务 + 导入 ISO 日期解析修复 |
| v1.7.6 | 2026-12-08 20:26 | e21cd81847 | 48059648044 | tidy-v1.7.6-arm64.apk (37MB) | 点检第一梯队：路径穿越/数量原子化/时区/删家庭清流水；**服务端需重新部署** |
| v1.7.5 | 2026-12-08 19:51 | d3d6c3d487 | 48053788868 | tidy-v1.7.5-arm64.apk (37MB) | 图标黄金比定稿 + 启动页对勾修复（v1.7.3 引入）+ 面壁 Key 下线 |
| v1.7.4 | 2026-12-08 18:04 | 3ed7c47782 | 48035854428 | tidy-v1.7.4-arm64.apk (37MB) | 用户反馈问题修复 + 滑动体验重构 + C1-C5 批次 + AI 导入 snake/camel 修复 |
| v1.7.3 | 2026-12-08 15:23 | 6cf9cacbba | 48010245936 | tidy-v1.7.3-arm64.apk (37MB) | 全新图标定稿 + 视觉统一 + 全库左滑互斥；启动页对勾 bug 自本版引入（v1.7.5 修复） |
| v1.7.2 | 2026-12-08 14:27 | 02da6bf634 | 48002387132 | tidy-v1.7.2-arm64.apk (37MB) | 视觉统一 + 全库左滑互斥 + AI 设置修正 |
| v1.7.1 | 2026-12-08 11:49 | 8ed68e7224 | 47981818392 | tidy-v1.7.1-arm64.apk (37MB) | 用户反馈问题集中修复（6 项） |
| v1.7.0 | 2026-12-08 10:48 | 2cc7ec4dca | 47973771252 | tidy-v1.7.0-arm64.apk | 内部工程收口：全面重构去重，功能与交互零变化 |
| v1.6.0 | 2026-12-08 07:22 | fc6aeb0246 | 47943766196 | tidy-v1.6.0-arm64.apk | 品牌视觉焕新 + 自定义头像 |
| v1.5.1 | 2026-12-07 22:33 | c7a8620185 | 47843421112 | tidy-v1.5.1-arm64.apk | 录入体验收尾（连续录入三件套） |
| v1.5.0 | 2026-12-07 21:43 | 82cce9f1d4 | 47833688786 | tidy-v1.5.0-arm64.apk | 全库视觉规范收口（深浅主题一致性里程碑） |
| v1.4.3 | 2026-12-07 20:53 | 03fe0c807d | 47824682545 | tidy-v1.4.3-arm64.apk | 批量操作进度升级与表单体验优化 |
| v1.4.2 | 2026-12-07 20:18 | a7fea5fece | 47818673809 | tidy-v1.4.2-arm64.apk | 滑动操作全应用统一 |
| v1.4.1 | 2026-12-07 19:48 | 4b56ace668 | 47811763263 | tidy-v1.4.1-arm64.apk | 二维码标签、数量流水与小修合集 |
| v1.4.0 | 2026-12-07 18:05 | 704c914b28 | 47795041760 | tidy-v1.4.0-arm64.apk | 全新视觉主题与数据安全修复 |
| v1.3.9 | 2026-12-07 16:13 | 1c1f9cd715 | 47778439779 | tidy-v1.3.9-arm64.apk | 服务器备份指引（含 v1.3.8 列表提速/导入预览/图片清理——v1.3.8 无独立 Release，内容并入本版） |
| v1.3.7 | 2026-12-02 19:15 | f7039a73eb | 46867563381 | tidy-v1.3.7-arm64.apk | 修复网格视图的两个显示问题 |
| v1.3.6 | 2026-12-02 16:51 | cb3e912243 | 46843406727 | tidy-v1.3.6-arm64.apk | 列表支持大照片网格视图 |
| v1.3.5 | 2026-12-02 13:59 | b6d9da53d8 | 46819842126 | tidy-v1.3.5-arm64.apk | 优化图片加载与存储（字节容量缓存 + 省流量模式 + 服务端 WebP） |
| v1.3.4 | 2026-12-01 16:44 | 3873266ddd | 46608308615 | tidy-v1.3.4-arm64.apk | 修复空间封面照片无法保存的问题 |
| v1.3.3 | 2026-12-01 12:49 | f5b9beffd9 | 46577099043 | tidy-v1.3.3-arm64.apk | 修复弱网假死并支持保存后继续录入 |
| v1.3.2 | 2026-11-30 22:33 | bb4be47053 | 46438138419 | tidy-v1.3.2-arm64.apk | 新增每日查询上限、图书二级分类与回收站恢复原位置 |
| v1.3.1 | 2026-11-30 21:25 | cc3a7be92b | 46426507976 | tidy-v1.3.1-arm64.apk | 图书接口适配主服务 + 批量删除崩溃修复 |
| v1.3.0 | 2026-11-30 20:34 | bb8ff57acf | 46418438028 | tidy-v1.3.0-arm64.apk | 图书子服务并入主服务 + 扫码设置完善 |
| v1.2.8-booksvc | 2026-11-30 16:14 | ee0d290026 | —（分支构建） | tidy-v1.2.8-booksvc-arm64.apk | ISBN 查书验证版（与 v1.2.7 并存安装，需单独配置查书服务地址） |
| v1.2.7 | 2026-11-29 15:37 | 41df65349c | 46238868834 | tidy-v1.2.7-arm64.apk | 组合图标角标加大 + 界面细节对齐 |
| v1.2.6 | 2026-11-28 19:28 | 3feffe6317 | 46140931510 | tidy-v1.2.6-arm64.apk | 图标视觉与界面细节修正 |
| v1.2.5 | 2026-11-28 16:22 | 40fadadfb1 | 46125511337 | tidy-v1.2.5-arm64.apk | 设置页信息如实 + 默认分类扩充 |
| v1.2.4 | 2026-11-28 12:05 | bdcd69850c | 46105945004 | tidy-v1.2.4-arm64.apk | 全新图标与家庭列表体验 |
| v1.2.3 | 2026-11-28 11:04 | 59c5942206 | 46101058911 | tidy-v1.2.3-arm64.apk | 创建假死与缩略图修复 |
| v1.2.2 | 2026-11-28 09:46 | e0f4a1c214 | 46094760380 | app-release.apk | 请求超时与默认书籍分类 |
| v1.2.1 | 2026-11-28 07:43 | 4218be406a | 46084110715 | app-release.apk | 首次启动崩溃修复 |
| v1.2.0 | 2026-11-28 02:04 | 4e64d8c81a | 46046632723 | app-release.apk | 真机启动卡死修复 |
| v1.1.3 | 2026-11-27 23:22 | b3fab4257a | 46024342194 | app-release.apk | 启动卡死根因修复（整包构建替代 split-per-abi） |
| v1.1.2 | 2026-11-27 19:54 | 2918daf2f7 | 45994256397 | app-arm64-v8a-release.apk | 灰屏问题诊断版（橙屏显示诊断信息） |
| v1.1.1 | 2026-11-27 17:22 | e7de94efc3 | 45973110962 | app-arm64-v8a-release.apk | 修复小米机型启动白屏（禁用 Impeller 回退 Skia） |
| v1.1.0 | 2026-11-27 16:01 | 7e241cef72 | 45962555772 | app-arm64-v8a-release.apk 等 3 架 | 品牌化版本：万物至简，生活 Tidy；applicationId 变更，与 v1.0.0 不能覆盖安装 |
| v1.0.0 | 2026-11-27 15:07 | 109caf4405 | 45956336006 | app-arm64-v8a-release.apk 等 3 架 | 首个版本：Flutter 客户端（基于 NestBack 改造）+ FastAPI NAS 后端 |

## 发版流程（当前）

1. 补 `CHANGELOG.md` 的 `## vX.Y.Z` 段落（**硬门禁**：CI 找不到段落直接红，无兜底文案）
2. bump `app/pubspec.yaml` `version: X.Y.Z+N`，提交推送
3. `python scripts/release.py X.Y.Z`（环境变量 `GITHUB_TOKEN`）——自动校验版本一致 → tag → Release → 构建 → 轮询 → 资产核对 → 台账自动回写
4. 服务端有改动时：NAS 重新拉镜像部署（`docker pull` 成功 + `/api/health` 返回 ok 才算发版完成；pull 报 manifest unknown 先查 build-image 最近 run 是否全绿——流水线末端的 verify-pullable 终验即为此设）

## 历史说明

- 2026-12-09 前，v1.0.0~v1.7.3 的 commit/run 记录散落在工作区 `_release_v17*.log`、`release_dispatch_v1*.py`、`v12*_release_watch.log` 与 `_old_releases.json`，现均已回填上表；原始日志文件仍保留可作旁证
- v1.3.8 无独立 GitHub Release（内容并入 v1.3.9），台账不单列
- v1.2.8-booksvc 在 feature 分支构建（不触发 main 的 CI 记录），故无 run 编号
- 早期版本（≤v1.1.3）为多架构产物，v1.1.1 起固定 arm64 单包
