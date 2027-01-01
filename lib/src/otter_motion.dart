import 'package:flutter/widgets.dart';

/// 水獭家族共享缓动曲线（v5.0.0，与 `otter-gametime` 的 `GtCurve` 1:1 对齐）。
abstract final class OtterCurve {
  /// 出场、换页、颜色、连续位移（配 [OtterDur.move]）。
  static const ease = Cubic(.22, 1, .36, 1);

  /// 线条 / 柱 / 进度「画出来」、照片显影。
  static const draw = Cubic(.2, 0, 0, 1);

  /// 升起、浮出（只给「长出来」）。
  static const spring = Cubic(.34, 1.45, .64, 1);

  /// 液态玻璃表面：更黏、过冲更轻。
  static const liquid = Cubic(.22, 1.28, .36, 1);

  /// 小獭 / 图标 / 表情 / 小按钮「蹦出来」。
  static const pop = Cubic(.3, 1.5, .5, 1);

  /// 收起、消失、甩出。
  static const exit = Cubic(.55, 0, 1, .45);

  /// 只给循环（呼吸、浮动、光环）= CSS `ease-in-out`。
  static const breath = Cubic(.42, 0, .58, 1);
}

/// 水獭家族共享时长六档（与 `GtDur` 1:1 对齐）。
abstract final class OtterDur {
  static const press = Duration(milliseconds: 120);
  static const tiny = Duration(milliseconds: 260);
  static const snap = Duration(milliseconds: 420);
  static const move = Duration(milliseconds: 620);
  static const wash = Duration(milliseconds: 900);
  static const enter = Duration(milliseconds: 1100);
}

/// 水獭家族共享呼吸与循环周期（与 `GtBreath` 关键档位对齐）。
abstract final class OtterBreath {
  static const caret = Duration(milliseconds: 900);
  static const livePulse = Duration(milliseconds: 1200);
  static const flameLick = Duration(milliseconds: 1600);
  static const todayRing = Duration(milliseconds: 2400);
  static const halo = Duration(milliseconds: 3400);
  static const bob = Duration(milliseconds: 3400);
  static const bobSlow = Duration(milliseconds: 4000);
}

/// 水獭家族共享错峰间隔（与 `GtStagger` 1:1 对齐）。
abstract final class OtterStagger {
  static const grid = Duration(milliseconds: 16);
  static const chip = Duration(milliseconds: 30);
  static const card = Duration(milliseconds: 42);
  static const row = Duration(milliseconds: 60);
  static const block = Duration(milliseconds: 100);
  static const bar = Duration(milliseconds: 140);

  /// 计算第 [index] 项的错峰延迟（超过 [maxSteps] 后夹紧，避免长列表过慢）。
  static Duration delay(
    int index, {
    Duration step = card,
    int maxSteps = 12,
  }) {
    final clamped = index < 0 ? 0 : (index > maxSteps ? maxSteps : index);
    return step * clamped;
  }
}

/// 动效可访问性工具：默认尊重 `MediaQuery.disableAnimationsOf(context)`。
abstract final class OtterMotion {
  static bool reduced(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  static Duration of(BuildContext context, Duration normal) =>
      reduced(context) ? Duration.zero : normal;
}
