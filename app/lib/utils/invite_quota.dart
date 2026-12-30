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

/// v1.15.0 P1-3：「已加入」的多用人邀请是否还有剩余可用次数
/// （有则可「撤销剩余次数」；不限次数码与已用完码返回 false）。
bool inviteHasRemainingUses(Map<String, dynamic> inv) {
  final maxUses = inv['max_uses'];
  final used = inv['used_count'];
  if (maxUses is! num || maxUses <= 0) return false;
  final usedNum = used is num ? used : 0;
  return usedNum < maxUses;
}
