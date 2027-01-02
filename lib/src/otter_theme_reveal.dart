import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'otter_motion.dart';

/// 主题切换径向圆洞扩散（对齐 `GtThemeReveal` 与 Web View Transition）。
///
/// 挂在根组件 builder 外层；切换前抓取旧画面盖在顶层（快照像素比夹紧至 1.5x），
/// 从点击处 [origin] 按 `OtterDur.move` (620ms) + `OtterCurve.ease` 用单层
/// `CustomPaint` + `BlendMode.dstOut` 扩散圆洞直至露出新主题。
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

  void _disposeOldImage() {
    final prev = _old;
    _old = null;
    prev?.dispose();
  }

  @override
  void initState() {
    super.initState();
    OtterThemeReveal._host = this;
  }

  @override
  void dispose() {
    if (OtterThemeReveal._host == this) OtterThemeReveal._host = null;
    _t.dispose();
    _disposeOldImage();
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
      final pixelRatio = math.min(MediaQuery.devicePixelRatioOf(context), 1.5);
      img = await box.toImage(pixelRatio: pixelRatio);
    } on Object {
      apply();
      return;
    }
    if (!mounted) {
      img.dispose();
      return;
    }
    setState(() {
      _disposeOldImage();
      _old = img;
      _origin = origin;
    });
    try {
      apply();
      await _t.forward(from: 0).orCancel;
    } on TickerCanceled {
      // 取消或销毁时进入 finally 统一释放快照。
    } finally {
      if (identical(_old, img)) {
        if (mounted) {
          setState(_disposeOldImage);
        } else {
          _disposeOldImage();
        }
      }
    }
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
                  builder: (context, _) => CustomPaint(
                    painter: _RevealPainter(
                      image: old,
                      origin: _origin,
                      progress: OtterCurve.ease.transform(_t.value),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _RevealPainter extends CustomPainter {
  const _RevealPainter({
    required this.image,
    required this.origin,
    required this.progress,
  });

  final ui.Image image;
  final Offset origin;
  final double progress;

  static final Paint _layerPaint = Paint();
  static final Paint _imagePaint = Paint()..filterQuality = FilterQuality.low;
  static final Paint _cutoutPaint = Paint()..blendMode = BlendMode.dstOut;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    final dx = math.max(origin.dx, size.width - origin.dx);
    final dy = math.max(origin.dy, size.height - origin.dy);
    final maxR = math.sqrt(dx * dx + dy * dy);
    final radius = maxR * progress;

    if (radius <= 0) {
      canvas.drawImageRect(image, src, bounds, _imagePaint);
      return;
    }

    canvas.saveLayer(bounds, _layerPaint);
    canvas.drawImageRect(image, src, bounds, _imagePaint);
    canvas.drawCircle(origin, radius, _cutoutPaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RevealPainter oldDelegate) =>
      !identical(oldDelegate.image, image) ||
      oldDelegate.origin != origin ||
      oldDelegate.progress != progress;
}
