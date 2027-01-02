# 12 覆盖审计与补漏计划

> 基线 HEAD `e10c503` v1.15.4+127，2026-12-31 只读枚举核对。方法：枚举 `app/lib/pages` 全部文件，逐个在 impl/00–11 与综合报告中检索文件名提及，再人工判定深度。静态核对，未编译、未真机。

## 1. 覆盖账本

| 类别 | 数量 | 说明 |
|---|---|---|
| pages 文件总数 | 88 | 其中 sections 子文件 27、纯逻辑/存储 5、死页 1 |
| 视觉页面/表面 | 约 55 | 含五 Tab、子页、sheet |
| 计划专门覆盖 | 约 38 | impl/01–11 有文件级代码段 |
| 部分覆盖（仅提及/顺带） | 约 12 | 见 §3 |
| 未覆盖视觉页 | 11 | 见 §2，全部补计划 |
| 纯逻辑（不需外观计划） | 5 | entry_defaults_store、entry_mode、item_template_store、shopping_scope、stats_aggregation |
| 死页 | 1 | test_notification_page.dart（79 行，无引用，建议删除而非改版） |
| widgets | 40 | 零提及 20 个，多为小组件，见 §4 |
| 概念图 | 42 | 主流程覆盖，§2 页面均无概念图 |

结论：主流程覆盖完整，缺口集中在设置子页群与盘点任务流。它们不影响 V1/V2，但 V3 排期时若不补，会出现「新首页配旧设置页」的割裂。

## 2. 未覆盖页面修改计划（11 页）

统一纪律：不新建视觉语言，只对齐已定版规格——无描边 tonal 输入、卡片信息上限、状态圆点、空状态分型、主题八类、危险操作二次确认。每页独立小批，归 V3 补缺版后段（V3-9 设置子页群、V3-10 盘点任务流），不阻塞 V1/V2。

### 2.1 inventory_list_page.dart（504 行，分工盘点任务列表）→ V3-10
- 改什么：任务卡信息上限（标题/截止/进度一状态）、逾期截止红色圆点、空状态分型（无任务引导新建）、新建任务 FAB 留白 88。
- 代码要点：卡片复用 item_card 的色阶与圆角 token；进度条用 progress 主题（V1-1 落地后）；截止文案复用借出天数纯函数口径。
- 验收：空/有任务/逾期三态 Golden；新建后列表即时刷新不整页 spinner。

### 2.2 inventory_session_page.dart（288 行，盘点任务详情/差异）→ V3-10
- 改什么：差异行状态编码（多/少/一致，少=warning 圆点、多=中性、一致无标记）、与上一期对比区灰字元数据行、关闭任务危险确认。
- 代码要点：差异计数本地派生，与 impl/07 盘点乐观更新同口径；关闭后只读态按钮隐藏而非禁用报错。
- 验收：三类差异各一例真机核对；关闭后不可再改。

### 2.3 barcode_settings_page.dart（1098 行，商品扫码设置）→ V3-9
- 改什么：全仓最大设置页，主/备源 segmented 走主题、诊断结果人话化（与 impl/10 AI 诊断同规格）、Key 输入框 tonal 化且默认遮蔽、测试按钮状态三态。
- 代码要点：先拆 sections 再改外观，避免 1098 行单文件大改；诊断测对源（主源测主源），结果不回显 Key。
- 验收：主备切换、诊断成功/失败、Key 不回显；深色一遍。

### 2.4 book_barcode_settings_page.dart（386 行，图书扫码设置）→ V3-9
- 改什么：与 2.3 同规格对齐；「本机免 Key 兜底」开关层级与说明灰字行；数据源卡信息上限。
- 验收：与商品扫码页并排截图，规格一致。

### 2.5 category_edit_page.dart（555 行，编辑分类）→ V3-9
- 改什么：图标/颜色选择器与 A2 色板对齐（深色双档）、属性绑定空列表可保存（历史回归点）、删除影响数同 impl/10 口径。
- 代码要点：颜色选项只给达标色表，不给自由取色；绑定为空不报错。
- 验收：空绑定保存成功；深色下图标可辨。

### 2.6 space_edit_page.dart（625 行，添加/编辑空间）→ V3-9
- 改什么：基本信息/外观分组与详情档案分组同规格、封面图选择与 Bento 拼贴口径一致、无图罐体占位预览、未保存守卫。
- 验收：新建空间后 Bento 卡即时呈现；改名后面包屑同步。

### 2.7 house_manager_page.dart（616 行，家庭管理）→ V3-9
- 改什么：家庭卡当前态标记（中性勾选不用 success 绿）、切换反馈、创建家庭入口、危险区（退出/解散）二次确认与 impl/08 一致。
- 验收：切换后首页数据刷新且无串家残留；当前家庭可辨。

### 2.8 about_app_page.dart（283 行，关于应用）→ V3-9
- 改什么：罐体母题、版本号等宽数字、检查更新三态（最新/有新版/失败人话）、开源许可入口（目前缺失，产品决策）。
- 验收：三态各一例；版本与发版台账一致。

### 2.9 ai_provider_edit_page.dart（192 行，添加自定义提供商）→ V3-9
- 改什么：表单 tonal 输入、地址校验人话错误、保存后直达详情并可测试（impl/10 诊断入口）。
- 验收：非法地址不保存且说明原因；Key 不回显。

### 2.10 image_gc_page.dart（316 行，图片清理）→ V3-9
- 改什么：清理前预览清单与总大小、危险确认写明不可恢复、结果人话汇总、空状态（无可清理）。
- 代码要点：删除走 danger_confirm_dialog 统一组件；清理中进度不整页 spinner。
- 验收：预览数与实际删除数一致；取消不删。

### 2.11 fallback_page.dart（77 行，未知路由/失效链接）→ V1 顺带
- 改什么：罐体母题空状态、返回首页主按钮、失效链接说明人话。改动极小，随 V1-5 空状态分型同批。
- 验收：深链失效与未知路由各触发一次。

### 2.12 sections 零提及三件（随宿主页同批，不单独排期）
- slide_actions.dart（159 行，首页滑动操作）：滑动底色与状态色对齐，删除红只用于删除。
- statistics_banner.dart（194 行，首页统计横幅）：与 V2-4 hero 口径统一，避免首页与统计页数字打架；若与胶囊行重复，评估下线。
- item_actions.dart（252 行，空间内物品操作）：与多选模式操作栏同规格。
- location_fields.dart（106 行，详情位置字段）：随 V2-2 面包屑胶囊同批。
- submit_flow.dart（602 行，录入提交流）：纯逻辑为主，只核对失败提示文案与重试入口，随 V3-1。

## 3. 部分覆盖（仅提及，需实施时顺带核对）

order_csv_mapping_page、order_import_page（impl/07 只覆盖预览，映射页结果预览缺失）、restock_page（补货页，归购物同批）、loan_create_sheet、loan_detail_page（归借出批）、ai_model_edit_page、attribute_manager_page、qr_print_center_page、space_hierarchy_page、low_stock/pending_value/total_value 三个统计子页（归 V2-4，列表规格与主列表一致）、expired_items_page（归胶囊直达验收）。
处理：不单独写实施文档，在对应批次验收清单加一行「顺带核对本页规格一致」，发现大改再拆批。

## 4. widgets 零提及 20 个

多为小组件，随宿主页自动受益于主题八类。需单独核对的四个：photo_preview（全屏看图，深色底与手势）、thermal_pairing_sheet（蓝牙配对，权限面与 impl/11 对齐）、owner_transfer_confirm_dialog（危险确认统一）、upgrade_guide_card（升级引导时机，旧版用户可见性）。其余（app_section_title、batch_feedback、calibration_scale、family_barcode_card、highlight_text、icon_round_button、item_maintenance_section、list_layout_toggle、model_dropdown_item、reorder_item_proxy、section_card_header、slidable_action_button、two_line_dropdown_item、budgeted_file_image）归主题批顺带核对。

## 5. 计划缺陷清单（总体）

1. **设置子页群整体缺席**：原计划只覆盖设置首页，11 页子页无计划——本文件 §2 已补，归 V3-9。
2. **盘点只覆盖执行页**：任务列表/详情流缺失——§2.1/2.2 已补，归 V3-10。
3. **概念图与计划不对齐**：42 张图无 §2 页面，实施时以文字规格为准，不必补图。
4. **死页未清理**：test_notification_page 无引用，建议 V1 顺带删除，减少误改面。
5. **统计横幅与 hero 重复风险**：statistics_banner 与 V2-4 可能重复呈现，实施 V2 前先裁决保留或下线。
6. **验收覆盖盲区**：Golden 场景未含设置子页，V3-9 每页至少加一场景。
7. **工时未估**：V3-9 约 3–4 天、V3-10 约 1–2 天（静态估计，真机验收另计）。

## 6. 批次归属汇总

- V1 顺带：fallback_page、删死页。
- V2 同批：location_fields、statistics_banner 裁决、统计三子页。
- V3-9 设置子页群：2.3–2.10 共 8 页。
- V3-10 盘点任务流：2.1、2.2。
- 不做：纯逻辑 5 文件外观、概念图补绘。
