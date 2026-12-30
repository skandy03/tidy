/// v1.15.0 V6：设置搜索的纯匹配口径。
///
/// 关键词按「标题 + 一句解释 + 别名关键词」任一命中即算匹配，大小写不敏感；
/// 空查询恒为 true（常规分组视图）。纯函数，便于单测。
bool settingsEntryMatches(String query, Iterable<String> fields) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  for (final f in fields) {
    if (f.toLowerCase().contains(q)) return true;
  }
  return false;
}
