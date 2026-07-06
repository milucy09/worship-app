import 'package:flutter/material.dart';

import 'chord_sheet_view.dart';

class ZoomableChordSheetView extends StatefulWidget {
  const ZoomableChordSheetView({
    super.key,
    required this.content,
    required this.fontSize,
    required this.chordColor,
    this.minFontSize = 10,
    this.maxFontSize = 100,
    this.showControls = true,
    this.onFontSizeChanged,
  });

  final String content;
  final double fontSize;
  final Color chordColor;
  final double minFontSize;
  final double maxFontSize;
  final bool showControls;
  final ValueChanged<double>? onFontSizeChanged;

  @override
  State<ZoomableChordSheetView> createState() => _ZoomableChordSheetViewState();
}

class _ZoomableChordSheetViewState extends State<ZoomableChordSheetView> {
  late double _fontSize;
  late double _startFontSize;

  @override
  void initState() {
    super.initState();

    _fontSize = widget.fontSize.clamp(
      widget.minFontSize,
      widget.maxFontSize,
    );

    _startFontSize = _fontSize;
  }

  @override
  void didUpdateWidget(covariant ZoomableChordSheetView oldWidget) {
    super.didUpdateWidget(oldWidget);

    final externalSize = widget.fontSize.clamp(
      widget.minFontSize,
      widget.maxFontSize,
    );

    if (oldWidget.fontSize != widget.fontSize &&
        (_fontSize - externalSize).abs() > 0.01) {
      _fontSize = externalSize;
      _startFontSize = _fontSize;
    }

    if (oldWidget.minFontSize != widget.minFontSize ||
        oldWidget.maxFontSize != widget.maxFontSize) {
      _fontSize = _fontSize.clamp(
        widget.minFontSize,
        widget.maxFontSize,
      );

      _startFontSize = _fontSize;
    }
  }

  void _setFontSize(double value) {
    final nextSize = value.clamp(
      widget.minFontSize,
      widget.maxFontSize,
    );

    setState(() {
      _fontSize = nextSize;
    });

    widget.onFontSizeChanged?.call(nextSize);
  }

  void _resetZoom() {
    _setFontSize(widget.fontSize);
  }

  void _increaseSmall() {
    _setFontSize(_fontSize + 1);
  }

  void _decreaseSmall() {
    _setFontSize(_fontSize - 1);
  }

  void _increaseBig() {
    _setFontSize(_fontSize + 5);
  }

  void _decreaseBig() {
    _setFontSize(_fontSize - 5);
  }

  Widget _buildControls(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.format_size, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Font size: ${_fontSize.round()}px',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                TextButton(
                  onPressed: _resetZoom,
                  child: const Text('Reset'),
                ),
              ],
            ),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Smaller -5',
                  visualDensity: VisualDensity.compact,
                  onPressed: _decreaseBig,
                  icon: const Icon(Icons.keyboard_double_arrow_left),
                ),
                IconButton.filledTonal(
                  tooltip: 'Smaller -1',
                  visualDensity: VisualDensity.compact,
                  onPressed: _decreaseSmall,
                  icon: const Icon(Icons.text_decrease),
                ),
                Expanded(
                  child: Slider(
                    min: widget.minFontSize,
                    max: widget.maxFontSize,
                    divisions:
                        (widget.maxFontSize - widget.minFontSize).round(),
                    value: _fontSize.clamp(
                      widget.minFontSize,
                      widget.maxFontSize,
                    ),
                    label: '${_fontSize.round()}px',
                    onChanged: _setFontSize,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Bigger +1',
                  visualDensity: VisualDensity.compact,
                  onPressed: _increaseSmall,
                  icon: const Icon(Icons.text_increase),
                ),
                IconButton.filledTonal(
                  tooltip: 'Bigger +5',
                  visualDensity: VisualDensity.compact,
                  onPressed: _increaseBig,
                  icon: const Icon(Icons.keyboard_double_arrow_right),
                ),
              ],
            ),
            Text(
              'Pinch with two fingers, use slider, or double tap to reset.',
              style: Theme.of(context).textTheme.labelSmall,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onScaleStart: (_) {
        _startFontSize = _fontSize;
      },
      onScaleUpdate: (details) {
        if (details.pointerCount < 2) {
          return;
        }

        final nextSize = (_startFontSize * details.scale).clamp(
          widget.minFontSize,
          widget.maxFontSize,
        );

        if ((nextSize - _fontSize).abs() < 0.25) {
          return;
        }

        setState(() {
          _fontSize = nextSize;
        });

        widget.onFontSizeChanged?.call(nextSize);
      },
      onDoubleTap: _resetZoom,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showControls) _buildControls(context),
          ChordSheetView(
            content: widget.content,
            fontSize: _fontSize,
            chordColor: widget.chordColor,
          ),
        ],
      ),
    );
  }
}
