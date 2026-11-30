import 'dart:convert';

/// Compile-time switches for the standalone book validation build.
///
/// Merge day: set [kUseBookService] to false and inject BookMainTransport
/// (ApiClient.instance) instead of BookHttpTransport. No other call site changes.
const bool kUseBookService = true;

const String kBookGuardMessage = '查书服务未配置，请到「我的 → 扫码设置」填写查书服务地址';
const String kBookUnavailableMessage = '查书服务未连接，可手动填写';

/// Data sources understood by booksvc. Order here is display order in settings.
const List<String> kBookSources = [
  'douban',
  'showapi',
  'isbnwork',
  'juhe',
  'google',
  'openlibrary',
];

const Map<String, String> kBookSourceLabels = {
  'douban': '豆瓣',
  'showapi': 'ShowAPI 1626-1',
  'isbnwork': 'isbn.work',
  'juhe': '聚合数据 726',
  'google': 'Google Books',
  'openlibrary': 'OpenLibrary',
};

/// Key field names. Keyless sources (douban/openlibrary) are absent.
/// Names match booksvc/app/request_config.py exactly - keep in sync.
const Map<String, String> kBookSourceKeyField = {
  'showapi_appid': 'ShowAPI AppId',
  'showapi_secret': 'ShowAPI Secret',
  'isbnwork_key': 'isbn.work Key',
  'juhe_key': '聚合数据 Key',
  'google_key': 'Google Books Key',
};

/// The JSON object sent in the `X-Book-Config` request header.
class BookSourceConfig {
  final Map<String, bool> enabled;
  final Map<String, String> keys;

  const BookSourceConfig({required this.enabled, required this.keys});

  factory BookSourceConfig.defaults() {
    return BookSourceConfig(
      // All sources on by default with blank keys -> booksvc falls back to
      // the keys configured in the NAS compose file. The user can untick
      // sources here, matching behaviour before this setting existed.
      enabled: {
        'douban': true,
        'showapi': true,
        'isbnwork': true,
        'juhe': true,
        'google': true,
        'openlibrary': true,
      },
      keys: {
        'showapi_appid': '',
        'showapi_secret': '',
        'isbnwork_key': '',
        'juhe_key': '',
        'google_key': '',
      },
    );
  }

  factory BookSourceConfig.fromJson(Map<String, dynamic> json) {
    final defaults = BookSourceConfig.defaults();
    final enabled = Map<String, bool>.from(defaults.enabled);
    final keys = Map<String, String>.from(defaults.keys);
    final incomingEnabled = json['enabled'];
    if (incomingEnabled is Map) {
      incomingEnabled.forEach((k, v) {
        if (enabled.containsKey(k)) enabled[k] = v == true;
      });
    }
    final incomingKeys = json['keys'];
    if (incomingKeys is Map) {
      incomingKeys.forEach((k, v) {
        if (keys.containsKey(k)) keys[k] = (v ?? '').toString();
      });
    }
    return BookSourceConfig(enabled: enabled, keys: keys);
  }

  Map<String, dynamic> toJson() => {
        'enabled': Map<String, bool>.from(enabled),
        'keys': Map<String, String>.from(keys),
      };

  String toPrefsString() => jsonEncode(toJson());

  static BookSourceConfig fromPrefsString(String raw) {
    if (raw.trim().isEmpty) return BookSourceConfig.defaults();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return BookSourceConfig.fromJson(decoded);
      }
    } catch (_) {}
    return BookSourceConfig.defaults();
  }

  /// Header value: the same JSON booksvc expects under X-Book-Config.
  String toHeaderValue() => jsonEncode(toJson());

  BookSourceConfig copyWith({
    Map<String, bool>? enabled,
    Map<String, String>? keys,
  }) {
    return BookSourceConfig(
      enabled: enabled != null ? Map<String, bool>.from(enabled) : this.enabled,
      keys: keys != null ? Map<String, String>.from(keys) : this.keys,
    );
  }
}
