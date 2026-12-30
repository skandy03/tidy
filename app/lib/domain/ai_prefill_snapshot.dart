import 'dart:convert';

/// v1.15.0 R17：AI 预填快照的字段编解码（纯函数，可单测）。
///
/// 标签用不可见分隔符 `\u0001` 拼串（标签本身可能含逗号/分号）；
/// 动态属性走 JSON；空串一律解码为空集合，宽容处理旧快照缺键。
const String kAiPrefillTagSep = '\u0001';

String encodeAiPrefillTags(List<String> tags) => tags.join(kAiPrefillTagSep);

List<String> decodeAiPrefillTags(String raw) => raw.isEmpty
    ? <String>[]
    : raw.split(kAiPrefillTagSep).where((t) => t.isNotEmpty).toList();

String encodeAiPrefillAttrs(Map<String, String> attrs) => jsonEncode(attrs);

Map<String, String> decodeAiPrefillAttrs(String raw) {
  if (raw.isEmpty) return <String, String>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return <String, String>{
        for (final e in decoded.entries) e.key.toString(): e.value.toString(),
      };
    }
  } catch (_) {
    // 坏快照按空处理，不阻断撤销
  }
  return <String, String>{};
}
