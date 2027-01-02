import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otter_kit/otter_kit.dart';

void main() {
  test('OtterStamp.stampAt keyframe progression', () {
    final start = OtterStamp.stampAt(0);
    expect(start.scale, closeTo(2.6, 0.01));
    expect(start.opacity, 0);

    final hold = OtterStamp.stampAt(0.5);
    expect(hold.scale, 1);
    expect(hold.opacity, 1);
    expect(hold.dy, 0);

    final end = OtterStamp.stampAt(1);
    expect(end.opacity, 0);
    expect(end.dy, -40);
  });

  test('OtterSparkle.star returns closed non-empty Path', () {
    final path = OtterSparkle.star(24);
    final bounds = path.getBounds();
    expect(bounds.width, closeTo(24, 0.1));
    expect(bounds.height, closeTo(24, 0.1));
  });

  testWidgets('OtterThemeReveal runs apply immediately when animations disabled', (tester) async {
    var applied = false;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: OtterThemeReveal(
            child: Builder(
              builder: (ctx) => GestureDetector(
                onTap: () => OtterThemeReveal.run(
                  ctx,
                  const Offset(20, 20),
                  () => applied = true,
                ),
                child: const Text('toggle'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('toggle'));
    await tester.pump();
    expect(applied, isTrue);
  });

  testWidgets('OtterSpecularRim, OtterTilt3D, OtterMoodStage render under reduced motion', (tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              OtterSpecularRim(child: Text('rim')),
              OtterTilt3D(child: Text('tilt')),
              OtterMoodStage(
                mood: OtterMood.celebration,
                accent: Color(0xFF1FB6FF),
                size: 96,
                child: Text('mood'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('rim'), findsOneWidget);
    expect(find.text('tilt'), findsOneWidget);
    expect(find.text('mood'), findsOneWidget);
  });
}
