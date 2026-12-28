import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/house_provider.dart';

/// v1.13.8 第 6 项：权限默认 fail-closed + 客户端版本头。
void main() {
  test('无家庭时 canEdit/isOwner 默认 false，客户端版本头为 1.13.13', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    final provider = HouseProvider(api);
    expect(provider.canEdit, isFalse);
    expect(provider.isOwner, isFalse);
    expect(ApiClient.clientVersion, '1.13.13');
  });

  // v1.13.9 第 7 项：零家庭用户必须能进备份页的恢复入口（服务端 v1.13.8 已放行零家庭导入，
  // 但客户端 fail-closed 后整段隐藏 → 恢复场景在 App 内无入口）。
  test('无家庭时 canRestoreEntry 为 true（恢复入口可见），屋主语义不受影响', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    final provider = HouseProvider(api);
    expect(provider.canRestoreEntry, isTrue);
    // 写侧仍按 isOwner 关闭（零家庭不代表可导出）
    expect(provider.isOwner, isFalse);
  });
}
