// v1.15.0 A5（R6，裁决 A）：客户端版本 vs 服务端 min_client_version 的比对口径。
//
// 服务端 /api/health 自 v1.13.8 起带 `min_client_version`，客户端此前从不消费。
// 裁决 A：只做「启动引导」——低了弹「请升级 App」（可跳过、每次启动提示），
// 不做 426 硬拒；对旧服务端（无该字段）与解析失败的串一律宽容跳过，不误报。

/// 把 `1.15.0` / `v1.15` / `1.15.0+123` / `1.15.0-beta.1` 解析为
/// `[major, minor, patch]`；解析失败返回 null。
///
/// - 前导 `v`/`V` 与前后空白忽略；
/// - `+构建号` 与 `-预发布后缀` 不参与比较；
/// - 段数 1~3，缺省段按 0 计；任何一段不是纯数字（含空串）即视为非法。
List<int>? parseSemver(String raw) {
  var s = raw.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  final cut = s.indexOf(RegExp(r'[+\-]'));
  if (cut >= 0) s = s.substring(0, cut);
  if (s.isEmpty) return null;
  final parts = s.split('.');
  if (parts.length > 3) return null;
  final out = <int>[0, 0, 0];
  for (var i = 0; i < parts.length; i++) {
    final p = parts[i];
    if (p.isEmpty || !RegExp(r'^\d+$').hasMatch(p)) return null;
    out[i] = int.parse(p);
  }
  return out;
}

/// 语义版本比较：`a < b` 返回负数，相等返回 0，`a > b` 返回正数。
/// 任一侧解析失败返回 0（调用方据此宽容跳过）。
int compareSemver(String a, String b) {
  final pa = parseSemver(a);
  final pb = parseSemver(b);
  if (pa == null || pb == null) return 0;
  for (var i = 0; i < 3; i++) {
    if (pa[i] != pb[i]) return pa[i] < pb[i] ? -1 : 1;
  }
  return 0;
}

/// 当前客户端是否低于服务端声明的最低版本。
///
/// 缺字段 / 空串 / 非法串 → false（旧服务端宽容跳过，不误报）。
bool isClientOutdated({
  required String clientVersion,
  required String? minClientVersion,
}) {
  final min = minClientVersion?.trim() ?? '';
  if (min.isEmpty) return false;
  if (parseSemver(min) == null || parseSemver(clientVersion) == null) {
    return false;
  }
  return compareSemver(clientVersion, min) < 0;
}
