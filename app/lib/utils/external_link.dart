// v1.13.13 第 5 项（F2/A8）：外链跳转统一闸门。
//
// 物品备注里的链接、关于页 / 条码设置页 / AI 服务商页的「前往注册」等外链，
// 此前各自直接 canLaunchUrl + launchUrl：不限协议（tel:/sms:/intent: 都能拉起），
// 也不做公网明文校验。这里统一收口为两道白名单：
// 1. 协议白名单：仅 http / https / mailto，其余一律「不支持的链接」；
// 2. 明文闸：http 复用 network_policy.isCleartextAllowed（仅局域网/本机放行），
//    公网 http 提示「公网地址必须使用 HTTPS」。
import 'package:url_launcher/url_launcher.dart';

import 'network_policy.dart';

/// 允许拉起的外链协议白名单。
const Set<String> allowedExternalSchemes = {'http', 'https', 'mailto'};

/// 把原始字符串解析为 URI；[assumeHttps] 为 true 时无协议的裸地址按 https 补全。
Uri? resolveExternalUri(String rawUrl, {bool assumeHttps = false}) {
  final text = rawUrl.trim();
  if (text.isEmpty) return null;
  var uri = Uri.tryParse(text);
  if (assumeHttps && (uri == null || !uri.hasScheme)) {
    uri = Uri.tryParse('https://$text');
  }
  if (uri == null || !uri.hasScheme) return null;
  return uri;
}

/// 外链双白名单判定：返回 null 表示通过；非空字符串是给用户看的中文拒绝原因。
String? externalLinkRejectReason(String rawUrl, {bool assumeHttps = false}) {
  final uri = resolveExternalUri(rawUrl, assumeHttps: assumeHttps);
  if (uri == null) return '不支持的链接';
  final scheme = uri.scheme.toLowerCase();
  if (!allowedExternalSchemes.contains(scheme)) return '不支持的链接';
  if (scheme == 'mailto') {
    return uri.path.trim().isEmpty ? '不支持的链接' : null;
  }
  if (uri.host.isEmpty) return '不支持的链接';
  if (scheme == 'http' && !isCleartextAllowed(uri)) {
    return cleartextBlockedMessage;
  }
  return null;
}

/// 统一外链拉起入口：返回 null 表示已交给系统打开，非空字符串为拒绝/失败原因。
Future<String?> openExternalUrl(String rawUrl, {bool assumeHttps = false}) async {
  final reason = externalLinkRejectReason(rawUrl, assumeHttps: assumeHttps);
  if (reason != null) return reason;
  final uri = resolveExternalUri(rawUrl, assumeHttps: assumeHttps)!;
  if (!await canLaunchUrl(uri)) return '无法打开链接';
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  return ok ? null : '无法打开链接';
}
