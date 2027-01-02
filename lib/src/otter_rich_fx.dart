import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'otter_fx.dart';
import 'otter_motion.dart';

/// 情绪同伴状态（跨端统一状态机）。
enum OtterMood {
  idle,
  active,
  loading,
  success,
  error,
  celebration,
  night,
}

/// 镜面高光描边（对齐 `GtSpecular` 概念，纯 `widgets.dart`，无传感器依赖）。
///
/// 通过 [light]（百分比坐标 0..100，默认 `(22, 0)`）驱动渐变高光边，
/// 仅重绘不重建父树；减弱动效时停在静态高光。
class OtterSpecularRim extends StatefulWidget {
  const OtterSpecularRim({
    required this.child,
    this.radius = 20,
    this.strokeWidth = 1.0,
    this.intensity = 0.28,
    this.color = const Color(0xFFFFFFFF),
    this.light = const Offset(22, 0),
    super.key,
  });

  final Widget child;
  final double radius;
  final double strokeWidth;
  final double intensity;
  final Color color;
  final Offset light;

  @override
  State<OtterSpecularRim> createState() => _OtterSpecularRimState();
}

class _OtterSpecularRimState extends State<OtterSpecularRim> {
  final _SpecularRimShaderCache _cache = _SpecularRimShaderCache();

  @override
  void dispose() {
    _cache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ax = (widget.light.dx / 50 - 1).clamp(-1.0, 1.0);
    final ay = (widget.light.dy / 50 - 1).clamp(-1.0, 1.0);
    return RepaintBoundary(
      child: CustomPaint(
        foregroundPainter: _SpecularRimPainter(
          cache: _cache,
          radius: widget.radius,
          strokeWidth: widget.strokeWidth,
          intensity: widget.intensity.clamp(0.0, 1.0),
          color: widget.color,
          begin: Alignment(ax, ay),
          end: Alignment(-ax, -ay),
        ),
        child: widget.child,
      ),
    );
  }
}

class _SpecularRimShaderCache {
  final Paint paint = Paint()..style = PaintingStyle.stroke;
  Size? _size;
  double? _strokeWidth;
  double? _intensity;
  Color? _color;
  Alignment? _begin;
  Alignment? _end;
  ui.Shader? _shader;

  ui.Shader resolve(
    Size size,
    double strokeWidth,
    double intensity,
    Color color,
    Alignment begin,
    Alignment end,
  ) {
    if (_shader != null &&
        _size == size &&
        _strokeWidth == strokeWidth &&
        _intensity == intensity &&
        _color == color &&
        _begin == begin &&
        _end == end) {
      return _shader!;
    }
    _shader?.dispose();
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final shader = LinearGradient(
      begin: begin,
      end: end,
      colors: [
        color.withValues(alpha: intensity),
        color.withValues(alpha: intensity * 0.22),
        color.withValues(alpha: 0),
      ],
      stops: const [0.0, 0.45, 1.0],
    ).createShader(rect);
    _size = size;
    _strokeWidth = strokeWidth;
    _intensity = intensity;
    _color = color;
    _begin = begin;
    _end = end;
    _shader = shader;
    return shader;
  }

  void dispose() {
    _shader?.dispose();
    _shader = null;
  }
}

class _SpecularRimPainter extends CustomPainter {
  const _SpecularRimPainter({
    required this.cache,
    required this.radius,
    required this.strokeWidth,
    required this.intensity,
    required this.color,
    required this.begin,
    required this.end,
  });

  final _SpecularRimShaderCache cache;
  final double radius;
  final double strokeWidth;
  final double intensity;
  final Color color;
  final Alignment begin;
  final Alignment end;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(strokeWidth / 2);
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    cache.paint
      ..strokeWidth = strokeWidth
      ..shader = cache.resolve(size, strokeWidth, intensity, color, begin, end);
    canvas.drawRRect(rr, cache.paint);
  }

  @override
  bool shouldRepaint(_SpecularRimPainter old) =>
      !identical(old.cache, cache) ||
      old.radius != radius ||
      old.strokeWidth != strokeWidth ||
      old.intensity != intensity ||
      old.color != color ||
      old.begin != begin ||
      old.end != end;
}

/// 星光绽放 Overlay（对齐 `GtSparkle`）：单 Ticker 推进、播完自删、减弱动效跳过。
abstract final class OtterSparkle {
  static const warm = Color(0xFFFFE6A0);

  static final Path _unitStar = _buildStar(1.0);

  static Path _buildStar(double size) {
    final k = size / 24;
    Offset p(double x, double y) => Offset((x - 12) * k, (y - 12) * k);
    final a = p(12, 0);
    return Path()
      ..moveTo(a.dx, a.dy)
      ..cubicTo(
        p(13, 7).dx, p(13, 7).dy,
        p(17, 11).dx, p(17, 11).dy,
        p(24, 12).dx, p(24, 12).dy,
      )
      ..cubicTo(
        p(17, 13).dx, p(17, 13).dy,
        p(13, 17).dx, p(13, 17).dy,
        p(12, 24).dx, p(12, 24).dy,
      )
      ..cubicTo(
        p(11, 17).dx, p(11, 17).dy,
        p(7, 13).dx, p(7, 13).dy,
        p(0, 12).dx, p(0, 12).dy,
      )
      ..cubicTo(
        p(7, 11).dx, p(7, 11).dy,
        p(11, 7).dx, p(11, 7).dy,
        a.dx, a.dy,
      )
      ..close();
  }

  static Path star(double size) => _buildStar(size);

  static void burst(
    BuildContext context,
    Offset origin, {
    required Color color,
    int count = 9,
    double radius = 64,
    bool? reduceMotion,
  }) {
    final reduced =
        reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (reduced) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final rnd = math.Random();
    final seeds = List.generate(
      count,
      (i) => (
        angle: (i / math.max(1, count)) * math.pi * 2 + rnd.nextDouble() * 0.4,
        dist: radius * (0.55 + rnd.nextDouble() * 0.55),
        size: 10.0 + rnd.nextDouble() * 9.0,
        rot: (rnd.nextDouble() - 0.5) * 80.0,
        warm: i % 4 == 3,
      ),
    );
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _SparkleOverlay(
        origin: origin,
        color: color,
        seeds: seeds,
        onDone: entry.remove,
      ),
    );
    overlay.insert(entry);
  }
}

class _SparkleOverlay extends StatefulWidget {
  const _SparkleOverlay({
    required this.origin,
    required this.color,
    required this.seeds,
    required this.onDone,
  });

  final Offset origin;
  final Color color;
  final List<({double angle, double dist, double size, double rot, bool warm})>
      seeds;
  final VoidCallback onDone;

  @override
  State<_SparkleOverlay> createState() => _SparkleOverlayState();
}

class _SparkleOverlayState extends State<_SparkleOverlay>
    with SingleTickerProviderStateMixin {
  static const _dur = Duration(milliseconds: 780);
  late final Ticker _ticker;
  final _elapsed = ValueNotifier(Duration.zero);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((t) {
      _elapsed.value = t;
      if (!_done && t >= _dur) {
        _done = true;
        _ticker.stop();
        widget.onDone();
      }
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: _SparklePainter(
          origin: widget.origin,
          color: widget.color,
          seeds: widget.seeds,
          elapsed: _elapsed,
        ),
      ),
    ),
  );
}

class _SparklePainter extends CustomPainter {
  _SparklePainter({
    required this.origin,
    required this.color,
    required this.seeds,
    required this.elapsed,
  }) : super(repaint: elapsed);

  final Offset origin;
  final Color color;
  final List<({double angle, double dist, double size, double rot, bool warm})>
      seeds;
  final ValueNotifier<Duration> elapsed;
  final Paint _ringPaint = Paint()..style = PaintingStyle.stroke;
  final Paint _starPaint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final t = (elapsed.value.inMicroseconds / 780000).clamp(0.0, 1.0);
    if (t >= 1) return;
    final e = Curves.easeOutExpo.transform(t);
    final fade = (1.0 - t).clamp(0.0, 1.0);
    canvas
      ..save()
      ..translate(origin.dx, origin.dy);
    _ringPaint
      ..strokeWidth = 2.4 * (1 - 0.55 * t)
      ..color = color.withValues(alpha: fade * 0.72);
    canvas.drawCircle(Offset.zero, 20 + 54 * e, _ringPaint);
    for (final s in seeds) {
      final px = math.cos(s.angle) * s.dist * e;
      final py = math.sin(s.angle) * s.dist * e;
      final scale = s.size * (1 - 0.4 * t);
      _starPaint.color =
          (s.warm ? OtterSparkle.warm : color).withValues(alpha: fade);
      canvas
        ..save()
        ..translate(px, py)
        ..rotate((s.rot * t) * math.pi / 180)
        ..scale(scale)
        ..drawPath(OtterSparkle._unitStar, _starPaint)
        ..restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SparklePainter old) => false;
}

/// 盖章冲击波 Overlay（对齐 `GtStamp`）：波纹扩散 + 文字砸入 + 星光，播完自删。
abstract final class OtterStamp {
  static const waveDuration = Duration(milliseconds: 760);
  static const stampDuration = Duration(milliseconds: 1300);

  static ({double scale, double opacity, double dy}) stampAt(double t) {
    if (t < 0.28) {
      final k = Curves.easeOutCubic.transform(t / 0.28);
      return (scale: 2.6 - 1.68 * k, opacity: k, dy: 0);
    }
    if (t < 0.75) return (scale: 1, opacity: 1, dy: 0);
    final k = (t - 0.75) / 0.25;
    return (scale: 1 + 0.05 * k, opacity: 1 - k, dy: -40 * k);
  }

  static void burst(
    BuildContext context,
    Offset origin, {
    required String text,
    Color color = const Color(0xFFFF6B2C),
    int stars = 8,
    bool? reduceMotion,
  }) {
    final reduced =
        reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (reduced) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    OtterSparkle.burst(
      context,
      origin,
      color: color,
      count: stars,
      radius: 88,
      reduceMotion: false,
    );
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _StampOverlay(
        origin: origin,
        text: text,
        color: color,
        onDone: entry.remove,
      ),
    );
    overlay.insert(entry);
  }
}

class _StampOverlay extends StatefulWidget {
  const _StampOverlay({
    required this.origin,
    required this.text,
    required this.color,
    required this.onDone,
  });

  final Offset origin;
  final String text;
  final Color color;
  final VoidCallback onDone;

  @override
  State<_StampOverlay> createState() => _StampOverlayState();
}

class _StampOverlayState extends State<_StampOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _elapsed = ValueNotifier(Duration.zero);
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((t) {
      _elapsed.value = t;
      if (!_done && t >= OtterStamp.stampDuration) {
        _done = true;
        _ticker.stop();
        widget.onDone();
      }
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _StampWavePainter(
                origin: widget.origin,
                color: widget.color,
                elapsed: _elapsed,
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _elapsed,
          builder: (context, child) {
            final t = (_elapsed.value.inMilliseconds /
                    OtterStamp.stampDuration.inMilliseconds)
                .clamp(0.0, 1.0);
            final s = OtterStamp.stampAt(t);
            return Positioned(
              left: widget.origin.dx,
              top: widget.origin.dy + s.dy,
              child: FractionalTranslation(
                translation: const Offset(-0.5, -0.5),
                child: Opacity(
                  opacity: s.opacity.clamp(0.0, 1.0),
                  child: Transform.rotate(
                    angle: -6 * math.pi / 180,
                    child: Transform.scale(scale: s.scale, child: child),
                  ),
                ),
              ),
            );
          },
          child: Text(
            widget.text,
            style: TextStyle(
              fontSize: 44,
              height: 1.1,
              fontWeight: FontWeight.w900,
              letterSpacing: 3,
              color: const Color(0xFFFFFFFF),
              decoration: TextDecoration.none,
              shadows: [
                Shadow(color: widget.color.withValues(alpha: 0.85), blurRadius: 20),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _StampWavePainter extends CustomPainter {
  _StampWavePainter({
    required this.origin,
    required this.color,
    required this.elapsed,
  }) : super(repaint: elapsed);

  final Offset origin;
  final Color color;
  final ValueNotifier<Duration> elapsed;

  @override
  void paint(Canvas canvas, Size size) {
    final t = (elapsed.value.inMilliseconds /
            OtterStamp.waveDuration.inMilliseconds)
        .clamp(0.0, 1.0);
    if (t >= 1) return;
    final r = 60.0 * (0.4 + 3.8 * Curves.easeOutExpo.transform(t));
    canvas.drawCircle(
      origin,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = color.withValues(alpha: (1 - t) * 0.85),
    );
  }

  @override
  bool shouldRepaint(_StampWavePainter old) => false;
}

/// 3D 交互倾角 + 动态镜面全息扫光（纯 `widgets.dart`，可选传入外部 [tiltOffset]）。
class OtterTilt3D extends StatefulWidget {
  const OtterTilt3D({
    required this.child,
    this.radius = 22,
    this.maxTilt = 0.14,
    this.sheenOpacity = 0.22,
    this.accentColor,
    this.tiltOffset = Offset.zero,
    this.enabled = true,
    this.reduceMotion,
    super.key,
  });

  final Widget child;
  final double radius;
  final double maxTilt;
  final double sheenOpacity;
  final Color? accentColor;
  final Offset tiltOffset;
  final bool enabled;
  final bool? reduceMotion;

  @override
  State<OtterTilt3D> createState() => _OtterTilt3DState();
}

class _OtterTilt3DState extends State<OtterTilt3D>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reset = AnimationController(
    vsync: this,
    duration: OtterDur.move,
  );
  final ValueNotifier<Offset> _pointer = ValueNotifier<Offset>(Offset.zero);
  Offset _from = Offset.zero;
  bool _dragging = false;

  bool get _reduced =>
      widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void initState() {
    super.initState();
    _reset.addListener(() {
      final k = OtterCurve.spring.transform(_reset.value);
      _pointer.value = Offset.lerp(_from, Offset.zero, k)!;
    });
  }

  @override
  void dispose() {
    _reset.dispose();
    _pointer.dispose();
    super.dispose();
  }

  void _update(Offset local, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _dragging = true;
    _reset.stop();
    _pointer.value = Offset(
      ((local.dx / size.width) * 2 - 1).clamp(-1.0, 1.0),
      ((local.dy / size.height) * 2 - 1).clamp(-1.0, 1.0),
    );
  }

  void _release() {
    _dragging = false;
    if (_pointer.value == Offset.zero) return;
    _from = _pointer.value;
    _reset.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _reduced) return widget.child;
    final accent = widget.accentColor ?? const Color(0xFF9BE7FF);

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) => Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => _update(e.localPosition, constraints.biggest),
          onPointerMove: (e) => _update(e.localPosition, constraints.biggest),
          onPointerUp: (_) => _release(),
          onPointerCancel: (_) => _release(),
          child: AnimatedBuilder(
            animation: _pointer,
            child: widget.child,
            builder: (context, child) {
              final pointer = _pointer.value;
              final tx = (pointer.dx + (_dragging ? 0 : widget.tiltOffset.dx))
                  .clamp(-1.0, 1.0);
              final ty = (pointer.dy + (_dragging ? 0 : widget.tiltOffset.dy))
                  .clamp(-1.0, 1.0);
              final mag = math.min(1.0, math.sqrt(tx * tx + ty * ty));
              final sheenAlpha =
                  (widget.sheenOpacity * (0.34 + 0.66 * mag)).clamp(0.0, 0.65);

              return Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0016)
                  ..rotateX(-ty * widget.maxTilt)
                  ..rotateY(tx * widget.maxTilt),
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    child!,
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(widget.radius),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment(-0.95 + tx * 0.85, -0.95 + ty * 0.85),
                                end: Alignment(0.95 + tx * 0.85, 0.95 + ty * 0.85),
                                colors: [
                                  const Color(0x00FFFFFF),
                                  const Color(0xFFFFFFFF).withValues(alpha: sheenAlpha * 0.55),
                                  accent.withValues(alpha: sheenAlpha * 0.42),
                                  const Color(0x00FFFFFF),
                                ],
                                stops: const [0.08, 0.44, 0.62, 0.92],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 情绪水獭同伴舞台：根据 [mood] 驱动呼吸节律、光环色与触感果冻回弹。
class OtterMoodStage extends StatefulWidget {
  const OtterMoodStage({
    required this.mood,
    required this.accent,
    required this.child,
    this.size = 128,
    this.reduceMotion,
    super.key,
  });

  final OtterMood mood;
  final Color accent;
  final Widget child;
  final double size;
  final bool? reduceMotion;

  @override
  State<OtterMoodStage> createState() => _OtterMoodStageState();
}

class _OtterMoodStageState extends State<OtterMoodStage> {
  final _MoodGlowCache _glowCache = _MoodGlowCache();

  ({Duration period, double lift, double glowAlpha}) get _spec =>
      switch (widget.mood) {
        OtterMood.idle => (period: OtterBreath.bob, lift: 3.0, glowAlpha: 0.16),
        OtterMood.active =>
          (period: OtterBreath.livePulse, lift: 4.0, glowAlpha: 0.28),
        OtterMood.loading =>
          (period: OtterBreath.flameLick, lift: 2.5, glowAlpha: 0.22),
        OtterMood.success =>
          (period: OtterBreath.todayRing, lift: 5.0, glowAlpha: 0.30),
        OtterMood.error => (period: OtterBreath.bob, lift: 1.5, glowAlpha: 0.24),
        OtterMood.celebration =>
          (period: OtterBreath.livePulse, lift: 6.0, glowAlpha: 0.36),
        OtterMood.night =>
          (period: OtterBreath.bobSlow, lift: 2.0, glowAlpha: 0.12),
      };

  @override
  void dispose() {
    _glowCache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = _spec;
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: OtterJelly(
          reduceMotion: widget.reduceMotion,
          child: OtterBreathing.pulse(
            period: s.period,
            reduceMotion: widget.reduceMotion,
            builder: (context, v, inner) => Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _MoodGlowPainter(
                        cache: _glowCache,
                        accent: widget.accent,
                        glowAlpha: s.glowAlpha,
                        factor: 0.65 + 0.35 * v,
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, -s.lift * v),
                  child: inner,
                ),
              ],
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _MoodGlowCache {
  final Paint paint = Paint();
  Size? _size;
  Color? _accent;
  double? _glowAlpha;
  ui.Shader? _shader;

  ui.Shader resolve(Size size, Color accent, double glowAlpha) {
    if (_shader != null &&
        _size == size &&
        _accent == accent &&
        _glowAlpha == glowAlpha) {
      return _shader!;
    }
    _shader?.dispose();
    final shader = RadialGradient(
      colors: [
        accent.withValues(alpha: glowAlpha),
        accent.withValues(alpha: 0),
      ],
    ).createShader(Offset.zero & size);
    _size = size;
    _accent = accent;
    _glowAlpha = glowAlpha;
    _shader = shader;
    return shader;
  }

  void dispose() {
    _shader?.dispose();
    _shader = null;
  }
}

class _MoodGlowPainter extends CustomPainter {
  const _MoodGlowPainter({
    required this.cache,
    required this.accent,
    required this.glowAlpha,
    required this.factor,
  });

  final _MoodGlowCache cache;
  final Color accent;
  final double glowAlpha;
  final double factor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || glowAlpha <= 0 || factor <= 0) return;
    final radius = math.min(size.width, size.height) / 2;
    cache.paint
      ..shader = cache.resolve(size, accent, glowAlpha)
      ..color = const Color(0xFFFFFFFF).withValues(alpha: factor.clamp(0.0, 1.0));
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      radius,
      cache.paint,
    );
  }

  @override
  bool shouldRepaint(_MoodGlowPainter old) =>
      !identical(old.cache, cache) ||
      old.accent != accent ||
      old.glowAlpha != glowAlpha ||
      old.factor != factor;
}
