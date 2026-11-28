import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

final useLiquidGlass = ValueNotifier(false);

class AppGlassScope extends InheritedNotifier<ValueNotifier<bool>> {
  AppGlassScope({super.key, required super.child})
    : super(notifier: useLiquidGlass);

  static bool enabledOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AppGlassScope>()
          ?.notifier
          ?.value ??
      false;
}

/// One bounded layer per toolbar, never per scrolling list item.
class AppGlassSurface extends StatelessWidget {
  const AppGlassSurface({
    super.key,
    required this.child,
    this.tint,
    this.radius = 16,
    this.fallbackDecoration,
    this.padding,
  });

  final Widget child;
  final Color? tint;
  final double radius;
  final Decoration? fallbackDecoration;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    if (!AppGlassScope.enabledOf(context)) {
      final decoration = fallbackDecoration;
      return decoration == null
          ? content
          : DecoratedBox(decoration: decoration, child: content);
    }
    final theme = Theme.of(context);
    final color = tint ?? theme.colorScheme.surface;
    return LiquidGlass.withOwnLayer(
      shape: LiquidRoundedRectangle(borderRadius: radius),
      settings: LiquidGlassSettings(
        glassColor: color.withValues(alpha: 0.62),
        blur: 9,
        thickness: 10,
        lightIntensity: theme.brightness == Brightness.dark ? 0 : 0.35,
      ),
      child: content,
    );
  }
}

/// For a bounded header Stack: the top rim is outside the clipped viewport.
class FlushTopGlassBackdrop extends StatelessWidget {
  const FlushTopGlassBackdrop({super.key});

  @override
  Widget build(BuildContext context) => const Positioned(
    top: -32,
    left: 0,
    right: 0,
    bottom: 0,
    child: IgnorePointer(child: AppGlassSurface(child: SizedBox.expand())),
  );
}

class ThreadGlassHeader extends StatelessWidget {
  const ThreadGlassHeader({super.key, required this.title});

  final Widget title;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final icons = Theme.of(context).brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    return SliverAppBar(
      // Only the status-bar inset stays pinned. The toolbar still scrolls away.
      toolbarHeight: 0,
      collapsedHeight: 0,
      expandedHeight: kToolbarHeight,
      pinned: true,
      floating: true,
      snap: true,
      automaticallyImplyLeading: false,
      forceMaterialTransparency: true,
      systemOverlayStyle: icons.copyWith(
        statusBarColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
      ),
      flexibleSpace: Stack(
        fit: StackFit.expand,
        children: [
          const FlushTopGlassBackdrop(),
          Positioned.fill(
            top: top,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.bottomCenter,
                minHeight: kToolbarHeight,
                maxHeight: kToolbarHeight,
                child: AppBar(
                  primary: false,
                  centerTitle: false,
                  forceMaterialTransparency: true,
                  title: title,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

AppBar forumAppBar(
  BuildContext context, {
  Widget? title,
  Widget? leading,
  List<Widget>? actions,
  PreferredSizeWidget? bottom,
  Color? backgroundColor,
  Color? glassTint,
  double? elevation,
  bool? centerTitle,
  IconThemeData? iconTheme,
}) {
  final glass = AppGlassScope.enabledOf(context);
  return AppBar(
    title: title,
    leading: leading,
    actions: actions,
    bottom: bottom,
    centerTitle: centerTitle,
    iconTheme: iconTheme,
    backgroundColor: glass ? Colors.transparent : backgroundColor,
    forceMaterialTransparency: glass,
    elevation: glass ? 0 : elevation,
    flexibleSpace: glass
        ? AppGlassSurface(tint: glassTint, child: const SizedBox.expand())
        : null,
  );
}
