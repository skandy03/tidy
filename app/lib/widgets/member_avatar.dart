import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../api/api_client.dart';

/// 成员头像与显示名工具（v1.8.3 C：成员管理页与家庭动态页共用）。

const List<Color> _memberAvatarColors = [
  Color(0xFFE57373), Color(0xFF64B5F6), Color(0xFF81C784),
  Color(0xFFFFB74D), Color(0xFFBA68C8), Color(0xFF4DB6AC),
];

Color memberAvatarColor(String name) {
  var hash = 0;
  for (final code in name.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  return _memberAvatarColors[hash % _memberAvatarColors.length];
}

/// 圆形头像：有 avatarFile 时走服务端 thumb（Bearer 鉴权），失败回退首字母。
/// owner 时带屋主徽标。字号随 size 动态计算，无法走 AppText 字阶（动态字号豁免）。
/// v1.9.2 D 组：userId 非空时配色 hash 用 userId（改名不换色、同名人不同色）。
Widget memberAvatar(String name,
    {double size = 40, bool owner = false, String? avatarFile, String? userId}) {
  final ch = name.trim().isEmpty ? '?' : name.trim().characters.first;
  final colorKey = (userId != null && userId.isNotEmpty) ? userId : name;
  final fallback = CircleAvatar(
    radius: size / 2,
    backgroundColor: memberAvatarColor(colorKey),
    child: Text(ch, style: TextStyle(color: Colors.white, fontSize: size * 0.42)),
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
              color: Colors.amber.shade600,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: Icon(Icons.shield_outlined, size: size * 0.3, color: Colors.white),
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
