// v1.13.11 第 13 项（F2 资损）：远程图片下载守卫。
//
// 背景：扫码 / 识图 / 图书候选带回来的 image_url 来自上游（或用户配置的第三方源），
// 客户端此前直接 `http.get` 后立即上传服务端：http 与内网地址可达（SSRF 面）、
// 无大小上限、无类型校验（任意字节都能落成「图片」），且「保存前就上传」会白占
// 服务端存储。这里把三件事收紧为可单测的纯函数 + 一个受控下载函数：
// 1. 仅接受 https 公网地址（拒绝 http / localhost / 私网 / 链路本地 / .local）；
// 2. 下载上限 5MB（Content-Length 预检 + 流式累计双重闸）；
// 3. 魔数校验：只收 JPEG / PNG / WebP，按实际字节判定，不信 Content-Type。
import 'dart:async';
import 'dart:io' show InternetAddress, InternetAddressType;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// 远程图片下载上限（5MB）。
const int maxRemoteImageBytes = 5 * 1024 * 1024;

/// 被守卫拒绝（原因即给用户/日志看的中文短句）。
class RemoteImageRejected implements Exception {
  final String reason;
  const RemoteImageRejected(this.reason);
  @override
  String toString() => reason;
}

/// 通过守卫的图片字节与判定出的扩展名（jpg / png / webp）。
class GuardedImage {
  final Uint8List bytes;
  final String ext;
  const GuardedImage(this.bytes, this.ext);
}

/// 仅 https 且主机为公网地址。
bool isAllowedRemoteImageUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !uri.hasScheme) return false;
  if (uri.scheme.toLowerCase() != 'https') return false;
  final host = uri.host.toLowerCase();
  if (host.isEmpty) return false;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return false;
  }
  final ip = InternetAddress.tryParse(host);
  if (ip != null) return !_isPrivateAddress(ip);
  return true;
}

/// 私网 / 回环 / 链路本地 / 运营商 NAT / 保留段判定。
bool _isPrivateAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4) {
    return _isPrivateV4(b);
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
      return _isPrivateV4(b.sublist(12));
    }
  }
  return _isPrivateV6(b);
}

bool _isPrivateV4(List<int> b) {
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

bool _isPrivateV6(List<int> b) {
  if (b.length != 16) return true;
  // ::1 回环
  var onlyLast = true;
  for (var i = 0; i < 15; i++) {
    if (b[i] != 0) onlyLast = false;
  }
  if (onlyLast && b[15] == 1) return true;
  if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 唯一本地
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10 链路本地
  if (b[0] == 0xff) return true; // 组播
  return false;
}

/// 按魔数判定图片格式；不认识返回 null。
String? sniffImageFormat(List<int> b) {
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return 'jpg';
  }
  if (b.length >= 8 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47 &&
      b[4] == 0x0D &&
      b[5] == 0x0A &&
      b[6] == 0x1A &&
      b[7] == 0x0A) {
    return 'png';
  }
  if (b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50) {
    return 'webp';
  }
  return null;
}

/// 受控下载：URL 守卫 → 状态码 → 大小（声明值 + 流式累计）→ 魔数。
///
/// 任何一项不通过都抛 [RemoteImageRejected]，调用方只需把 reason 记日志。
Future<GuardedImage> fetchRemoteImage(
  String url, {
  Map<String, String> headers = const {},
  http.Client? client,
  int maxBytes = maxRemoteImageBytes,
}) async {
  if (!isAllowedRemoteImageUrl(url)) {
    throw const RemoteImageRejected('仅支持 https 公网图片地址');
  }
  final ownClient = client == null;
  final c = client ?? http.Client();
  try {
    final request = http.Request('GET', Uri.parse(url.trim()));
    request.headers.addAll(headers);
    final response = await c.send(request).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      await response.stream.drain<void>();
      throw RemoteImageRejected('图片下载失败（${response.statusCode}）');
    }
    final declared = response.contentLength;
    if (declared != null && declared > maxBytes) {
      await response.stream.drain<void>();
      throw const RemoteImageRejected('图片超过 5MB 上限');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final chunk
        in response.stream.timeout(const Duration(seconds: 15))) {
      buffer.add(chunk);
      if (buffer.length > maxBytes) {
        throw const RemoteImageRejected('图片超过 5MB 上限');
      }
    }
    final bytes = buffer.takeBytes();
    if (bytes.isEmpty) {
      throw const RemoteImageRejected('图片内容为空');
    }
    final ext = sniffImageFormat(bytes);
    if (ext == null) {
      throw const RemoteImageRejected('不是 JPEG/PNG/WebP 图片');
    }
    return GuardedImage(bytes, ext);
  } on RemoteImageRejected {
    rethrow;
  } on TimeoutException {
    throw const RemoteImageRejected('图片下载超时');
  } finally {
    if (ownClient) c.close();
  }
}
