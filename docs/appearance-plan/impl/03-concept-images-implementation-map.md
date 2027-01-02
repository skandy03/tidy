# 概念图实施映射：38 张逐页对照

> 基线 HEAD `e10c503`，v1.15.4+127（2026-12-31 核对）。概念图目录 `images/pages/`，规格以综合报告文字为准，图为氛围示意。
> 批次以总计划 V1–V5 为准（见 00 §10 索引）；下文 B1–B5 为早期编号，仅作历史参考，排期看 00。

## 1. home.webp 首页
- 现有：`pages/home_page.dart`（五 Tab 壳）、`pages/home/home_tab.dart`（814 行）、`home_sections/{today_summary,search_filter,house_top_bar,statistics_banner,empty_states}.dart`
- 差异：四格待办→条件胶囊；搜索 1dp 描边→tonal fill；工具条两行→一行；无常用空间区。
- 改：today_summary 输出改 `List<StatusPill>`（0 不生成）；search_filter decoration 去边；home_tab 组装顺序。详见 01/02 号文档。
- 批次 B1+B2。验收：0 不显红、3 秒找临期、Golden home 五场景更新。

## 2. list.webp 物品列表
- 现有：同 home_tab 列表区 + `widgets/item_card.dart`（916 行）、`widgets/item_thumbnail.dart`、`theme/card_density.dart`（舒适 40/紧凑 32）
- 差异：缩略图偏小、状态标记不统一、正常项有绿点（图误，勿学）。列表已是独立圆角卡无 Divider，勿重做。
- 改：card_density 舒适 thumbnailSize 40→60、紧凑 32→44，listMinHeight 同步；item_card 副标题收敛「空间·位置」+6dp 状态圆点、右侧数量胶囊；网格模式数量角标浮右上、下方≤2 行。
```dart
// card_density.dart（类 CardDensitySpec，无 radius 字段）
static const comfortable = CardDensitySpec(thumbnailSize: 60, cardSpacing: 12, listMinHeight: 92, gridTextPadding: 12, gridColumns: 2);
static const compact = CardDensitySpec(thumbnailSize: 44, cardSpacing: 8, listMinHeight: 68, gridTextPadding: 8, gridColumns: 3);
```
- 批次 B3（先真实数据验一屏件数）。验收：舒适一屏≥4 件、紧凑≥8 件、无图占位不塌。

## 3. detail.webp 物品详情
- 现有：`pages/item/item_detail_page.dart`（635 行）+ `detail_sections/{cover,summary_sections,category_fields,location_fields,quantity_fields,quantity_log,move_actions}.dart`、`widgets/item_documents_section.dart`
- 差异：无面包屑胶囊、无标题行步进器、空字段占位、底部操作不常驻。
- 改：cover 浮动圆钮半透明；标题行右加数量步进器（下限 1 不清零、serial 禁用，见 00 §1.2）；位置面包屑胶囊可点跳层（space_path.dart 派生）；三格数值区（价格/保修/状态中性）；档案分组空字段隐藏；附件横向条复用 item_documents_section；底部常驻栏主按钮按状态动态（借出中→登记归还）。
- 批次 B3。验收：首屏确认位置与状态、空字段不占屏、步进下限 1 不清零。

## 4. space.webp 空间
- 现有：`pages/space/space_tab.dart`（517 行）+ `space_sections/{space_cards,breadcrumb_browser,space_dialogs}.dart`
- 差异：列表目录感→2 列 Bento 拼贴；面包屑网格 aspect 1.0 溢出风险。
- 改：space_cards 顶层 2 列大卡（图标+名+件数胶囊+3 图拼贴，图源 allItemsSnapshot 按空间取最近 3 张）；无图罐体占位（brand_motif.dart）；breadcrumb_browser aspect 对齐主网格 0.78。
- 批次 B3。验收：360dp 无溢出、无图空间不塌、点拼贴进空间。

## 5. stats.webp 统计
- 现有：`pages/stats/stats_tab.dart`（970 行）、`stats_aggregation.dart`、`theme/data_palette.dart`
- 差异：无 hero 大数字、饼图图例分离、趋势无触摸标注、柱图网格线。
- 改：顶部 hero（总数 statNumber+总价值+日均人话翻译）；2×2 KPI；饼图扇区直接标注百分比（fl_chart PieChartSection title）；趋势 touch 标注峰值；柱顶圆角 6 去横向网格。生命周期进度条有口径才做。
- 批次 B3。验收：hero 数字与列表口径一致（不含回收站）、直接标注不重叠。

## 6. entry.webp 录入入口
- 现有：`pages/add/add_tab.dart`（573 行）、`entry_mode.dart`、`entry_defaults_store.dart`
- 差异：落点不明确、入口层级平。
- 改：顶部落点明示条「将存入 厨房·冰箱」（entry_defaults_store 读默认空间，可点改）；四入口大卡（拍照/扫码/AI/手动）图标+一句话说明；最近录入横滑。
- 批次 B2。验收：录入前可确认落点、改落点一次生效。

## 7. ai-chat.webp AI 对话录入
- 现有：`pages/add/ai_chat_page.dart`、`form_sections/ai_prefill.dart`、`domain/ai_prefill_snapshot.dart`
- 差异：结果纯文本、失败重打、无来源标记。
- 改：结构化确认卡（字段行可改、「AI 猜的」角标）；失败保留输入可重试；落点明示条同 entry；图片消息渲染缩略图非「[图片]」。
- 批次 B4。验收：确认卡字段与入库一致、失败不丢输入。

## 8. ai-vision.webp AI 识图
- 现有：`pages/add/ai_vision_scan_page.dart`、`form_sections/vision_flow.dart`
- 差异：死路已修（v1.13.15 M11，有图即显示识别键，勿重做）；无置信提示。
- 改：结果先出结构化确认卡+置信低字段标记；phase 枚举防死路回归；重识别保留原图。
- 批次 B4。验收：任意路径可达识别、取消不丢图。

## 9. scanner.webp 扫码
- 现有：`pages/add/barcode_scanner_page.dart`、`services/barcode_service.dart`
- 差异：取景框装饰（无 scanWindow）、无连扫计数、手电状态写死。成功触觉已落地（v1.15.4 W4，勿重做）。
- 改：设 scanWindow 与框对齐；已扫计数+最近一条；手电图标绑真实状态；手动短码入口常驻。
- 批次 B2。验收：框外条码不触发、连扫计数准。

## 10. shopping.webp 购物清单
- 现有：`pages/home/shopping_list_page.dart`、`shopping_scope.dart`、`restock_page.dart`
- 差异：完成态弱、无运行总价。
- 改：已购划线+变淡+沉底；底部运行总价（money_format.dart，未定价显示「—」不计入并标注件数）；数量步进。
- 批次 B1。验收：总价与勾选同步、未定价不假 ¥0.00。

## 11. loans.webp 借出
- 现有：`pages/loan/loan_list_page.dart`、`loan_detail_page.dart`、`loan_create_sheet.dart`
- 差异：逾期编码反转（越急越弱）、无逾期天数。
- 改：逾期置顶+红色「逾期 N 天」角标；借给谁/借出/应还三行；登记归还主按钮；损坏归还核销入口。
- 批次 B1。验收：逾期天数与日期差一致。

## 12. inventory.webp 盘点
- 现有：`pages/inventory/{inventory_list_page,inventory_session_page,inventory_check_page}.dart`、`providers/inventory_provider.dart`
- 差异：逐件核对整页 spinner 丢滚动、无数量对账/备注。
- 改：乐观更新局部刷新保滚动；进度条已盘/总数；差异标记（少 N/多 N）+备注入口；取消保留已完成。
- 批次 B4。验收：核对不丢位置、差异可表达。

## 13. settings.webp 设置
- 现有：`pages/profile/profile_tab.dart`、`utils/settings_search.dart`
- 差异：层级深、无搜索入口显性化、简洁模式缺位。
- 改：设置搜索已存在，只扩条目表覆盖（现仅通用 6 项）；分组外观/家庭/提醒/数据/关于；简洁模式新建（隐藏高级项，搜索不受限）。
- 批次 B4。验收：搜索直达设置项。

## 14. login.webp 登录连接
- 现有：`pages/profile/server_connection_page.dart`、`server_settings_page.dart`
- 差异：品牌基本已回位、连接状态已真实三态（勿重做）；残留两处 dns 图标、进页不自动复检、无过期降级。
- 改：dns 图标收尾；进页自动复检+验证过期降级；扫码连接入口；重签升级引导前置到旧版可达处。
- 批次 B2。验收：服务器关时不显已连接。

## 15. dark-home.webp 深色首页
- 现有：`theme/app_theme.dart`（231 行）、`app_colors.dart`
- 差异：深色占位面不可见、状态色深色对比未核。
- 改：暖深灰绿 #121512/#1E221E 不用纯黑；状态色深色值逐个算对比≥4.5；占位面提亮一档；照片不加滤镜。
- 批次 B1（随首页批）。验收：深色逐页截图无白块。

## 16. empty-skeleton.webp 空状态与骨架
- 现有：`widgets/empty_state_view.dart`、`error_state_view.dart`、`home_sections/empty_states.dart`；骨架无
- 差异：空状态不分型、无骨架。
- 改：五型空状态（首次/筛选/搜索/空间/全部妥当）文案与动作分开；骨架只加首载三处（首页列表/详情/统计），常驻内容不闪。
- 批次 B2。验收：每型空状态有下一步动作。

## 17. filter-sheet.webp 筛选抽屉
- 现有：`home_sections/search_filter.dart` 筛选面板、`widgets/filter_chip.dart`
- 差异：面板占首屏、chip 选中三套语言。
- 改：分类/标签移底部抽屉（各单选 String?、即时生效）；chip 选中统一 primaryContainer+primary 边框；已选计数+查看 N 件。
- 批次 B2（工具条合并批）。验收：同条件同结果。

## 18. multi-select.webp 多选
- 现有：`home_sections/batch_actions.dart`、`space_sections/batch_actions.dart`
- 差异：顶栏/底栏规范不一。
- 改：顶部「已选 N 件」+退出；底部固定操作栏；危险进更多二次确认；选中态统一边框+勾选。
- 批次 B2。验收：两处多选同规范。

## 19. edit-form.webp 编辑表单
- 现有：`pages/add/item_form_page.dart` + `form_sections/{basic_fields,quantity_fields,ai_prefill,submit_flow}.dart`
- 差异：AI 预填无来源、空字段全展开、逐件数量假编辑（v1.15.4 已修只读，核对）。
- 改：预填字段来源小标记可撤销；空字段收「补充信息」；必填真实校验不静默填首空间。
- 批次 B4。验收：预填来源可见、覆盖可撤销。

## 20. order-import.webp 订单导入
- 现有：`pages/add/order_import_page.dart`、`order_batch_preview_page.dart`、`order_csv_mapping_page.dart`
- 差异：大卡逐行、无状态筛选、无效行假绿。
- 改：紧凑行+状态筛选胶囊（可导入/需确认/已跳过）；无效行标红原因；CSV 映射结果预览、重复角色报错。
- 批次 B4。验收：100 行可快速筛查、无效不静默丢。

## 21. label-print.webp 标签打印
- 现有：`pages/qr/qr_label_page.dart`、`qr_print_center_page.dart`、`widgets/qr_label_card.dart`、`thermal_label_card.dart`
- 差异：绑码中禁用输出已成（勿重做）；失败态无常驻状态行。
- 改：三态常驻状态行+重试绑码；失败态打印/分享二次确认不硬禁（离线深链可用）；预览与实物尺寸一致；校准入口。
- 批次 V3。验收：绑码中不可用、失败态二次确认。

## 22. recycle.webp 回收站
- 现有：空间体系内 recycle/trash 类型（space_tab/breadcrumb 内），无独立页
- 差异：无剩余天数、自动清理无告知。
- 改：独立入口或空间内专区；剩余天数倒计时（需服务端暴露 deleted_at）；恢复/彻底删除二次确认；与 v1.15.4 purge 修复同批验收。
- 批次 B2。验收：倒计时与服务端清理一致。

## 23. family.webp 家庭成员与动态
- 现有：`pages/profile/house_members_page.dart`、`family_activity_page.dart`、`widgets/member_avatar.dart`
- 差异：动态无操作者名（已修核对）、角色标识弱。
- 改：操作者名已显示（勿重做，且 summary 已含名勿再加前缀）；删 target_name 错误兜底、层级与颜色回正；成员角色胶囊；邀请入口。
- 批次 B4。验收：每条动态可溯源。

## 24. reminders.webp 提醒中心
- 现有：`pages/notification/notification_page.dart`、`profile/reminder_settings_page.dart`、`services/notification_service.dart`
- 差异：设置层级倒置（总开关在第三卡）、通知无分组。
- 改：中心按过期/临期/逾期分组未读圆点直达筛选；设置总开关与权限置顶；通知 BigText+分组。
- 批次 B4。验收：点通知直达对应筛选。

## 25. declutter.webp 断舍离
- 现有：`pages/stats/declutter_page.dart`
- 差异：「留着」可撤销已成（勿重做）；移入回收站无撤销、闲置依据不显。
- 改：候选卡闲置天数+上次使用；移入补 SnackBar 撤销（复用恢复路径）；不含回收站口径。
- 批次 B4。验收：误操作可撤销。

## 26. share-card.webp 分享卡
- 现有：无独立分享卡（出口为 PDF/标签）
- 标注：**新建**。`widgets/` 新增 share_card.dart，RepaintBoundary 导出 PNG：照片+名称+位置+短码二维码+罐体母题。
- 批次 B5。验收：导出图清晰、短码可扫。

## 27. onboarding.webp 首次引导
- 现有：`widgets/no_house_guide_view.dart`、零家庭恢复入口
- 差异：空状态一键建房不可达新家庭。
- 改：建家→一键常用房间→连接服务器分流三步；零家庭恢复/导入入口常驻可见。
- 批次 B2。验收：新装到第一件物品≤4 步。

## 28. search.webp 搜索
- 现有：home 搜索栏内联筛选，无独立搜索页
- 差异：无历史、无分组结果。
- 改：不新建页（定版）；现有列表按命中类型分段（名称/位置/标签/备注）、历史 chip 复用已有数据、无结果兜底扫码。
- 批次 B4。验收：短码输入直达详情。

## 29. item-history.webp 物品历史
- 现有：`detail_sections/quantity_log.dart`、家庭动态
- 差异：数量日志与借还移动分散。
- 改：详情内时间线合并添加/移动/借还/数量，带操作者；分页加载。
- 批次 B4。验收：时间线与服务端日志一致。

## 30. duplicate.webp 疑似重复
- 现有：`widgets/duplicate_check.dart`
- 差异：关闭/返回等于仍要添加。
- 改：并排对比新旧；合并数量/仍要添加/取消三选，关闭=取消。
- 批次 B1。验收：误关不产生重复。

## 31. move-picker.webp 移动选择器
- 现有：`widgets/space_target_selector.dart`、`detail_sections/move_actions.dart`
- 差异：树深找寻慢。
- 改：面包屑+最近使用+搜索空间；目标件数预览；跨家庭移动二次确认。
- 批次 B4。验收：三层空间两步到达。

## 32. categories.webp 分类标签管理
- 现有：`pages/profile/category_manager_page.dart`、`tag_manager_page.dart`、`attribute_manager_page.dart`、`widgets/category_icon.dart`
- 差异：无使用计数、删除影响不显、图标占位多。
- 改：行内使用计数；删除前影响数确认；图标表补齐非复合分类查找。
- 批次 B4。验收：删除影响数准确。

## 33. backup.webp 备份恢复
- 现有：`pages/profile/backup_guide_page.dart`、`backup_transfer_page.dart`、`services/settings_backup_service.dart`
- 差异：指南已含 documents/、危险分区已成（勿重做）；本机设置恢复零确认、明文 Key 警告位置靠后。
- 改：本机设置恢复 danger 确认；密钥警告前置；上次备份状态卡。
- 批次 B2。验收：按指南备份可完整恢复附件。

## 34. ai-settings.webp AI 设置
- 现有：`pages/profile/ai_settings_page.dart`、`ai_provider_detail_page.dart`、`ai_model_edit_page.dart`、`family_ai_card.dart`
- 差异：模型 type 丢失（已修核对）、诊断测错源。
- 改：模型卡 type 保留；测试连接测当前源并显结果；识别偏好开关；Key 掩码。
- 批次 B4。验收：开卡保存不丢 type。

## 35. permission.webp 权限被拒
- 现有：扫码三处插件默认错误面
- 差异：无说明无替代路径。
- 改：统一权限页组件：为什么需要+去设置+手动输入替代；通知/闹钟同构。
- 批次 B2。验收：拒权限后仍可完成任务。

## 36. offline.webp 离线同步
- 现有：无离线队列与指示（产品缺口）
- 标注：**新建**（需服务端/本地队列设计）。先做只读离线缓存+横幅，写队列后置。
- 批次 B5。验收：断网可看已缓存、状态明示。

## 37. expiry-calendar.webp 临期日历
- 现有：`pages/home/expired_items_page.dart` 列表，无日历
- 标注：**新建视图**。月历热力点（expiry_filter 派生）+选中日列表，复用过期页数据。
- 批次 B5。验收：日历计数与列表一致。

## 38. widget-notification.webp 小组件与通知
- 现有：通知服务有，桌面小组件无
- 标注：通知样式改造 B4（单色图标/BigText/分组）；小组件**新建** B5（Android AppWidget 临期计数+快捷扫码）。
- 验收：通知分组正确、小组件计数与首页胶囊一致。

## 汇总
- 现有页面改造 33 张、新建 5 张（share-card、offline、expiry-calendar、widget 部分、recycle 独立入口）。
- 顺序以总计划 V1→V5 为准。每批更新 Golden 并真机验收，不混批。

## 点检修订（2026-12-31，对照 HEAD e10c503）

本文写于 impl/04-11 之前，多处已被后续核对推翻，以总计划 00 与 04-11 为准：
- 【修订】批次 B1-B5 已废弃，统一映射总计划 V1-V5（见 00 §10 索引）；本文批次仅作历史参考。
- 【修订】§2 card_density 代码段错误：类名 CardDensitySpec、字段 thumbnailSize/cardSpacing/listMinHeight/gridTextPadding/gridColumns，无 radius 字段；舒适 40→60、紧凑 32→**44**（非 42，与 00/04 一致），且 listMinHeight 须同步。列表已无 Divider，删「去 Divider」。
- 【修订】§3 步进清零入桶与定版冲突：步进下限 1 不清零（00 §1.2、impl/04 §2.2）。
- 【修订】已落地勿重做：§8 识图死路已修（M11）、§9 扫码触觉已落地（W4）、§14 登录品牌与真实三态基本已成、§21 标签绑码中禁用已成（失败态二次确认非硬禁）、§23 动态操作者名已显、§25 断舍离留着可撤销已成、§33 备份清单已含 documents/、§13 设置搜索已存在。各节差异描述按 00 §2 销账表修正后使用。
- 【修订】§28 搜索独立页与定版冲突：不新建页，现有列表按命中分段（impl/10 §4）。
- 【修订】§17 筛选抽屉「多选」错误：分类/标签均为单选（String?），抽屉即时生效（impl/02）。
- 【核对无误】38 张文件路径与行数抽查属实（item_card 916、detail 635、space_tab 517、stats_tab 970、add_tab 573、app_theme 231）；新建 5 张判断与总计划一致。

## 点检修订二（2026-12-31）

过期差异已落回各节正文（§2 代码段、§3 步进、§8/9/13/14/17/21/23/25/28/33 已落地与定版），批次统一指向总计划 V1–V5。
