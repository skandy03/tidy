/// v1.13.13 第 12 项（3-D.2）：邀请码使用次数展示文案。
///
/// 服务端 `InviteOut` 早已下发 `max_uses` / `used_count`，但客户端从未展示；
/// 旧码（旧服务端记录缺字段或 `max_uses <= 0`）显示「不限次数」。
String inviteQuotaText(Map<String, dynamic> inv) {
  final maxUses = inv['max_uses'];
  final used = inv['used_count'];
  if (maxUses is! num || maxUses <= 0) return '不限次数';
  final usedNum = used is num ? used : 0;
  return '已用 $usedNum/${maxUses.toInt()} 次';
}
