import 'package:flutter/widgets.dart';

import 'otter_motion.dart';

/// 水獭家族共享动效编排节拍（对齐 `otter-gametime` 的 `GtBeat`）。
enum OtterBeat {
  enter,
  sheetRise,
  select,
  discard,
  reflow,
  celebrate,
  unlock,
}

/// 单个编排节拍的时长与曲线。
@immutable
class OtterCue {
  const OtterCue(this.duration, this.curve);

  final Duration duration;
  final Curve curve;
}

/// 跨端动效编排规范：系统减弱动效开启时，全部降级为 160ms 线性淡入淡出。
abstract final class OtterChoreo {
  static const reducedDuration = Duration(milliseconds: 160);
  static const selectScale = 0.96;
  static const unlockTotal = Duration(milliseconds: 2400);

  static OtterCue cue(OtterBeat beat) => switch (beat) {
    OtterBeat.enter => const OtterCue(OtterDur.move, OtterCurve.ease),
    OtterBeat.sheetRise => const OtterCue(OtterDur.snap, OtterCurve.liquid),
    OtterBeat.select => const OtterCue(OtterDur.press, OtterCurve.pop),
    OtterBeat.discard => const OtterCue(OtterDur.tiny, OtterCurve.exit),
    OtterBeat.reflow => const OtterCue(OtterDur.move, OtterCurve.ease),
    OtterBeat.celebrate => const OtterCue(OtterDur.enter, OtterCurve.spring),
    OtterBeat.unlock => const OtterCue(unlockTotal, OtterCurve.spring),
  };

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  static Duration duration(BuildContext context, OtterBeat beat) =>
      reduced(context) ? reducedDuration : cue(beat).duration;

  static Curve curve(BuildContext context, OtterBeat beat) =>
      reduced(context) ? Curves.linear : cue(beat).curve;
}
