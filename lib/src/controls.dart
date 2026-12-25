/// Shared look and inputs of both editors, so every panel looks and behaves the same.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import 'chrome.dart';
import 'render.dart' show parseHexColor;

const blobPink = Color(0xFFF10EA0);
const blobOrange = Color(0xFFE95214);

/// Smallest comfortable touch target.
const double kTarget = 44;

class BlobStyle extends InheritedWidget {
  const BlobStyle({
    super.key,
    required this.colors,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.blocky,
    required super.child,
  });

  final BlobChromeColors colors;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final bool blocky;

  static BlobStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BlobStyle>()!;

  BorderRadius radius(double r) =>
      blocky ? BorderRadius.zero : BorderRadius.circular(r);
  BorderRadius get pill => radius(999);
  BorderRadius get panel => radius(24);

  @override
  bool updateShouldNotify(BlobStyle old) =>
      colors != old.colors ||
      primary != old.primary ||
      onPrimary != old.onPrimary ||
      secondary != old.secondary ||
      blocky != old.blocky;
}

const _strong = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

/// Pill button. [primary] is the gradient one; [busy] sweeps it while work runs.
class BlobButton extends StatefulWidget {
  const BlobButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
    this.busy = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool busy;

  @override
  State<BlobButton> createState() => _BlobButtonState();
}

class _BlobButtonState extends State<BlobButton>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(BlobButton old) {
    super.didUpdateWidget(old);
    _run();
  }

  void _run() {
    if (widget.busy && !MediaQuery.disableAnimationsOf(context)) {
      if (!_sweep.isAnimating) _sweep.repeat(reverse: true);
    } else {
      _sweep.reset();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    final enabled = widget.onPressed != null && !widget.busy;
    final color = widget.primary ? style.onPrimary : style.colors.foreground;
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.busy ? '${widget.label}, working' : widget.label,
      excludeSemantics: true,
      onTap: enabled ? widget.onPressed : null,
      child: Opacity(
        opacity: enabled || widget.busy ? 1 : 0.4,
        child: AnimatedBuilder(
          animation: _sweep,
          builder: (context, child) => Ink(
            decoration: BoxDecoration(
              borderRadius: style.pill,
              color: widget.primary ? null : style.colors.control,
              gradient: !widget.primary
                  ? null
                  : widget.busy
                      ? LinearGradient(
                          begin: Alignment(-1 - 4 * _sweep.value, 0),
                          end: Alignment(5 - 4 * _sweep.value, 0),
                          colors: [
                            style.primary,
                            style.secondary,
                            style.primary,
                            style.secondary,
                          ],
                        )
                      : LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [style.primary, style.secondary],
                        ),
            ),
            child: child,
          ),
          child: InkWell(
            borderRadius: style.pill,
            onTap: enabled ? widget.onPressed : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kTarget),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (widget.icon != null) ...[
                      Icon(widget.icon, size: 18, color: color),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(widget.label, style: _strong.copyWith(color: color)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BlobIconButton extends StatelessWidget {
  const BlobIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      selected: selected,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        type: selected ?? false ? MaterialType.canvas : MaterialType.transparency,
        color: style.colors.control,
        borderRadius: style.pill,
        child: InkWell(
          borderRadius: style.pill,
          onTap: onPressed,
          child: SizedBox.square(
            dimension: kTarget,
            child: Icon(
              icon,
              size: 20,
              color: style.colors.foreground
                  .withValues(alpha: onPressed == null ? 0.4 : 1),
            ),
          ),
        ),
      ),
    );
  }
}

class RangeField extends StatelessWidget {
  const RangeField({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.onCommit,
    this.display,
    this.divisions,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String? display;
  final ValueChanged<double> onChanged;
  final VoidCallback? onCommit;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    final shown = display ?? '${value.round()}';
    final top = max > min ? max : min + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Row(
            children: [
              Expanded(child: Text(label)),
              Text(
                shown,
                style: TextStyle(
                  color: style.colors.muted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: BlobSlider(
            label: label,
            value: value.clamp(min, top),
            min: min,
            max: top,
            divisions: divisions,
            semanticValue: shown,
            onChanged: max > min ? onChanged : null,
            onChangeEnd: (_) => onCommit?.call(),
          ),
        ),
      ],
    );
  }
}

class BlobSlider extends StatelessWidget {
  const BlobSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.semanticValue,
    this.onChangeEnd,
    this.divisions,
  });

  /// Read out with the value.
  final String label;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String semanticValue;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 6,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        activeTrackColor: style.primary,
        inactiveTrackColor: style.colors.line,
        disabledActiveTrackColor: style.colors.line,
        disabledInactiveTrackColor: style.colors.line,
        overlayColor: style.primary.withValues(alpha: 0.16),
        activeTickMarkColor: Colors.transparent,
        inactiveTickMarkColor: Colors.transparent,
        thumbShape: _RingThumb(style.primary),
        trackShape: const RoundedRectSliderTrackShape(),
        showValueIndicator: ShowValueIndicator.never,
      ),
      // A slider has a node of its own, so without merging, its name is read apart from it.
      child: MergeSemantics(
        child: Semantics(
          label: label,
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            semanticFormatterCallback: (_) => semanticValue,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ),
    );
  }
}

class _RingThumb extends SliderComponentShape {
  const _RingThumb(this.color);
  final Color color;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size.square(22);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    context.canvas
      ..drawCircle(center, 11, Paint()..color = color)
      ..drawCircle(center, 9, Paint()..color = Colors.white);
  }
}

class CheckField extends StatelessWidget {
  const CheckField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return MergeSemantics(
      child: InkWell(
        borderRadius: style.radius(12),
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kTarget),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 28,
                child: Checkbox(
                  value: value,
                  onChanged: (v) => onChanged(v ?? false),
                  activeColor: style.primary,
                  checkColor: style.onPrimary,
                  side: BorderSide(color: style.colors.muted, width: 1.5),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(label)),
            ],
          ),
        ),
      ),
    );
  }
}

class Segment<T> {
  const Segment(this.value, this.label, [this.icon]);
  final T value;
  final String label;
  final IconData? icon;
}

class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
  });

  final List<Segment<T>> segments;
  final T? value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: style.colors.control,
        borderRadius: style.radius(28),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          spacing: 4,
          children: [
            for (final s in segments)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: s.value == value,
                  child: Material(
                    color: s.value == value
                        ? style.colors.background
                        : Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: style.radius(24),
                      side: s.value == value
                          ? BorderSide(color: style.primary, width: 2)
                          : BorderSide.none,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onChanged(s.value),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: kTarget),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 6,
                          children: [
                            if (s.icon != null) Icon(s.icon, size: 18),
                            Flexible(
                              child: Text(
                                s.label,
                                style: _strong.copyWith(fontSize: 13),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const _swatches = {
  '#ffffff': 'White',
  '#000000': 'Black',
  '#595959': 'Grey',
  '#f10ea0': 'Pink',
  '#e95214': 'Orange',
  '#ffd60a': 'Yellow',
  '#34c759': 'Green',
  '#0aabb5': 'Teal',
  '#0a84ff': 'Blue',
  '#7c3aed': 'Purple',
  '#e02424': 'Red',
};

/// Common colours, plus a field for any other one.
class ColorField extends StatefulWidget {
  const ColorField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;

  /// `#rrggbb`, or anything else for no colour.
  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<ColorField> createState() => _ColorFieldState();
}

class _ColorFieldState extends State<ColorField> {
  late final _code = TextEditingController(text: _hex);

  String get _hex => parseHexColor(widget.value) == null
      ? ''
      : widget.value.substring(1).toLowerCase();

  @override
  void didUpdateWidget(ColorField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && _code.text.toLowerCase() != _hex) {
      _code.text = _hex;
    }
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    final current = widget.value.toLowerCase();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.label),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final MapEntry(key: hex, value: name) in _swatches.entries)
              Semantics(
                button: true,
                selected: hex == current,
                label: '${widget.label}: $name',
                child: InkResponse(
                  radius: 24,
                  onTap: () => widget.onChanged(hex),
                  child: SizedBox.square(
                    dimension: kTarget,
                    child: Center(
                      child: Container(
                        width: 34,
                        height: 34,
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          borderRadius: style.pill,
                          border: Border.all(
                            color: hex == current
                                ? style.primary
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: parseHexColor(hex),
                            borderRadius: style.pill,
                            border: Border.all(color: style.colors.line),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            SizedBox(
              width: 116,
              child: TextField(
                controller: _code,
                decoration: blobInput(style).copyWith(
                  prefixText: '#',
                  hintText: 'rrggbb',
                  semanticCounterText: '',
                ),
                style: TextStyle(color: style.colors.foreground, fontSize: 14),
                cursorColor: style.primary,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
                  LengthLimitingTextInputFormatter(6),
                ],
                onChanged: (v) {
                  if (v.length == 6) widget.onChanged('#${v.toLowerCase()}');
                },
              ),
            ),
          ],
        ),
      ],
    );
  }
}

InputDecoration blobInput(BlobStyle style) {
  OutlineInputBorder border(Color c, double width) => OutlineInputBorder(
        borderRadius: style.radius(24),
        borderSide: BorderSide(color: c, width: width),
      );
  return InputDecoration(
    isDense: true,
    filled: true,
    fillColor: style.colors.background,
    hintStyle: TextStyle(color: style.colors.muted),
    prefixStyle: TextStyle(color: style.colors.muted, fontSize: 14),
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    enabledBorder: border(style.colors.line, 1),
    focusedBorder: border(style.primary, 2),
  );
}

class Hint extends StatelessWidget {
  const Hint(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: BlobStyle.of(context).colors.muted));
}

class NoticeBar extends StatelessWidget {
  const NoticeBar({super.key, required this.message, required this.onDismiss});
  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.only(left: 16, right: 4),
        decoration: BoxDecoration(
          color: style.colors.surface,
          borderRadius: style.panel,
          border: Border.all(color: style.secondary),
        ),
        child: Row(
          children: [
            Icon(LucideIcons300.triangleAlert, size: 18, color: style.secondary),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(message),
              ),
            ),
            BlobIconButton(
              icon: LucideIcons300.x,
              label: 'Dismiss',
              onPressed: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}
