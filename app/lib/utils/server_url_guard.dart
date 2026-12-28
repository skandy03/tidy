import 'network_policy.dart';

/// v1.13.6：服务器地址风险提示判定（纯函数，不阻断保存）。
/// v1.13.13 第 5 项：私网判定统一复用 network_policy.isLocalOrPrivateHost（与明文闸同源）。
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

bool _isPrivateHost(String host) => isLocalOrPrivateHost(host);
