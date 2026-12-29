// v1.13.13 第 5 项（F2/A8）：网络策略——「公网禁明文」的应用层闸与私网判定。
//
// 背景：Android network_security_config.xml 的 <domain> 只匹配精确域名/IP 字面量，
// 不支持 CIDR 网段；若把 base-config 收紧成 cleartextTrafficPermitted="false"，
// 动态 IP 的局域网自托管（如 http://192.168.x.x:8630）会全部被拦死。
// 因此 XML 保留全局放行，把「公网必须 HTTPS」的判定下沉到 Dart 层，
// 在 ApiClient 请求入口与外链跳转入口各闸一次（可单测、可随版本升级）。
//
// 放行口径（A1 定稿）：10/8、172.16/12、192.168/16、127/8、169.254/16（链路本地）、
// 100.64/10（CGNAT / Tailscale）、IPv6 ULA fc00::/7、链路本地 fe80::/10、回环 ::1，
// 以及主机名 localhost / *.localhost / *.local / *.internal。
import 'dart:io' show InternetAddress, InternetAddressType;

/// 公网明文请求的统一拒绝文案。
const String cleartextBlockedMessage = '公网地址必须使用 HTTPS（仅局域网私网地址允许明文）';

/// 私网 / 回环 / 链路本地 / 运营商 NAT / 保留段判定。
bool isPrivateAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4) {
    return isPrivateV4(b);
  }
  if (b.length == 16) {
    // IPv4-mapped（::ffff:a.b.c.d）按 v4 规则判
    var zeros = true;
    for (var i = 0; i < 10; i++) {
      if (b[i] != 0) {
        zeros = false;
        break;
      }
    }
    if (zeros && b[10] == 0xff && b[11] == 0xff) {
      return isPrivateV4(b.sublist(12));
    }
  }
  return isPrivateV6(b);
}

bool isPrivateV4(List<int> b) {
  final a = b[0];
  final c = b[1];
  if (a == 0 || a == 10 || a == 127) return true;
  if (a == 169 && c == 254) return true; // 链路本地
  if (a == 172 && c >= 16 && c <= 31) return true;
  if (a == 192 && c == 168) return true;
  if (a == 100 && c >= 64 && c <= 127) return true; // CGNAT
  if (a >= 224) return true; // 组播与保留
  return false;
}

bool isPrivateV6(List<int> b) {
  if (b.length != 16) return true;
  // :: 未指定地址 / ::1 回环
  var allZero = true;
  var onlyLast = true;
  for (var i = 0; i < 16; i++) {
    if (b[i] != 0) {
      allZero = false;
      if (i < 15) onlyLast = false;
    }
  }
  if (allZero) return true;
  if (onlyLast && b[15] == 1) return true;
  if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 唯一本地
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10 链路本地
  if (b[0] == 0xff) return true; // 组播
  return false;
}

/// 主机名是否为本地/私网主机（含私网 IP 字面量；IPv6 字面量不带方括号）。
bool isLocalOrPrivateHost(String rawHost) {
  var host = rawHost.toLowerCase().trim();
  if (host.isEmpty) return false;
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.isEmpty) return false;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return true;
  }
  final ip = InternetAddress.tryParse(host);
  if (ip != null) return isPrivateAddress(ip);
  return false;
}

/// 明文 http 是否放行：仅当 scheme == http 且主机为本地/私网主机时为 true。
bool isCleartextAllowed(Uri uri) {
  if (uri.scheme.toLowerCase() != 'http') return false;
  return isLocalOrPrivateHost(uri.host);
}

/// 请求 URL 是否被明文闸放行：https 恒放行（主机非空）；http 仅限本地/私网；其它协议一律拒绝。
bool isRequestSchemeAllowed(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'https') return uri.host.isNotEmpty;
  if (scheme == 'http') return isLocalOrPrivateHost(uri.host);
  return false;
}

/// v1.14.3 第 8 组：TLS 握手异常按具体子类型分流，避免把「端口未启用 HTTPS」
/// 一律误报成「证书校验失败」。仅当确认为握手/证书异常时返回中文提示，
/// 其余返回 null 交回调用方通用网络文案；不改任何公网明文白名单口径。
String? classifyHandshakeError(String raw) {
  if (!raw.contains('HandshakeException') &&
      !raw.contains('CertificateException')) {
    return null;
  }
  if (raw.contains('CERTIFICATE_VERIFY_FAILED') ||
      raw.contains('CertificateException')) {
    return 'HTTPS 证书校验失败，请确认地址与证书是否匹配';
  }
  if (raw.contains('WRONG_VERSION_NUMBER') ||
      raw.contains('sslv3 alert') ||
      raw.contains('tls_record')) {
    return '该端口未启用 HTTPS 或对端协议不匹配，请检查反向代理与端口配置';
  }
  return null;
}
