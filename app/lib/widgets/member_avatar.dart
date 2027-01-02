import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../api/api_client.dart';
import '../theme/data_palette.dart';
import '../theme/app_colors.dart';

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
/// v1.11.7 P2：由 _onAvatarColor 公开为 onAvatarColor，我的页默认头像同款共用。
// v1.13.8 §7.2-8：阈值收紧至 0.18，浅底成员头像白字通过 WCAG AA
Color onAvatarColor(Color bg) => bg.computeLuminance() > 0.18
    ? const Color(0xFF1A1C19)
    : Colors.white;

/// 首字母字号：随头像直径比例缩放（直径 × 0.42），我的页与 member_avatar 同口径，
/// 消除硬编码 fontSize:30（v1.11.7 P2）。
double memberAvatarFontSize(double size) => size * 0.42;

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
        style: TextStyle(color: onAvatarColor(avatarBg), fontSize: memberAvatarFontSize(size))),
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
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
  // v1.13.3：描边统一卡面色（浅 surface / 深 surfaceContainerLow），去深色突兀白圈；
  // 顶层函数无 context，用 Builder 包一层获取（签名零变化，不影响 4 处调用方）。
  return Builder(
    builder: (context) => Stack(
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
                // 描边与卡面同色，徽标与头像自然分隔，不再是突兀白圈
                border: Border.all(color: AppColors.cardSurface(context), width: 1.5),
              ),
              child: Icon(Icons.shield_outlined,
                  // v1.16 V1-5 A2：白对徽标底 #EF8C00 仅 2.49（图形 <3:1），
                  // 改深字色 #1A1C19 后 6.9 达标；徽标身份色不动。
                  size: size * 0.3, color: const Color(0xFF1A1C19)),
            ),
          ),
      ],
    ),
  );
}

/// 成员显示名：家庭内昵称 > 昵称 > 用户名 > '?'。
String memberDisplayName(Map<String, dynamic> m) {
  final dn = m['display_name']?.toString() ?? '';
  if (dn.isNotEmpty) return dn;
  return m['nickname']?.toString() ?? m['username']?.toString() ?? '?';
}
