import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../api/api_client.dart';
import '../theme/data_palette.dart';

/// 成员头像与显示名工具（v1.8.3 C：成员管理页与家庭动态页共用）。

Color memberAvatarColor(String name) {
  var hash = 0;
  for (final code in name.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  final palette = AppDataPalette.memberAvatar;
  return palette[hash % palette.length];
}

/// 首字母对比色：浅底用深色字、深底用白字（原统一白字在浅绿底对比仅 1.73:1）。
Color _onAvatarColor(Color bg) => bg.computeLuminance() > 0.5
    ? const Color(0xFF1A1C19)
    : Colors.white;

/// 圆形头像：有 avatarFile 时走服务端 thumb（Bearer 鉴权），失败回退首字母。
/// owner 时带屋主徽标。字号随 size 动态计算，无法走 AppText 字阶（动态字号豁免）。
/// v1.9.2 D 组：userId 非空时取名链与三级取图不变。
/// v1.9.3 H1：fallback 统一——大写首字母 + 色键为首字母，三页（我的/成员管理/
/// 家庭管理堆叠）共用必然同款同色；userId 仅保留兼容签名，不再参与配色。
Widget memberAvatar(String name,
    {double size = 40, bool owner = false, String? avatarFile, String? userId}) {
  final trimmed = name.trim();
  final ch = trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
  final avatarBg = memberAvatarColor(ch);
  final fallback = CircleAvatar(
    radius: size / 2,
    backgroundColor: avatarBg,
    // AppText 保留：头像首字母随尺寸动态缩放
    child: Text(ch,
        style: TextStyle(color: _onAvatarColor(avatarBg), fontSize: size * 0.42)),
  );
  Widget avatar = fallback;
  final file = avatarFile ?? '';
  final api = ApiClient.instance;
  if (file.isNotEmpty && api.hasToken) {
    final base = api.baseUrl.endsWith('/') ? api.baseUrl.substring(0, api.baseUrl.length - 1) : api.baseUrl;
    avatar = ClipOval(
      child: CachedNetworkImage(
        imageUrl: '$base/api/images/thumb/$file',
        httpHeaders: {'Authorization': 'Bearer ${api.token}'},
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholder: (_, __) => fallback,
        errorWidget: (_, __, ___) => fallback,
      ),
    );
  }
  return Stack(
    clipBehavior: Clip.none,
    children: [
      avatar,
      if (owner)
        Positioned(
          right: -2,
          top: -2,
          child: Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: AppDataPalette.ownerBadge,
              shape: BoxShape.circle,
              // 描边用底色同色系中性白（徽标很小，描边只为与头像分隔，非背景块）
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: Icon(Icons.shield_outlined,
                size: size * 0.3, color: Colors.white),
          ),
        ),
    ],
  );
}

/// 成员显示名：家庭内昵称 > 昵称 > 用户名 > '?'。
String memberDisplayName(Map<String, dynamic> m) {
  final dn = m['display_name']?.toString() ?? '';
  if (dn.isNotEmpty) return dn;
  return m['nickname']?.toString() ?? m['username']?.toString() ?? '?';
}
