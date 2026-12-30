import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync();

void main() {
  test('v1.15.0 R24①：附件区加载失败给错误态 + 重试，且 busy 时禁用菜单', () {
    final src = _read('lib/widgets/item_documents_section.dart');
    expect(src.contains('String? _loadError;'), isTrue);
    expect(src.contains("_loadError = '加载附件失败"), isTrue);
    expect(src.contains("child: const Text('重试')"), isTrue);
    expect(src.contains('enabled: !_busy'), isTrue);
    expect(src.contains("Text('分享')"), isTrue);
    expect(src.contains("tooltip: '分享'"), isTrue);
    expect(src.contains("Icons.ios_share_outlined"), isTrue);
  });

  test('v1.15.0 R24②：维护区独立重试 + 按钮 48dp 命中区', () {
    final src = _read('lib/widgets/item_maintenance_section.dart');
    expect(src.contains('_load({bool retrying = false})'), isTrue);
    expect(src.contains('_load(retrying: true)'), isTrue);
    expect(src.contains("Text('重试')"), isTrue);
    expect(src.contains('minimumSize: const Size(0, 48)'), isTrue);
  });

  test('v1.15.0 R24③：Key 默认遮蔽可切明文；测试前提示已保存配置', () {
    final src = _read('lib/widgets/family_barcode_card.dart');
    expect(src.contains('bool _obscureKeys = true;'), isTrue);
    expect(src.contains('obscureText: _obscureKeys'), isTrue);
    expect(src.contains("tooltip: _obscureKeys ? '显示 Key' : '隐藏 Key'"), isTrue);
    expect(src.contains("Text('测试使用已保存的配置')"), isTrue);
    expect(src.contains("Text('保存并测试')"), isTrue);
  });

  test('v1.15.0 R24④：快照导出防抖 + 空范围提示（全家庭 / 单空间）', () {
    final backup = _read('lib/pages/profile/backup_transfer_page.dart');
    expect(backup.contains('bool _isExportingSnapshot = false;'), isTrue);
    expect(backup.contains('if (_isExportingSnapshot) return;'), isTrue);
    expect(backup.contains('该家庭还没有物品，暂无可导出的快照'), isTrue);

    final space = _read('lib/pages/space/space_hierarchy_page.dart');
    expect(space.contains('bool _isExportingSnapshot = false;'), isTrue);
    expect(space.contains('if (_isExportingSnapshot) return;'), isTrue);
    expect(space.contains('暂无可导出的快照'), isTrue);
  });

  test('v1.15.0 R24⑥：统计导出加载态/防抖 + 临时文件回收 + 属性读取进 try', () {
    final tv = _read('lib/pages/stats/total_value_items_page.dart');
    expect(tv.contains('bool _isExporting = false;'), isTrue);
    expect(tv.contains('if (_isExporting) return;'), isTrue);
    expect(tv.contains('await file.delete()'), isTrue);

    final ls = _read('lib/pages/stats/low_stock_items_page.dart');
    expect(ls.contains('bool _isExporting = false;'), isTrue);
    expect(ls.contains('if (_isExporting) return;'), isTrue);
    expect(ls.contains('await file.delete()'), isTrue);
    // 属性读取与文件生成必须在 try 内（原来异常逃逸）
    expect(ls.contains('v1.15.0 R24⑥：属性读取与文件生成一并放进 try'), isTrue);
  });

  test('v1.15.0 R24⑦：配额字段级错误 + 实时刷新 + 负剩余不再出现', () {
    final src = _read('lib/pages/profile/family_ai_card.dart');
    expect(src.contains('onChanged: (_) => setState(() {}),'), isTrue);
    expect(src.contains("error: _quotaValid() ? null"), isTrue);
    expect(src.contains('已超出上限'), isTrue);
    expect(src.contains('今日额度已用完'), isTrue);
    // 旧的 clamp 写法不应再残留
    expect(src.contains('.clamp(0, q)'), isFalse);
  });

  test('v1.15.0 R24⑨：搬家箱两步写失败给汇总 + 打印箱号预设标签纸', () {
    final space = _read('lib/pages/space/space_hierarchy_page.dart');
    expect(space.contains('箱号 \$generated 已生成，但标记搬家箱失败'), isTrue);
    expect(space.contains("initialPaper: '60x50'"), isTrue);

    final print = _read('lib/pages/qr/qr_print_center_page.dart');
    expect(print.contains('final String? initialPaper;'), isTrue);
    expect(print.contains('_paper = widget.initialPaper!;'), isTrue);
  });

  test('v1.15.0 R24⑩：订单三态补文字 + 图标胶囊', () {
    final src = _read('lib/pages/add/order_batch_preview_page.dart');
    expect(src.contains('_buildRowStateChip'), isTrue);
    expect(src.contains("'就绪'"), isTrue);
    expect(src.contains("'缺字段'"), isTrue);
    expect(src.contains("'跳过'"), isTrue);
    expect(src.contains('Icons.check_circle_outline'), isTrue);
    expect(src.contains('Icons.error_outline'), isTrue);
  });

  test('v1.15.0 R24⑪：CSV 跳过行确认前可见 + 导入后可查看全部', () {
    final svc = _read('lib/services/import_export_service.dart');
    expect(svc.contains('final List<String> errorLines;'), isTrue);
    expect(svc.contains('errorLines: plan.errors.map'), isTrue);

    final backup = _read('lib/pages/profile/backup_transfer_page.dart');
    expect(backup.contains('_showCsvSkipPreview'), isTrue);
    expect(backup.contains('_showImportErrors'), isTrue);
    expect(backup.contains("child: Text('查看全部 \${_importErrors.length} 条')"), isTrue);
    expect(backup.contains('pageSize = 20'), isTrue);
  });
}
