import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tidy/api/api_client.dart';
import 'package:tidy/providers/house_provider.dart';

/// v1.13.8 第 6 项：权限默认 fail-closed + 客户端版本头。
void main() {
  test('无家庭时 canEdit/isOwner 默认 false，客户端版本头为 1.13.8', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient.instance;
    final provider = HouseProvider(api);
    expect(provider.canEdit, isFalse);
    expect(provider.isOwner, isFalse);
    expect(ApiClient.clientVersion, '1.13.8');
  });
}
