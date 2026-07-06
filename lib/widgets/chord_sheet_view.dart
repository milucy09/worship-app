import 'package:flutter/material.dart';

class ChordSheetView extends StatelessWidget {
  const ChordSheetView({
    super.key,
    required this.content,
    required this.fontSize,
    required this.chordColor,
  });

  final String content;
  final double fontSize;
  final Color chordColor;

  static final RegExp _tokenPattern = RegExp(r'\{([^{}]+)\}');
  static final RegExp _sectionPattern = RegExp(r'^\s*\[([^\]]+)\]\s*$');

  @override
  Widget build(BuildContext context) {
    final lines = content.split('\n');
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in lines) _buildLine(context, line),
        ],
      ),
    );
  }

  Widget _buildLine(BuildContext context, String line) {
    final sectionMatch = _sectionPattern.firstMatch(line);
    if (sectionMatch != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(
          sectionMatch.group(1)!.toUpperCase(),
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 1.1,
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
      );
    }

    if (line.trim().isEmpty) {
      return SizedBox(height: fontSize * 0.8);
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _tokenPattern.allMatches(line)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: line.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(1),
          style: TextStyle(
            color: chordColor,
            fontWeight: FontWeight.w800,
            fontSize: fontSize * 0.9,
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < line.length) {
      spans.add(TextSpan(text: line.substring(cursor)));
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: fontSize,
            height: 1.55,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          children: spans,
        ),
      ),
    );
  }
}
