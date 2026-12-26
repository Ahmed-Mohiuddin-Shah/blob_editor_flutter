/// The shell both editors share: top bar, canvas, tools, and how they are arranged.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_300.dart';

import 'chrome.dart';
import 'controls.dart';

class ToolItem<T> {
  const ToolItem(this.id, this.label, this.icon);
  final T id;
  final String label;
  final IconData icon;
}

/// Theme, background and safe area around either editor.
class EditorSurface extends StatelessWidget {
  const EditorSurface({
    super.key,
    required this.themeMode,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.blocky,
    required this.child,
  });

  final BlobThemeMode themeMode;
  final Color primary;
  final Color onPrimary;
  final Color secondary;
  final bool blocky;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = BlobChromeColors.resolve(
      themeMode,
      MediaQuery.platformBrightnessOf(context),
    );
    return BlobStyle(
      colors: colors,
      primary: primary,
      onPrimary: onPrimary,
      secondary: secondary,
      blocky: blocky,
      child: Theme(
        data: ThemeData(
          brightness: colors.isDark ? Brightness.dark : Brightness.light,
          colorScheme: ColorScheme.fromSeed(
            seedColor: primary,
            brightness: colors.isDark ? Brightness.dark : Brightness.light,
            primary: primary,
          ),
          splashFactory: InkRipple.splashFactory,
          // Every Material below takes its text style from here.
          textTheme: TextTheme(
            bodyMedium: TextStyle(
              color: colors.foreground,
              fontSize: 14,
              height: 1.4,
              letterSpacing: 0,
            ),
          ),
        ),
        // The editor's theme can differ from the phone's, so the clock and battery must follow it.
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: (colors.isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark)
              .copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: colors.background,
            systemNavigationBarIconBrightness:
                colors.isDark ? Brightness.light : Brightness.dark,
          ),
          child: Material(
            color: colors.background,
            child: IconTheme(
              data: IconThemeData(color: colors.foreground),
              child: SafeArea(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

class EditorHeader extends StatelessWidget {
  const EditorHeader({
    super.key,
    required this.onUndo,
    required this.onRedo,
    required this.onExport,
    required this.exporting,
    this.title,
    this.onCancel,
    this.cancelLabel,
    this.exportLabel,
    this.actions = const [],
  });

  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final VoidCallback? onExport;
  final bool exporting;
  final Widget? title;
  final VoidCallback? onCancel;
  final String? cancelLabel;
  final String? exportLabel;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
        // Five controls share this row, so very large text has to stop somewhere.
        maxScaleFactor: 1.4,
        child: _row(),
      );

  Widget _row() => Row(
        children: [
          if (onCancel != null)
            BlobIconButton(
              icon: LucideIcons300.arrowLeft,
              label: cancelLabel ?? 'Back',
              onPressed: onCancel,
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: DefaultTextStyle.merge(
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                child: title ?? const SizedBox.shrink(),
              ),
            ),
          ),
          ...actions,
          BlobIconButton(
            icon: LucideIcons300.undo2,
            label: 'Undo',
            onPressed: onUndo,
          ),
          BlobIconButton(
            icon: LucideIcons300.redo2,
            label: 'Redo',
            onPressed: onRedo,
          ),
          const SizedBox(width: 4),
          BlobButton(
            label: exportLabel ?? 'Export',
            primary: true,
            busy: exporting,
            onPressed: onExport,
          ),
        ],
      );
}

/// Arranges the parts. Narrow: canvas on top and in view, tools at the bottom, settings between.
/// Wide: tools and settings beside the canvas.
class EditorFrame<T> extends StatelessWidget {
  const EditorFrame({
    super.key,
    required this.header,
    required this.stage,
    required this.tools,
    required this.active,
    required this.onTool,
    required this.panel,
    this.notice,
    this.timeline,
    this.previews,
    this.showPreviews = false,
  });

  /// Told whether the wide layout is in use.
  final Widget Function(bool wide) header;

  /// Fills whatever space it gets.
  final Widget stage;
  final List<ToolItem<T>> tools;
  final T? active;
  final ValueChanged<T?> onTool;

  /// Settings of the active tool.
  final List<Widget> panel;
  final Widget? notice;
  final Widget? timeline;
  final Widget Function(Axis axis)? previews;

  /// Narrow layout only; wide ones always have room.
  final bool showPreviews;

  /// Outlines of objects larger than the canvas would otherwise run over the top bar.
  Widget get _stage => ClipRect(child: stage);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          final height = box.maxHeight;
          final wide = height.isFinite &&
              (box.maxWidth >= 800 ||
                  (box.maxWidth >= 560 && box.maxWidth > height));
          final title =
              tools.where((t) => t.id == active).firstOrNull?.label ?? '';
          final sheet = active == null
              ? null
              : _ToolPanel(
                  key: ValueKey(active),
                  title: title,
                  onClose: () => onTool(null),
                  children: panel,
                );
          return Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                header(wide),
                ?notice,
                if (wide)
                  Expanded(child: _wide(box, sheet))
                else ...[
                  if (showPreviews) ?previews?.call(Axis.horizontal),
                  if (height.isFinite)
                    Expanded(child: _stage)
                  else
                    // Inside a scrolling page there is no height to fill.
                    SizedBox(height: math.min(box.maxWidth, 560), child: _stage),
                  if (height > 420) ?timeline,
                  if (sheet != null)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            height.isFinite ? height * 0.42 : double.infinity,
                      ),
                      child: sheet,
                    ),
                  if (height > 340)
                    _ToolNav(
                      tools: tools,
                      active: active,
                      onTool: onTool,
                      axis: Axis.horizontal,
                    ),
                ],
              ],
            ),
          );
        },
      );

  Widget _wide(BoxConstraints box, Widget? sheet) => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          SizedBox(
            width: 80,
            child: _ToolNav(
              tools: tools,
              active: active,
              onTool: onTool,
              axis: Axis.vertical,
            ),
          ),
          if (sheet != null)
            SizedBox(
              width: math.min(300, box.maxWidth * 0.36),
              child: Align(alignment: Alignment.topCenter, child: sheet),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [Expanded(child: _stage), ?timeline],
            ),
          ),
          if (previews != null && box.maxWidth >= 900)
            SingleChildScrollView(child: previews!(Axis.vertical)),
        ],
      );
}

class _ToolPanel extends StatelessWidget {
  const _ToolPanel({
    super.key,
    required this.title,
    required this.onClose,
    required this.children,
  });

  final String title;
  final VoidCallback onClose;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: style.colors.surface,
        borderRadius: style.panel,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      label: title,
                      excludeSemantics: true,
                      child: Text(
                        title.toUpperCase(),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 12 * 0.18,
                          color: style.colors.muted,
                        ),
                      ),
                    ),
                  ),
                  BlobIconButton(
                    icon: LucideIcons300.x,
                    label: 'Close ${title.toLowerCase()} settings',
                    onPressed: onClose,
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    for (final c in children)
                      c is BlobButton
                          ? Align(alignment: Alignment.centerLeft, child: c)
                          : c,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolNav<T> extends StatelessWidget {
  const _ToolNav({
    required this.tools,
    required this.active,
    required this.onTool,
    required this.axis,
  });

  final List<ToolItem<T>> tools;
  final T? active;
  final ValueChanged<T?> onTool;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final style = BlobStyle.of(context);
    Widget item(ToolItem<T> t) {
      final on = t.id == active;
      return Semantics(
        button: true,
        selected: on,
        label: t.label,
        excludeSemantics: true,
        onTap: () => onTool(on ? null : t.id),
        child: InkWell(
          borderRadius: style.radius(16),
          onTap: () => onTool(on ? null : t.id),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 56,
              minHeight: axis == Axis.vertical ? 60 : 52,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 2,
                children: [
                  Icon(
                    t.icon,
                    size: 20,
                    color: on ? style.primary : style.colors.muted,
                  ),
                  Text(
                    t.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: on ? style.colors.foreground : style.colors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (axis == Axis.vertical) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: tools.map(item).toList(),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: box.maxWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: tools.map(item).toList(),
          ),
        ),
      ),
    );
  }
}

/// Shown instead of the editor. Without a [message] it is loading.
class EditorMessage extends StatefulWidget {
  const EditorMessage({super.key, this.message, this.buttons = const []});
  final String? message;
  final List<Widget> buttons;

  @override
  State<EditorMessage> createState() => _EditorMessageState();
}

class _EditorMessageState extends State<EditorMessage>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
    lowerBound: 0.45,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(EditorMessage old) {
    super.didUpdateWidget(old);
    _run();
  }

  void _run() {
    if (widget.message == null && !MediaQuery.disableAnimationsOf(context)) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 448),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 20,
              children: [
                if (widget.message == null)
                  FadeTransition(
                    opacity: _pulse,
                    child: Container(
                      width: 180,
                      height: 180,
                      decoration: BoxDecoration(
                        color: BlobStyle.of(context).colors.control,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.elliptical(76, 86),
                          topRight: Radius.elliptical(104, 74),
                          bottomRight: Radius.elliptical(70, 106),
                          bottomLeft: Radius.elliptical(110, 94),
                        ),
                      ),
                    ),
                  ),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    widget.message ?? 'Opening your media…',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (widget.buttons.isNotEmpty)
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: widget.buttons,
                  ),
              ],
            ),
          ),
        ),
      );
}
