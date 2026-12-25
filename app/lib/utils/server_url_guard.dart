/// v1.13.6：服务器地址风险提示判定（纯函数，不阻断保存）。
///
/// 仅 `http://` 且主机不是私网 / 回环 / Tailscale CGNAT / ULA 时提示公网明文风险；
/// `https://` 恒不提示。局域网与 Tailscale 明文是产品前提，不强制 HTTPS。
bool isPublicHttpUrl(String url) => publicHttpWarning(url) != null;

String? publicHttpWarning(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme.toLowerCase() != 'http') return null;
  final host = uri.host.toLowerCase();
  if (host.isEmpty || _isPrivateHost(host)) return null;
  return '公网 HTTP 会明文传输登录凭证，建议改用 Tailscale 或 HTTPS';
}

bool _isPrivateHost(String host) {
  if (host == 'localhost' || host == 'localhost.' || host.endsWith('.localhost')) {
    return true;
  }
  if (host.contains(':')) {
    // IPv6：回环 ::1、ULA fc00::/7（含 fd00::/8）、链路本地 fe80::/10
    if (host == '::1' || host == '::') return true;
    final first = host.split(':').first.toLowerCase().replaceFirst(RegExp(r'^0+'), '');
    if (first.startsWith('fc') || first.startsWith('fd')) return true;
    if (RegExp(r'^fe[89ab]').hasMatch(first)) return true;
    return false;
  }
  final parts = host.split('.');
  if (parts.length != 4) return false; // 域名形式：按公网提示
  final nums = <int>[];
  for (final p in parts) {
    if (!RegExp(r'^\d{1,3}$').hasMatch(p)) return false;
    final n = int.parse(p);
    if (n > 255) return false;
    nums.add(n);
  }
  final a = nums[0], b = nums[1];
  if (a == 0 || a == 10 || a == 127) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 192 && b == 168) return true;
  if (a == 169 && b == 254) return true;
  if (a == 100 && b >= 64 && b <= 127) return true; // Tailscale CGNAT
  return false;
}
