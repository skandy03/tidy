import 'package:flutter/material.dart';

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

/// 圆形首字头像；owner 时带屋主徽标。
/// 字号随 size 动态计算，无法走 AppText 字阶（动态字号豁免）。
Widget memberAvatar(String name, {double size = 40, bool owner = false}) {
  final ch = name.trim().isEmpty ? '?' : name.trim().characters.first;
  return Stack(
    clipBehavior: Clip.none,
    children: [
      CircleAvatar(
        radius: size / 2,
        backgroundColor: memberAvatarColor(name),
        child: Text(ch, style: TextStyle(color: Colors.white, fontSize: size * 0.42)),
      ),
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
