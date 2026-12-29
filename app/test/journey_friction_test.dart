// v1.13.14 第 2 项（P1，§3-A）：首启 / 建家庭 / 录入 / 备份 四处旅程摩擦。
//
// 这一组是「旅程契约」：不测渲染，只钉住四处会让新用户卡住的行为契约——
// 1) 首启地址探测：每敲一个字都打请求 + 探测失败被当成「已初始化」（误导首用户以为注册被关）；
// 2) 备份页：非屋主点了没反应也不解释；
// 3) 录入成功提示：只说「已添加」，不说存到哪（不知道有没有选错空间）；
// 4) 空间空态：新家庭只有「点 + 添加空间」，缺一键建客厅/厨房；
// 5) 无家庭引导：主按钮是「扫邀请码加入」，新注册用户容易卡在无家可归。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  String readRel(String rel) {
    final f = File(rel);
    if (!f.existsSync()) {
      fail('文件不存在：$rel');
    }
    return f.readAsStringSync();
  }

  /// 压平空白，便于跨缩进断言按钮顺序。
  String flat(String src) => src.replaceAll(RegExp(r'\s+'), ' ');

  test('首启地址探测：防抖 400ms + 代次守卫 + 失败明确文案', () {
    final src = readRel('lib/pages/profile/server_settings_page.dart');
    // 防抖：onChanged 不再直接探测
    expect(src, contains('_scheduleProbe()'));
    expect(src, contains('Timer(const Duration(milliseconds: 400), _probeInitialized)'));
    expect(src, isNot(contains("                      _probeInitialized();\n                    },")));
    // 代次守卫：旧响应不覆盖新输入
    expect(src, contains('final gen = ++_probeGen;'));
    expect(src, contains('if (!mounted || gen != _probeGen) return;'));
    // 失败不再误报「已初始化」
    expect(src, isNot(contains('      result = true;\n    }\n    if (!mounted) return;')));
    expect(src, contains('_probeError = result == null'));
    expect(src, contains('无法连接服务器，请检查地址'));
    // 文案：注册模式优先展示探测失败原因
    expect(src, contains('if (_probeError != null) return _probeError!;'));
    // 定时器随页面销毁释放
    expect(src, contains('_probeDebounce?.cancel();'));
    expect(src, contains("import 'dart:async';"));
  });

  test('备份页：非屋主看到解释卡（原因 + 替代路径）', () {
    final src = readRel('lib/pages/profile/backup_transfer_page.dart');
    expect(src, contains('if (!canRestore) _buildOwnerOnlyNotice(context)'));
    expect(src, contains('Widget _buildOwnerOnlyNotice(BuildContext context)'));
    expect(src, contains('服务器备份与恢复仅屋主可操作'));
    expect(src, contains('只读快照'));
    expect(src, contains('转让屋主身份'));
  });

  test('录入成功提示：带空间路径', () {
    final src = readRel('lib/pages/add/form_sections/submit_flow.dart');
    expect(src, contains('formatSpacePath(savedSpaceProvider.spaces, _selectedSpaceId'));
    expect(src, contains("separator: ' / '"));
    expect(src, contains(r'已存入 $savedLocation'));
    expect(src, contains('已添加「\$savedName」× \$savedQty，已存入 \$savedLocation'));
    // 宿主库须引入公共路径实现
    final host = readRel('lib/pages/add/item_form_page.dart');
    expect(host, contains("import '../../utils/space_path.dart';"));
  });

  test('空间空态：一键建客厅 / 厨房', () {
    final src = readRel('lib/pages/space/space_sections/breadcrumb_browser.dart');
    expect(src, contains("actionLabel: '一键建客厅和厨房'"));
    expect(src, contains('onAction: () => _quickCreateRooms(context)'));
    expect(src, contains('Future<void> _quickCreateRooms(BuildContext context) async'));
    expect(src, contains("const ['客厅', '厨房']"));
    // v1.13.15 M2：建房带 parentId（建在当前层级）
    expect(src, contains('houseId: houseId, name: name, parentId: parentId'));
    expect(src, contains('已建好「客厅」「厨房」'));
    // 失败要可感知
    expect(src, contains(r'创建失败：${e.message}'));
    // ApiException 来自宿主库导入
    final host = readRel('lib/pages/space/space_tab.dart');
    expect(host, contains("import '../../api/api_client.dart';"));
  });

  test('无家庭引导：创建家庭升为主按钮并排首位', () {
    final src = flat(readRel('lib/widgets/no_house_guide_view.dart'));
    expect(src, contains('FilledButton.icon( onPressed: () => _createHouse(context)'));
    expect(src, contains('OutlinedButton.icon( onPressed: () => _scanJoin(context)'));
    expect(src, contains('OutlinedButton.icon( onPressed: () => _inputJoin(context)'));
    // 主按钮（创建）必须排在两个加入入口之前
    final iCreate = src.indexOf('FilledButton.icon( onPressed: () => _createHouse(context)');
    final iScan = src.indexOf('OutlinedButton.icon( onPressed: () => _scanJoin(context)');
    expect(iCreate, lessThan(iScan), reason: '创建家庭应排在扫码加入之前');
    expect(
      src.indexOf('onPressed: () => _inputJoin(context)'),
      greaterThan(iScan),
      reason: '输入邀请码仍在扫码之后',
    );
  });
}
