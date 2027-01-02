import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:otter_kit/otter_kit.dart';

void main() {
  test('OtterPalette 中性色与 helpers 与 GtColors 1:1 对齐', () {
    expect(OtterPalette.dark.canvas, const Color(0xFF0B0A14));
    expect(OtterPalette.dark.surface, const Color(0xFF13111E));
    expect(OtterPalette.dark.raised, const Color(0xFF1B1829));
    expect(OtterPalette.dark.line, const Color(0x12FFFFFF));
    expect(OtterPalette.dark.hi, const Color(0xFFF4F2FA));
    expect(OtterPalette.dark.mid, const Color(0xFFA09BB4));
    expect(OtterPalette.dark.lo, const Color(0xFF7F7A93));
    expect(OtterPalette.dark.raiseShadow, isEmpty);

    expect(OtterPalette.light.canvas, const Color(0xFFF5F4F8));
    expect(OtterPalette.light.surface, const Color(0xFFFFFFFF));
    expect(OtterPalette.light.raised, const Color(0xFFFFFFFF));
    expect(OtterPalette.light.line, const Color(0x1F17151F));
    expect(OtterPalette.light.hi, const Color(0xFF1A1726));
    expect(OtterPalette.light.mid, const Color(0xFF4A4560));
    expect(OtterPalette.light.lo, const Color(0xFF6A6580));
    expect(OtterPalette.light.raiseShadow, hasLength(1));

    const cyan = Color(0xFF3DDCFF);
    const live = Color(0xFFFF3B4E);
    expect(OtterPalette.dark.inkOn(cyan), cyan);
    expect(OtterPalette.light.inkOn(cyan), Color.lerp(cyan, OtterPalette.ink, .4));
    expect(OtterPalette.dark.onSolid(cyan), OtterPalette.ctaInk);
    expect(OtterPalette.light.onSolid(live), OtterPalette.paper);
    expect(OtterPalette.dark.veil(0.05, 0.08), const Color.fromRGBO(255, 255, 255, 0.05));
    expect(OtterPalette.light.veil(0.05, 0.08), const Color.fromRGBO(23, 21, 31, 0.08));
  });

  test('OtterCurve / OtterDur / OtterStagger 与 GtMotion 1:1 对齐', () {
    expect(OtterCurve.ease, const Cubic(.22, 1, .36, 1));
    expect(OtterCurve.draw, const Cubic(.2, 0, 0, 1));
    expect(OtterCurve.spring, const Cubic(.34, 1.45, .64, 1));
    expect(OtterCurve.liquid, const Cubic(.22, 1.28, .36, 1));
    expect(OtterCurve.pop, const Cubic(.3, 1.5, .5, 1));
    expect(OtterCurve.exit, const Cubic(.55, 0, 1, .45));
    expect(OtterCurve.breath, const Cubic(.42, 0, .58, 1));

    expect(OtterDur.press, const Duration(milliseconds: 120));
    expect(OtterDur.tiny, const Duration(milliseconds: 260));
    expect(OtterDur.snap, const Duration(milliseconds: 420));
    expect(OtterDur.move, const Duration(milliseconds: 620));
    expect(OtterDur.wash, const Duration(milliseconds: 900));
    expect(OtterDur.enter, const Duration(milliseconds: 1100));

    expect(OtterStagger.grid, const Duration(milliseconds: 16));
    expect(OtterStagger.chip, const Duration(milliseconds: 30));
    expect(OtterStagger.card, const Duration(milliseconds: 42));
    expect(OtterStagger.row, const Duration(milliseconds: 60));
    expect(OtterStagger.block, const Duration(milliseconds: 100));
    expect(OtterStagger.bar, const Duration(milliseconds: 140));
    expect(OtterStagger.delay(0), Duration.zero);
    expect(OtterStagger.delay(3, step: OtterStagger.row), const Duration(milliseconds: 180));
    expect(OtterStagger.delay(99, step: OtterStagger.card, maxSteps: 10), const Duration(milliseconds: 420));
  });

  testWidgets('OtterMotion 尊重 MediaQuery.disableAnimationsOf', (tester) async {
    late Duration normalDur;
    late Duration reducedDur;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: false),
        child: Builder(
          builder: (ctx) {
            normalDur = OtterMotion.of(ctx, OtterDur.move);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(
          builder: (ctx) {
            reducedDur = OtterMotion.of(ctx, OtterDur.move);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(normalDur, OtterDur.move);
    expect(reducedDur, Duration.zero);
  });

  test('OtterSplashStore 与 OtterExprStore v5 缓存路径与自动清理旧目录', () async {
    final tmp = await Directory.systemTemp.createTemp('otter_kit_v5_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    expect(
      OtterSplashStore.cachePathFor(tmp, 'git'),
      '${tmp.path}/otter-splash/v5/otter-git',
    );

    final splashParent = Directory('${tmp.path}/otter-splash')..createSync();
    Directory('${splashParent.path}/otter-git').createSync();
    Directory('${splashParent.path}/otter-gametime').createSync();
    Directory('${splashParent.path}/v4').createSync();
    Directory('${splashParent.path}/v5/otter-git').createSync(recursive: true);

    await OtterSplashStore.pruneLegacyCachesIn(splashParent);
    expect(Directory('${splashParent.path}/otter-git').existsSync(), isFalse);
    expect(Directory('${splashParent.path}/otter-gametime').existsSync(), isFalse);
    expect(Directory('${splashParent.path}/v4').existsSync(), isFalse);
    expect(Directory('${splashParent.path}/v5/otter-git').existsSync(), isTrue);

    final exprParent = Directory('${tmp.path}/otter-expr')..createSync();
    Directory('${exprParent.path}/v4').createSync();
    Directory('${exprParent.path}/library').createSync();
    Directory('${exprParent.path}/v5/anim').createSync(recursive: true);

    await OtterExprStore.pruneStaleCachesIn(exprParent);
    expect(Directory('${exprParent.path}/v4').existsSync(), isFalse);
    expect(Directory('${exprParent.path}/library').existsSync(), isFalse);
    expect(Directory('${exprParent.path}/v5/anim').existsSync(), isTrue);

    expect(
      OtterSplashStore.bundledAnimAssetPath(),
      'assets/otter/brand/splash/anim.mp4',
    );
    expect(
      OtterSplashStore.bundledAnimAssetPath('mac_anim.mp4'),
      'assets/otter/brand/splash/mac_anim.mp4',
    );
    expect(
      () => OtterSplashStore.bundledAnimAssetPath('../x.mp4'),
      throwsArgumentError,
    );
  });

  testWidgets('OtterChoreo 与 OtterFx 组件尊重减弱动效', (tester) async {
    expect(OtterChoreo.selectScale, 0.96);
    expect(OtterJelly.scaleAt(0), (1.0, 1.0));
    expect(OtterJelly.scaleAt(0.25), (1.05, 0.92));
    expect(OtterJelly.scaleAt(1.0), (1.0, 1.0));

    late Duration d;
    late Curve c;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (ctx) {
              d = OtterChoreo.duration(ctx, OtterBeat.enter);
              c = OtterChoreo.curve(ctx, OtterBeat.enter);
              return Column(
                children: [
                  OtterBreathing.pulse(
                    period: OtterBreath.bob,
                    builder: (_, v, child) => Opacity(opacity: 1 - v * 0.1, child: child),
                    child: const Text('breath'),
                  ),
                  const OtterLift(up: 4, child: SizedBox(height: 20, width: 40)),
                  const OtterEnterStagger(children: [Text('a'), Text('b')]),
                  const OtterRise(index: 0, child: Text('rise')),
                  const OtterJelly(child: Text('jelly')),
                  const OtterPressCard(child: Text('card')),
                  OtterCountUp(
                    value: 42,
                    format: (v) => '${v.round()}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(d, OtterChoreo.reducedDuration);
    expect(c, Curves.linear);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('breath'), findsOneWidget);
    expect(find.text('jelly'), findsOneWidget);
  });
}
