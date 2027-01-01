import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pacman_manga/core/motion.dart';
import 'package:pacman_manga/core/theme.dart';

Widget wrap(Widget child, {bool reduceMotion = false}) => MaterialApp(
  theme: buildTheme(dark: true, reduceMotion: reduceMotion),
  home: Scaffold(body: child),
);

void main() {
  group('v1.11 motion system', () {
    test('spring curves overshoot/settle and stagger is capped', () {
      expect(Motion.spring.transform(0.5), greaterThan(0.5));
      expect(Motion.settle.transform(1), 1);
      expect(Motion.staggerCap, lessThanOrEqualTo(12));
      expect(Motion.page.inMilliseconds, lessThanOrEqualTo(450));
    });

    testWidgets('stagger entrance finishes visible', (tester) async {
      await tester.pumpWidget(
        wrap(const StaggerEntrance(index: 3, child: Text('عمل'))),
      );
      await tester.pump(const Duration(milliseconds: 600));
      final opacity = tester.widget<Opacity>(find.byType(Opacity).first);
      expect(opacity.opacity, 1);
    });

    testWidgets('reduce motion: stagger and hero are static', (tester) async {
      await tester.pumpWidget(
        wrap(
          const StaggerEntrance(
            index: 0,
            child: HeroCover(tag: 'x', child: Text('غلاف')),
          ),
          reduceMotion: true,
        ),
      );
      expect(find.byType(Hero), findsNothing);
      expect(find.text('غلاف'), findsOneWidget);
    });

    testWidgets('shimmer renders and stops under reduce motion', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrap(const ShimmerBox(width: 80, height: 120), reduceMotion: true),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(ShimmerBox), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('motion switcher swaps content', (tester) async {
      await tester.pumpWidget(
        wrap(const MotionSwitcher(index: 0, child: Text('مانجا'))),
      );
      await tester.pumpWidget(
        wrap(const MotionSwitcher(index: 1, child: Text('أنمي'))),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('أنمي'), findsOneWidget);
    });
  });
}
