import 'package:flutter/material.dart';

import 'package:xzll_im_flutter_client/theme/app_tokens.dart';

/// 轻量 Markdown 文本渲染（助手总结/问答结果用，零新依赖）。
///
/// 支持子集：标题（#/##/###）、无序/有序列表、分隔线、引用行、
/// 行内 **粗体** 与 `行内代码`、**GFM 表格**（表头着色+斑马纹+横向滚动）。
/// 设计取向是容错：未闭合/不认识的标记按普通文本原样显示——流式输出
/// 过程中的半截语法不得渲染成怪异结构。
///
/// round-5 排版升级（作者反馈"字体全一样不醒目"）：
/// - **加粗** 独立成行时升级为「小节标题」样式：主色 + ▍色条 + w700——
///   模型习惯用整行粗体做小节头，与正文同字号时视觉层级丢失；
/// - 表格真渲染（此前 |---| 原文直出）。
class OkMarkdownText extends StatelessWidget {
  const OkMarkdownText(this.data, {super.key, this.baseStyle});

  final String data;
  final TextStyle? baseStyle;

  static final _dividerLine = RegExp(r'^\s*([-*_]\s*){3,}$');
  static final _heading = RegExp(r'^(#{1,6})\s+(.*)$');
  static final _quote = RegExp(r'^>\s?(.*)$');
  static final _bullet = RegExp(r'^(\s*)[-*·]\s+(.*)$');
  static final _ordered = RegExp(r'^(\s*)(\d+[.、])\s+(.*)$');
  static final _boldOnlyLine = RegExp(r'^\s*\*\*([^*\n]+)\*\*\s*:?\s*$');

  bool _isTableRow(String line) =>
      line.trim().startsWith('|') && line.trim().endsWith('|');

  bool _isTableDivider(String line) =>
      _isTableRow(line) &&
      RegExp(r'^\s*\|(\s*:?-{3,}:?\s*\|)+\s*$').hasMatch(line);

  List<String> _splitTableRow(String line) => line
      .trim()
      .substring(1, line.trim().length - 1)
      .split('|')
      .map((c) => c.trim())
      .toList();

  @override
  Widget build(BuildContext context) {
    final lines = data.replaceAll('\r\n', '\n').split('\n');
    final children = <Widget>[];
    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      if (line.trim().isEmpty) {
        // 空行=段间距；连续空行不叠加（下一个空行也会给同样高度，可接受）
        children.add(const SizedBox(height: 6));
        i++;
        continue;
      }
      // GFM 表格块：表头行 + 分隔行 + 数据行*（渲染为真表格）
      if (_isTableRow(line) &&
          i + 1 < lines.length &&
          _isTableDivider(lines[i + 1])) {
        final header = _splitTableRow(lines[i]);
        final rows = <List<String>>[];
        var j = i + 2;
        while (j < lines.length && _isTableRow(lines[j])) {
          rows.add(_splitTableRow(lines[j]));
          j++;
        }
        children.add(_buildTable(header, rows, i + 1 < lines.length));
        i = j;
        continue;
      }
      children.add(_buildLine(context, line));
      if (i < lines.length - 1) {
        children.add(const SizedBox(height: 2));
      }
      i++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _buildLine(BuildContext context, String line) {
    final base = baseStyle ??
        const TextStyle(fontSize: 15, height: 1.6, color: OkColors.textPrimary);

    // 分隔线
    if (_dividerLine.hasMatch(line)) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        height: 1,
        color: OkColors.divider,
      );
    }
    // 标题（#/##/###…）
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      final level = heading.group(1)!.length;
      return Text.rich(
        _inline(heading.group(2)!, base),
        style: base.copyWith(
          fontSize: level <= 1 ? 17 : (level == 2 ? 16 : 15),
          fontWeight: FontWeight.w700,
          height: 1.5,
        ),
      );
    }
    // 引用行
    final quote = _quote.firstMatch(line);
    if (quote != null) {
      return Container(
        padding: const EdgeInsets.only(left: 8),
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: OkColors.dividerStrong, width: 3)),
        ),
        child: Text.rich(_inline(quote.group(1)!, base),
            style: base.copyWith(color: OkColors.textSecondary)),
      );
    }
    // 小节标题：**加粗** 独立成行（模型惯用的小节头）——主色 + ▍色条，层级醒目
    final boldLine = _boldOnlyLine.firstMatch(line);
    if (boldLine != null) {
      return Container(
        margin: const EdgeInsets.only(top: 4, bottom: 2),
        padding: const EdgeInsets.only(left: 6),
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: OkColors.primary, width: 3)),
        ),
        child: Text.rich(
          _inline(boldLine.group(1)!, base),
          style: base.copyWith(
              fontWeight: FontWeight.w700, color: OkColors.primaryInk),
        ),
      );
    }
    // 无序列表
    final bullet = _bullet.firstMatch(line);
    if (bullet != null) {
      final indent = (bullet.group(1)!.length / 2).floor().clamp(0, 3) * 12.0;
      return Padding(
        padding: EdgeInsets.only(left: indent),
        child: Text.rich(TextSpan(children: [
          const TextSpan(text: '• ',
              style: TextStyle(color: OkColors.primaryInk)),
          _inline(bullet.group(2)!, base),
        ], style: base)),
      );
    }
    // 有序列表
    final ordered = _ordered.firstMatch(line);
    if (ordered != null) {
      final indent = (ordered.group(1)!.length / 2).floor().clamp(0, 3) * 12.0;
      return Padding(
        padding: EdgeInsets.only(left: indent),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '${ordered.group(2)} ',
              style: base.copyWith(color: OkColors.primaryInk)),
          _inline(ordered.group(3)!, base),
        ], style: base)),
      );
    }
    return Text.rich(_inline(line, base), style: base);
  }

  /// GFM 表格：表头主色底白字、数据行斑马纹、横向滚动防窄屏溢出。
  Widget _buildTable(List<String> header, List<List<String>> rows,
      bool hasTrailingSpace) {
    final base = baseStyle ??
        const TextStyle(fontSize: 15, height: 1.6, color: OkColors.textPrimary);
    final cellStyle = base.copyWith(fontSize: 13, height: 1.4);
    Widget cell(String text, {required bool isHeader, required bool zebra}) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        child: Text.rich(
          _inline(text, cellStyle),
          style: cellStyle.copyWith(
            color: isHeader ? OkColors.textInverse : OkColors.textPrimary,
            fontWeight: isHeader ? FontWeight.w700 : null,
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: OkColors.divider),
        borderRadius: BorderRadius.circular(OkRadius.r6),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder(
            horizontalInside:
                BorderSide(color: OkColors.divider.withValues(alpha: 0.6)),
            verticalInside:
                BorderSide(color: OkColors.divider.withValues(alpha: 0.6)),
          ),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: OkColors.primary),
              children: [
                for (final h in header) cell(h, isHeader: true, zebra: false),
              ],
            ),
            for (var r = 0; r < rows.length; r++)
              TableRow(
                decoration: BoxDecoration(
                    color: r.isOdd
                        ? OkColors.bgPress
                        : OkColors.surface),
                children: [
                  for (final c in rows[r]) cell(c, isHeader: false, zebra: r.isOdd),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// 行内解析：**粗体** 与 `代码`；未闭合按普通文本
  TextSpan _inline(String text, TextStyle base) {
    final spans = <TextSpan>[];
    final pattern = RegExp(r'\*\*([^*\n]+)\*\*|`([^`\n]+)`');
    var cursor = 0;
    for (final m in pattern.allMatches(text)) {
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      if (m.group(1) != null) {
        spans.add(TextSpan(text: m.group(1),
            style: base.copyWith(fontWeight: FontWeight.w700)));
      } else if (m.group(2) != null) {
        spans.add(TextSpan(text: m.group(2),
            style: base.copyWith(
                fontFamily: 'monospace', color: OkColors.textSecondary)));
      }
      cursor = m.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return TextSpan(children: spans, style: base);
  }
}
