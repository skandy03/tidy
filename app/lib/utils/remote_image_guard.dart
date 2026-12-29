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
import 'dart:io' show InternetAddress;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'network_policy.dart';

// v1.13.13 第 5 项：私网判定已抽到 network_policy.dart（ApiClient 明文闸与外链闸共用），
// 这里保留导出，兼容既有调用方。
export 'network_policy.dart' show isPrivateAddress, isLocalOrPrivateHost;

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
  // v1.13.15 G8：拒绝 userinfo（https://trusted@evil/ 混淆），
  // 并去掉 FQDN 末尾点（https://localhost./a.jpg 旧实现按普通域名放行）。
  if (uri.userInfo.isNotEmpty) return false;
  var host = uri.host.toLowerCase();
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.isEmpty) return false;
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return false;
  }
  final ip = InternetAddress.tryParse(host);
  if (ip != null) return !isPrivateAddress(ip);
  return true;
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
    // v1.13.15 G8：禁自动跟随 3xx，手动逐跳复用 isAllowedRemoteImageUrl。
    // 旧实现 http.Request 默认 followRedirects=true，首跳公网可被 302 引到内网。
    const int maxRedirects = 5;
    var currentUrl = url.trim();
    late http.StreamedResponse response;
    var redirects = 0;
    while (true) {
      if (!isAllowedRemoteImageUrl(currentUrl)) {
        throw const RemoteImageRejected('仅支持 https 公网图片地址');
      }
      final request = http.Request('GET', Uri.parse(currentUrl));
      request.headers.addAll(headers);
      request.followRedirects = false;
      response = await c.send(request).timeout(const Duration(seconds: 15));
      final status = response.statusCode;
      if (status < 300 || status >= 400) break;
      final location = response.headers['location'];
      await response.stream.drain<void>();
      if (location == null || location.trim().isEmpty) {
        throw RemoteImageRejected('图片下载失败（$status）');
      }
      redirects++;
      if (redirects > maxRedirects) {
        throw const RemoteImageRejected('图片重定向次数过多');
      }
      currentUrl = Uri.parse(currentUrl).resolve(location.trim()).toString();
    }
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
