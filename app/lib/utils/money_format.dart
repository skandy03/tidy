/// v1.13.13 第 7 项（F3）：金额展示统一「千分位 + 两位小数」。
///
/// 旧口径 `value >= 10000 ? value.toInt() : value.toStringAsFixed(2)` 会把
/// ¥10000.99 截成 ¥10000（小数与角分都被砍掉），金额越大误差越明显。
/// 这里统一不截断：整数部分每三位加逗号，小数固定两位。
String formatMoney(double value) {
  if (value.isNaN || value.isInfinite) return '0.00';
  final negative = value < 0;
  final fixed = value.abs().toStringAsFixed(2);
  final dot = fixed.indexOf('.');
  final intPart = dot < 0 ? fixed : fixed.substring(0, dot);
  final fracPart = dot < 0 ? '.00' : fixed.substring(dot);
  final buf = StringBuffer();
  for (var i = 0; i < intPart.length; i++) {
    if (i > 0 && (intPart.length - i) % 3 == 0) buf.write(',');
    buf.write(intPart[i]);
  }
  return '${negative ? '-' : ''}$buf$fracPart';
}

/// 带 ¥ 前缀的金额展示（如 ¥1,234.56）。
String formatCurrency(double value) => '¥${formatMoney(value)}';
