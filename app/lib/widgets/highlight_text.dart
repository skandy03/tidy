// 全库统一 import flutter/material（SDK 3.47 起提示改用 material_ui，属全局既有基线），
// 新文件不新增基线外 info。
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// v1.15.0 V4：搜索结果关键词局部高亮。
///
/// [query] 为空 / 空白 / 无命中时退回纯文本；命中片段（大小写不敏感）用
/// 主题主色 + w600 标出，其余文字沿用 [style]。
class HighlightText extends StatelessWidget {
  final String text;
  final String query;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  const HighlightText(
    this.text, {
    super.key,
    required this.query,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    final spans =
        buildHighlightSpans(context, text: text, query: query, style: style);
    if (spans == null) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
      );
    }
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
    );
  }
}

/// 返回高亮后的 span 列表；[query] 为空或无命中时返回 null（调用方可退回纯文本）。
List<InlineSpan>? buildHighlightSpans(
  BuildContext context, {
  required String text,
  required String query,
  TextStyle? style,
}) {
  final q = query.trim();
  if (q.isEmpty || text.isEmpty) return null;
  final lowerText = text.toLowerCase();
  final lowerQuery = q.toLowerCase();
  final base = style ?? DefaultTextStyle.of(context).style;
  final hit = base.copyWith(
    color: Theme.of(context).colorScheme.primary,
    fontWeight: FontWeight.w600,
  );
  final out = <InlineSpan>[];
  var start = 0;
  while (true) {
    final idx = lowerText.indexOf(lowerQuery, start);
    if (idx < 0) break;
    if (idx > start) {
      out.add(TextSpan(text: text.substring(start, idx), style: base));
    }
    out.add(TextSpan(text: text.substring(idx, idx + q.length), style: hit));
    start = idx + q.length;
  }
  if (out.isEmpty) return null;
  if (start < text.length) {
    out.add(TextSpan(text: text.substring(start), style: base));
  }
  return out;
}
