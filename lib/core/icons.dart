import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Our own drawn rounded line icons (24-unit grid, round caps/joins),
/// so the app's icon language is original instead of stock glyphs.
/// Use like [Icon]: `NounIcon(NounIconName.search, size: 22, color: …)`.
/// [NounIcon.filled] fills closed shapes where that reads well and
/// thickens the stroke elsewhere (selected states).
enum NounIconName {
  search,
  sort,
  filter,
  bookmark,
  download,
  trash,
  settings,
  chevronRight,
  chevronLeft,
  play,
  book,
  chart,
  clock,
  flame,
  check,
  close,
  plus,
  globe,
  layers,
  eye,
  eyeOff,
  wifi,
  database,
  refresh,
  palette,
  grid,
  list,
  history,
  bell,
  shield,
  zap,
  maximize,
  volume,
  sun,
  sparkles,
  compass,
  headphones,
  pause,
  skipBack,
  skipForward,
  moon,
  rss,
  key,
  external,
  folder,
  tv,
  film,
}

class NounIcon extends StatelessWidget {
  const NounIcon(
    this.name, {
    super.key,
    this.size = 24,
    this.color,
    this.filled = false,
  });

  final NounIconName name;
  final double size;
  final Color? color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final resolved =
        color ?? IconTheme.of(context).color ?? context.soft.textPrimary;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _NounIconPainter(name, resolved, filled)),
    );
  }
}

class _NounIconPainter extends CustomPainter {
  const _NounIconPainter(this.name, this.color, this.filled);

  final NounIconName name;
  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale, scale);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = filled ? 2.4 : 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;

    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), stroke);
    void path(Path p, {bool fillable = false}) {
      if (filled && fillable) canvas.drawPath(p, fill);
      canvas.drawPath(p, stroke);
    }

    void circle(double cx, double cy, double r, {bool fillable = false}) {
      if (filled && fillable) canvas.drawCircle(Offset(cx, cy), r, fill);
      canvas.drawCircle(Offset(cx, cy), r, stroke);
    }

    void dot(double cx, double cy, [double r = 1.4]) =>
        canvas.drawCircle(Offset(cx, cy), r, fill);

    Path poly(List<(double, double)> pts, {bool close = false}) {
      final p = Path()..moveTo(pts.first.$1, pts.first.$2);
      for (final pt in pts.skip(1)) {
        p.lineTo(pt.$1, pt.$2);
      }
      if (close) p.close();
      return p;
    }

    switch (name) {
      case NounIconName.search:
        circle(10.5, 10.5, 6.5);
        line(15.5, 15.5, 20.5, 20.5);
      case NounIconName.sort:
        line(4, 6, 20, 6);
        line(7, 12, 17, 12);
        line(10, 18, 14, 18);
      case NounIconName.filter:
        path(
          poly([
            (4, 5),
            (20, 5),
            (14, 12.5),
            (14, 19),
            (10, 21),
            (10, 12.5),
          ], close: true),
          fillable: true,
        );
      case NounIconName.bookmark:
        path(
          poly([(7, 4), (17, 4), (17, 20), (12, 16), (7, 20)], close: true),
          fillable: true,
        );
      case NounIconName.download:
        line(12, 4, 12, 15);
        path(poly([(7, 10.5), (12, 15.5), (17, 10.5)]));
        path(poly([(5, 16.5), (5, 20), (19, 20), (19, 16.5)]));
      case NounIconName.trash:
        line(4, 7, 20, 7);
        path(poly([(9.5, 7), (9.5, 4.5), (14.5, 4.5), (14.5, 7)]));
        path(poly([(6, 7), (7, 20), (17, 20), (18, 7)]), fillable: true);
        line(10, 11, 10.3, 16);
        line(14, 11, 13.7, 16);
      case NounIconName.settings:
        circle(12, 12, 3.2, fillable: true);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          line(
            12 + 5.6 * math.cos(a),
            12 + 5.6 * math.sin(a),
            12 + 8.4 * math.cos(a),
            12 + 8.4 * math.sin(a),
          );
        }
        circle(12, 12, 5.6);
      case NounIconName.chevronRight:
        path(poly([(9, 5), (16, 12), (9, 19)]));
      case NounIconName.chevronLeft:
        path(poly([(15, 5), (8, 12), (15, 19)]));
      case NounIconName.play:
        path(poly([(8, 5), (19, 12), (8, 19)], close: true), fillable: true);
      case NounIconName.book:
        final p = Path()
          ..moveTo(12, 6.5)
          ..cubicTo(10, 4.8, 7, 4.2, 4.5, 4.8)
          ..lineTo(4.5, 19)
          ..cubicTo(7, 18.4, 10, 19, 12, 20.5)
          ..cubicTo(14, 19, 17, 18.4, 19.5, 19)
          ..lineTo(19.5, 4.8)
          ..cubicTo(17, 4.2, 14, 4.8, 12, 6.5)
          ..close();
        path(p, fillable: true);
        line(12, 6.5, 12, 20.5);
      case NounIconName.chart:
        if (filled) {
          for (final (x, top) in [(5.0, 13.0), (10.5, 6.0), (16.0, 10.0)]) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTRB(x, top, x + 3.4, 20),
                const Radius.circular(1.4),
              ),
              fill,
            );
          }
        } else {
          line(6.5, 20, 6.5, 13);
          line(12, 20, 12, 6);
          line(17.5, 20, 17.5, 10);
        }
        line(4, 20.5, 20, 20.5);
      case NounIconName.clock:
        circle(12, 12, 8.5);
        path(poly([(12, 7.5), (12, 12), (15.5, 14)]));
      case NounIconName.flame:
        final p = Path()
          ..moveTo(12, 3)
          ..cubicTo(12.8, 6.5, 17, 8.8, 17, 13.8)
          ..arcToPoint(
            const Offset(7, 13.8),
            radius: const Radius.circular(5),
            clockwise: false,
          )
          ..cubicTo(7, 10.6, 8.8, 8.6, 10, 6.6)
          ..cubicTo(10.7, 8.2, 11.5, 9, 12.6, 9.4)
          ..cubicTo(12.1, 7.2, 12, 5, 12, 3)
          ..close();
        path(p, fillable: true);
      case NounIconName.check:
        path(poly([(4.5, 12.5), (9.5, 17.5), (19.5, 6.5)]));
      case NounIconName.close:
        line(6, 6, 18, 18);
        line(18, 6, 6, 18);
      case NounIconName.plus:
        line(12, 5, 12, 19);
        line(5, 12, 19, 12);
      case NounIconName.globe:
        circle(12, 12, 8.5);
        canvas.drawOval(
          Rect.fromCenter(center: const Offset(12, 12), width: 9, height: 17),
          stroke,
        );
        line(3.5, 12, 20.5, 12);
      case NounIconName.layers:
        path(
          poly([(12, 4), (20, 8.5), (12, 13), (4, 8.5)], close: true),
          fillable: true,
        );
        path(poly([(4, 13), (12, 17.5), (20, 13)]));
        path(poly([(4, 16.8), (12, 21.3), (20, 16.8)]));
      case NounIconName.eye:
        final p = Path()
          ..moveTo(3, 12)
          ..cubicTo(6, 6.5, 9, 5, 12, 5)
          ..cubicTo(15, 5, 18, 6.5, 21, 12)
          ..cubicTo(18, 17.5, 15, 19, 12, 19)
          ..cubicTo(9, 19, 6, 17.5, 3, 12)
          ..close();
        path(p);
        circle(12, 12, 3, fillable: true);
      case NounIconName.eyeOff:
        final p = Path()
          ..moveTo(4.5, 6.5)
          ..cubicTo(7, 5.2, 9.5, 5, 12, 5)
          ..cubicTo(15, 5, 18, 6.5, 21, 12)
          ..cubicTo(19, 15, 16.8, 17, 14.5, 18)
          ..moveTo(3, 12)
          ..cubicTo(4.2, 14.6, 6, 16.4, 8, 17.6);
        path(p);
        line(4, 4, 20, 20);
      case NounIconName.wifi:
        for (final r in [4.5, 8.0, 11.5]) {
          canvas.drawArc(
            Rect.fromCircle(center: const Offset(12, 18), radius: r),
            math.pi * 1.25,
            math.pi * 0.5,
            false,
            stroke,
          );
        }
        dot(12, 18.5, 1.7);
      case NounIconName.database:
        canvas.drawOval(
          Rect.fromCenter(center: const Offset(12, 6), width: 14, height: 6),
          stroke,
        );
        path(poly([(5, 6), (5, 18)]));
        path(poly([(19, 6), (19, 18)]));
        canvas.drawArc(
          Rect.fromCenter(center: const Offset(12, 18), width: 14, height: 6),
          0,
          math.pi,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCenter(center: const Offset(12, 12), width: 14, height: 6),
          0,
          math.pi,
          false,
          stroke,
        );
      case NounIconName.refresh:
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(12, 12), radius: 7.5),
          -math.pi * 0.35,
          math.pi * 1.65,
          false,
          stroke,
        );
        path(poly([(19.8, 4.2), (19.6, 9.2), (14.8, 8.2)]));
      case NounIconName.palette:
        circle(12, 12, 8.5);
        dot(8.5, 9.5, 1.5);
        dot(13.5, 7.8, 1.5);
        dot(16.5, 12, 1.5);
        circle(9, 15.5, 1.8);
      case NounIconName.grid:
        for (final (x, y) in [
          (4.5, 4.5),
          (13.5, 4.5),
          (4.5, 13.5),
          (13.5, 13.5),
        ]) {
          final rrect = RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, 6.5, 6.5),
            const Radius.circular(2),
          );
          if (filled) canvas.drawRRect(rrect, fill);
          canvas.drawRRect(rrect, stroke);
        }
      case NounIconName.list:
        for (final y in [6.0, 12.0, 18.0]) {
          dot(5.5, y, 1.5);
          line(9.5, y, 20, y);
        }
      case NounIconName.history:
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(12, 13), radius: 7.5),
          math.pi * 0.75,
          math.pi * 1.6,
          false,
          stroke,
        );
        path(poly([(4.2, 4.5), (4.6, 9.5), (9.4, 8.4)]));
        path(poly([(12, 9.5), (12, 13), (15, 14.8)]));
      case NounIconName.bell:
        final p = Path()
          ..moveTo(6, 17)
          ..lineTo(6, 11)
          ..arcToPoint(const Offset(18, 11), radius: const Radius.circular(6))
          ..lineTo(18, 17)
          ..close();
        path(p, fillable: true);
        line(4, 17, 20, 17);
        dot(12, 20.2, 1.6);
      case NounIconName.shield:
        final p = Path()
          ..moveTo(12, 3.5)
          ..lineTo(19, 6)
          ..lineTo(19, 12)
          ..cubicTo(19, 16.5, 16, 19.5, 12, 20.8)
          ..cubicTo(8, 19.5, 5, 16.5, 5, 12)
          ..lineTo(5, 6)
          ..close();
        path(p, fillable: true);
        if (!filled) {
          path(poly([(8.8, 12), (11.2, 14.4), (15.4, 9.6)]));
        }
      case NounIconName.zap:
        path(
          poly([
            (13, 3),
            (5.5, 13.5),
            (11, 13.5),
            (9.5, 21),
            (18.5, 10),
            (13, 10),
          ], close: true),
          fillable: true,
        );
      case NounIconName.maximize:
        path(poly([(9, 4.5), (4.5, 4.5), (4.5, 9)]));
        path(poly([(15, 4.5), (19.5, 4.5), (19.5, 9)]));
        path(poly([(19.5, 15), (19.5, 19.5), (15, 19.5)]));
        path(poly([(9, 19.5), (4.5, 19.5), (4.5, 15)]));
      case NounIconName.volume:
        path(
          poly([
            (4.5, 9.5),
            (8.5, 9.5),
            (14, 5),
            (14, 19),
            (8.5, 14.5),
            (4.5, 14.5),
          ], close: true),
          fillable: true,
        );
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(15.5, 12), radius: 4),
          -math.pi / 3,
          math.pi * 2 / 3,
          false,
          stroke,
        );
        canvas.drawArc(
          Rect.fromCircle(center: const Offset(15.5, 12), radius: 7),
          -math.pi / 3,
          math.pi * 2 / 3,
          false,
          stroke,
        );
      case NounIconName.sparkles:
        path(
          poly([
            (12, 4),
            (13.8, 10.2),
            (20, 12),
            (13.8, 13.8),
            (12, 20),
            (10.2, 13.8),
            (4, 12),
            (10.2, 10.2),
          ], close: true),
          fillable: true,
        );
        dot(19, 5, 1.3);
        dot(5, 19, 1.3);
      case NounIconName.compass:
        circle(12, 12, 8.5);
        path(
          poly([
            (15.5, 8.5),
            (13.5, 13.5),
            (8.5, 15.5),
            (10.5, 10.5),
          ], close: true),
          fillable: true,
        );
      case NounIconName.headphones:
        path(
          Path()
            ..moveTo(5, 16)
            ..lineTo(5, 12)
            ..arcToPoint(const Offset(19, 12), radius: const Radius.circular(7))
            ..lineTo(19, 16),
        );
        for (final x in [3.5, 16.5]) {
          final rrect = RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 13.5, 4, 7),
            const Radius.circular(2),
          );
          if (filled) canvas.drawRRect(rrect, fill);
          canvas.drawRRect(rrect, stroke);
        }
        path(poly([(19, 20.5), (19, 21.5), (15, 21.5)]));
      case NounIconName.pause:
        for (final x in [6.5, 14.0]) {
          final rrect = RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 5, 3.5, 14),
            const Radius.circular(1.6),
          );
          if (filled) canvas.drawRRect(rrect, fill);
          canvas.drawRRect(rrect, stroke);
        }
      case NounIconName.skipBack:
        path(
          poly([(19, 5.5), (9, 12), (19, 18.5)], close: true),
          fillable: true,
        );
        line(5.5, 5.5, 5.5, 18.5);
      case NounIconName.skipForward:
        path(
          poly([(5, 5.5), (15, 12), (5, 18.5)], close: true),
          fillable: true,
        );
        line(18.5, 5.5, 18.5, 18.5);
      case NounIconName.moon:
        final p = Path()
          ..moveTo(19.5, 15.5)
          ..arcToPoint(
            const Offset(8.5, 4.5),
            radius: const Radius.circular(8.5),
            clockwise: false,
          )
          ..arcToPoint(
            const Offset(19.5, 15.5),
            radius: const Radius.circular(6.8),
            clockwise: false,
          )
          ..close();
        path(p, fillable: true);
      case NounIconName.rss:
        dot(6, 18, 1.8);
        for (final r in [6.0, 10.5]) {
          canvas.drawArc(
            Rect.fromCircle(center: const Offset(5, 19), radius: r),
            -math.pi / 2,
            math.pi / 2,
            false,
            stroke,
          );
        }
      case NounIconName.key:
        circle(8, 15, 4.5, fillable: true);
        line(11.2, 11.8, 19.5, 3.5);
        line(15.5, 7.5, 18.5, 10.5);
        line(18, 5, 20.5, 7.5);
      case NounIconName.external:
        path(poly([(10, 5), (5, 5), (5, 19), (19, 19), (19, 14)]));
        line(13.5, 4.5, 19.5, 4.5);
        line(19.5, 4.5, 19.5, 10.5);
        line(19.5, 4.5, 11, 13);
      case NounIconName.tv:
        path(
          poly([(4, 7), (20, 7), (20, 18), (4, 18)], close: true),
          fillable: true,
        );
        line(9, 21, 15, 21);
        line(12, 18, 12, 21);
      case NounIconName.film:
        path(
          poly([(4, 4), (20, 4), (20, 20), (4, 20)], close: true),
          fillable: true,
        );
        line(8, 4, 8, 20);
        line(16, 4, 16, 20);
        line(4, 9, 8, 9);
        line(4, 15, 8, 15);
        line(16, 9, 20, 9);
        line(16, 15, 20, 15);
      case NounIconName.folder:
        final p = Path()
          ..moveTo(3.5, 7)
          ..lineTo(9.5, 7)
          ..lineTo(11.5, 9.5)
          ..lineTo(20.5, 9.5)
          ..lineTo(20.5, 18.5)
          ..lineTo(3.5, 18.5)
          ..close();
        path(p, fillable: true);
      case NounIconName.sun:
        circle(12, 12, 4.2, fillable: true);
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          line(
            12 + 6.4 * math.cos(a),
            12 + 6.4 * math.sin(a),
            12 + 8.8 * math.cos(a),
            12 + 8.8 * math.sin(a),
          );
        }
    }
  }

  @override
  bool shouldRepaint(_NounIconPainter old) =>
      old.name != name || old.color != color || old.filled != filled;
}

/// Circular glass button: [icon] is a [NounIconName], an [IconData],
/// or a ready widget. Selected fills with the accent (filled icon).
class GlassCircleButton extends StatelessWidget {
  const GlassCircleButton({
    super.key,
    required this.icon,
    this.onTap,
    this.tooltip,
    this.selected = false,
    this.size = 48,
    this.iconSize = 22,
  });

  final Object icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool selected;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    // Never below the 48dp minimum tap target, whatever size is asked.
    final effectiveSize = math.max(size, 48.0);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = selected ? t.onAccent : t.textPrimary;
    final Widget glyph = switch (icon) {
      NounIconName name => NounIcon(
        name,
        size: iconSize,
        color: fg,
        filled: selected,
      ),
      IconData data => Icon(data, size: iconSize, color: fg),
      Widget w => w,
      _ => const SizedBox.shrink(),
    };
    Widget button = Semantics(
      button: true,
      selected: selected,
      label: tooltip,
      child: PressScale(
        onTap: onTap,
        child: Container(
          width: effectiveSize,
          height: effectiveSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected
                ? t.accent
                : t.base.withValues(alpha: t.glass ? 0.55 : 1),
            border: Border.all(
              color: Colors.white.withValues(alpha: dark ? 0.22 : 0.65),
              width: 1,
            ),
            boxShadow: t.raised(3),
          ),
          child: Center(child: glyph),
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      button = Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

/// Small capsule label badge; [icon] is a [NounIconName], an
/// [IconData], or a ready widget. The label may be passed as
/// [label] (the screens' contract) or [text].
class CapsuleBadge extends StatelessWidget {
  const CapsuleBadge({
    super.key,
    String? label,
    String? text,
    this.icon,
    this.backgroundColor,
    this.foregroundColor,
  }) : text = text ?? label ?? '';

  final String text;
  String get label => text;
  final Object? icon;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final t = context.soft;
    final fg = foregroundColor ?? t.onAccent;
    final Widget? glyph = switch (icon) {
      NounIconName name => NounIcon(name, size: 12, color: fg, filled: true),
      IconData data => Icon(data, size: 12, color: fg),
      Widget w => w,
      _ => null,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor ?? t.accent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (glyph != null) ...[glyph, const SizedBox(width: 4)],
          Text(
            text,
            style: TextStyle(
              color: fg,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// Back-compat aliases (pre-noun names).
typedef PacIcon = NounIcon;
typedef PacIconName = NounIconName;
