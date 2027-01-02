import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Motion system (Ahmed priority v1.11): spring physics everywhere,
/// capped and cheap for Helio G100. Every widget here honors the
/// reduce-motion setting + platform disableAnimations: durations
/// collapse to zero, no stagger, no shimmer loop.
abstract final class Motion {
  /// Springy overshoot for indicators / press release.
  static const spring = Cubic(0.34, 1.45, 0.64, 1);

  /// Gentle settle for page / tab transitions.
  static const settle = Cubic(0.22, 1.0, 0.36, 1);

  static const press = Duration(milliseconds: 160);
  static const tab = Duration(milliseconds: 320);
  static const page = Duration(milliseconds: 380);
  static const staggerStep = Duration(milliseconds: 28);

  /// Entrance stagger is capped so long lists never queue seconds
  /// of animation (frame budget on midrange phones).
  static const staggerCap = 12;

  static bool reduced(BuildContext context) =>
      context.soft.reduceMotion || MediaQuery.disableAnimationsOf(context);

  static Duration dur(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;
}

/// Page transition (v2.2.2): direction-aware slide + fade.
/// Entering screens slide in from the forward edge — right in LTR,
/// left in RTL — and popping reverses the same slide, so back
/// always travels opposite to forward. The outgoing screen drifts
/// a short parallax the other way. Applied globally via
/// PageTransitionsTheme in main.dart; reduce-motion returns the
/// child untouched (no slowdown, no animation).
class SpringPageTransitionsBuilder extends PageTransitionsBuilder {
  const SpringPageTransitionsBuilder();

  /// Forward-edge sign: +1 enters from the right (LTR), -1 from
  /// the left (RTL).
  static double forwardSign(BuildContext context) =>
      Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (Motion.reduced(context)) return child;
    final sign = forwardSign(context);
    final curved = CurvedAnimation(parent: animation, curve: Motion.settle);
    final fade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: animation, curve: const Interval(0, 0.6)),
    );
    final parallax =
        Tween<Offset>(begin: Offset.zero, end: Offset(-0.12 * sign, 0)).animate(
          CurvedAnimation(parent: secondaryAnimation, curve: Motion.settle),
        );
    return SlideTransition(
      position: parallax,
      child: FadeTransition(
        opacity: fade,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: Offset(0.28 * sign, 0),
            end: Offset.zero,
          ).animate(curved),
          child: RepaintBoundary(child: child),
        ),
      ),
    );
  }
}

const springPageTransitions = PageTransitionsTheme(
  builders: {
    TargetPlatform.android: SpringPageTransitionsBuilder(),
    TargetPlatform.iOS: SpringPageTransitionsBuilder(),
    TargetPlatform.linux: SpringPageTransitionsBuilder(),
    TargetPlatform.windows: SpringPageTransitionsBuilder(),
    TargetPlatform.macOS: SpringPageTransitionsBuilder(),
  },
);

/// List/grid item entrance: fade + rise, staggered by index,
/// capped at [Motion.staggerCap]. One-shot, RepaintBoundary-wrapped.
class StaggerEntrance extends StatelessWidget {
  const StaggerEntrance({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context) || index >= Motion.staggerCap) return child;
    final delay = Motion.staggerStep * index;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.tab + delay,
      curve: Motion.settle,
      builder: (context, value, child) {
        // Hold at 0 during this item's stagger delay slice.
        final total = (Motion.tab + delay).inMilliseconds;
        final start = delay.inMilliseconds / total;
        final t = value <= start
            ? 0.0
            : ((value - start) / (1 - start)).clamp(0.0, 1.0);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - t)),
            child: child,
          ),
        );
      },
      child: RepaintBoundary(child: child),
    );
  }
}

/// Shared-element cover: same tag in list and details flies the
/// cover between screens. Tag must be unique per work+source.
class HeroCover extends StatelessWidget {
  const HeroCover({super.key, required this.tag, required this.child});

  final String tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return Hero(
      tag: 'cover:$tag',
      flightShuttleBuilder: (_, animation, _, _, _) => FadeTransition(
        opacity: animation.drive(Tween(begin: 0.6, end: 1)),
        child: child,
      ),
      child: child,
    );
  }
}

/// Loading shimmer placeholder (cover-shaped by default). Single
/// repeating gradient, stops entirely under reduce-motion.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({super.key, this.width, this.height, this.radius = 16});

  final double? width;
  final double? height;
  final double radius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final x = _c.value * 2 - 1;
          return Container(
            width: widget.width,
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              gradient: LinearGradient(
                begin: Alignment(x - 1, 0),
                end: Alignment(x + 1, 0),
                colors: [t.inset, t.inset.withValues(alpha: 0.45), t.inset],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Animated body switch for partition tabs / bottom nav pages:
/// cross-fade + slide toward travel direction, spring settle.
class MotionSwitcher extends StatelessWidget {
  const MotionSwitcher({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return AnimatedSwitcher(
      duration: Motion.tab,
      switchInCurve: Motion.settle,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.02, 0),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(index), child: child),
    );
  }
}
