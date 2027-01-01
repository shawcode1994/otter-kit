import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'otter_motion.dart';

/// 主题切换径向圆洞扩散（对齐 `GtThemeReveal` 与 Web View Transition）。
///
/// 挂在根组件 builder 外层；切换前抓取旧画面盖在顶层，从点击处 [origin]
/// 按 `OtterDur.move` (620ms) + `OtterCurve.ease` 扩散圆洞直至露出新主题。
/// 减弱动效开启时跳过动画直接应用 [apply]。
class OtterThemeReveal extends StatefulWidget {
  const OtterThemeReveal({required this.child, super.key});

  final Widget child;

  static _OtterThemeRevealState? _host;

  /// 从全局坐标 [origin] 触发径向主题切换。
  static Future<void> run(
    BuildContext context,
    Offset origin,
    VoidCallback apply,
  ) async {
    final s = _host;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (s == null || !s.mounted || reduced) {
      apply();
      return;
    }
    await s._run(origin, apply);
  }

  @override
  State<OtterThemeReveal> createState() => _OtterThemeRevealState();
}

class _OtterThemeRevealState extends State<OtterThemeReveal>
    with SingleTickerProviderStateMixin {
  final _shot = GlobalKey();
  late final AnimationController _t = AnimationController(
    vsync: this,
    duration: OtterDur.move,
  );
  ui.Image? _old;
  Offset _origin = Offset.zero;

  @override
  void initState() {
    super.initState();
    OtterThemeReveal._host = this;
  }

  @override
  void dispose() {
    if (OtterThemeReveal._host == this) OtterThemeReveal._host = null;
    _t.dispose();
    _old?.dispose();
    super.dispose();
  }

  Future<void> _run(Offset origin, VoidCallback apply) async {
    final box = _shot.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary || _t.isAnimating) {
      apply();
      return;
    }
    final ui.Image img;
    try {
      img = await box.toImage(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
    } on Object {
      apply();
      return;
    }
    if (!mounted) {
      img.dispose();
      return;
    }
    setState(() {
      _old?.dispose();
      _old = img;
      _origin = origin;
    });
    apply();
    await _t.forward(from: 0);
    if (!mounted) return;
    setState(() {
      _old?.dispose();
      _old = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final old = _old;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(key: _shot, child: widget.child),
        if (old != null)
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _t,
                  builder: (context, _) => ClipPath(
                    clipper: _RevealHole(
                      _origin,
                      OtterCurve.ease.transform(_t.value),
                    ),
                    child: RawImage(image: old, fit: BoxFit.fill),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RevealHole extends CustomClipper<Path> {
  const _RevealHole(this.origin, this.t);

  final Offset origin;
  final double t;

  @override
  Path getClip(Size size) {
    final dx = math.max(origin.dx, size.width - origin.dx);
    final dy = math.max(origin.dy, size.height - origin.dy);
    final maxR = math.sqrt(dx * dx + dy * dy);
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(Rect.fromCircle(center: origin, radius: maxR * t));
  }

  @override
  bool shouldReclip(_RevealHole old) => old.t != t || old.origin != origin;
}
