import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'otter_motion.dart';

/// 循环呼吸 / 浮动 / 光环动画（对齐 `GtBreathing`）；减弱动效时停在静止态 `0`。
class OtterBreathing extends StatefulWidget {
  const OtterBreathing.pulse({
    required this.period,
    required this.builder,
    this.child,
    this.reduceMotion,
    super.key,
  }) : _leg = false;

  const OtterBreathing.alternate({
    required this.period,
    required this.builder,
    this.child,
    this.reduceMotion,
    super.key,
  }) : _leg = true;

  final Duration period;
  final ValueWidgetBuilder<double> builder;
  final Widget? child;
  final bool? reduceMotion;
  final bool _leg;

  @override
  State<OtterBreathing> createState() => _OtterBreathingState();
}

class _OtterBreathingState extends State<OtterBreathing>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: _half);
  late final _t = CurvedAnimation(parent: _c, curve: OtterCurve.breath);

  Duration get _half => widget._leg ? widget.period : widget.period ~/ 2;

  bool _tickerEnabled = true;

  bool get _reduced =>
      widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didUpdateWidget(OtterBreathing old) {
    super.didUpdateWidget(old);
    if (old.period != widget.period ||
        old._leg != widget._leg ||
        old.reduceMotion != widget.reduceMotion) {
      _c.duration = _half;
      _sync(restart: true);
    }
  }

  void _sync({bool restart = false}) {
    if (_reduced || !_tickerEnabled) {
      _c.stop();
      if (_reduced) _c.value = 0;
    } else if (restart || !_c.isAnimating) {
      _c.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _t,
        builder: (context, child) => widget.builder(context, _t.value, child),
        child: child == null ? null : RepaintBoundary(child: child),
      ),
    );
  }
}

/// 负外边距上移（对齐 `GtLift`）：同时挪画面与布局高度，不留多余空白。
class OtterLift extends SingleChildRenderObjectWidget {
  const OtterLift({required this.up, super.child, super.key});

  final double up;

  @override
  RenderObject createRenderObject(BuildContext context) => OtterLiftRender(up);

  @override
  void updateRenderObject(BuildContext context, OtterLiftRender renderObject) =>
      renderObject.up = up;
}

class OtterLiftRender extends RenderShiftedBox {
  OtterLiftRender(this._up) : super(null);

  double _up;

  set up(double value) {
    if (value == _up) return;
    _up = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset(0, -_up);
    final h = child.size.height - _up;
    size = constraints.constrain(Size(child.size.width, h < 0 ? 0 : h));
  }
}

/// 进页错峰（对齐 `GtEnterStagger`）：每块透明 0→1、下移 12→0、模糊 4→0；播完即关滤镜。
class OtterEnterStagger extends StatefulWidget {
  const OtterEnterStagger({
    required this.children,
    this.replay = 0,
    this.step = OtterStagger.block,
    this.duration = OtterDur.tiny,
    this.reduceMotion,
    super.key,
  });

  final List<Widget> children;
  final int replay;
  final Duration step;
  final Duration duration;
  final bool? reduceMotion;

  static const rise = 12.0;
  static const blur = 4.0;

  @override
  State<OtterEnterStagger> createState() => _OtterEnterStaggerState();
}

class _OtterEnterStaggerState extends State<OtterEnterStagger>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this);
  List<CurvedAnimation> _parts = const [];
  bool _started = false;

  bool get _reduced =>
      widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _play();
    }
  }

  @override
  void didUpdateWidget(OtterEnterStagger old) {
    super.didUpdateWidget(old);
    if (old.replay != widget.replay ||
        old.children.length != widget.children.length ||
        old.reduceMotion != widget.reduceMotion) {
      _play();
    }
  }

  void _play() {
    final n = widget.children.length;
    for (final p in _parts) {
      p.dispose();
    }
    if (n == 0) {
      _parts = const [];
      return;
    }
    final total = widget.duration + widget.step * (n - 1);
    final us = total.inMicroseconds.clamp(1, 1 << 30);
    _parts = [
      for (var i = 0; i < n; i++)
        CurvedAnimation(
          parent: _c,
          curve: Interval(
            (widget.step * i).inMicroseconds / us,
            (widget.step * i + widget.duration).inMicroseconds / us,
            curve: OtterCurve.ease,
          ),
        ),
    ];
    _c.duration = total;
    if (_reduced) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    for (final p in _parts) {
      p.dispose();
    }
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < widget.children.length; i++)
        _StaggerBlock(
          t: _parts[i],
          rise: OtterEnterStagger.rise,
          blur: OtterEnterStagger.blur,
          child: widget.children[i],
        ),
    ],
  );
}

class _StaggerBlock extends AnimatedWidget {
  const _StaggerBlock({
    required Animation<double> t,
    required this.rise,
    required this.blur,
    required this.child,
  }) : super(listenable: t);

  final double rise;
  final double blur;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = (listenable as Animation<double>).value.clamp(0.0, 1.0);
    if (t >= 1) return child;
    final sigma = blur * (1 - t);
    return Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, rise * (1 - t)),
        child: ImageFiltered(
          enabled: sigma > 0.05,
          imageFilter: ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.decal,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 进页浮起（对齐 `GtRise`）：`riseIn` + `OtterCurve.spring`，播完静止不常驻 Transform。
class OtterRise extends StatefulWidget {
  const OtterRise({
    required this.index,
    required this.child,
    this.base = const Duration(milliseconds: 90),
    this.step = const Duration(milliseconds: 38),
    this.duration = OtterDur.snap,
    this.fromY = 16,
    this.reduceMotion,
    super.key,
  });

  final int index;
  final Widget child;
  final Duration base;
  final Duration step;
  final Duration duration;
  final double fromY;
  final bool? reduceMotion;

  @override
  State<OtterRise> createState() => _OtterRiseState();
}

class _OtterRiseState extends State<OtterRise>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: widget.duration);
  late final _curve = CurvedAnimation(parent: _c, curve: OtterCurve.spring);
  Timer? _timer;
  bool _scheduled = false;

  bool get _reduced =>
      widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled) return;
    _scheduled = true;
    if (_reduced) {
      _c.value = 1;
      return;
    }
    final delay = widget.base + widget.step * widget.index;
    _timer = Timer(delay, () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _curve.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _curve,
        builder: (context, child) {
          final raw = _curve.value;
          if (_c.isCompleted) return child!;
          return Opacity(
            opacity: raw.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, widget.fromY * (1 - raw)),
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}

/// 果冻按压（对齐 `GtJelly` / `OtJelly`）：按下横向微压扁 `(1.05, 0.92)`、回竖 `(0.98, 1.03)`、弹性归位。
class OtterJelly extends StatefulWidget {
  const OtterJelly({
    required this.child,
    this.enabled = true,
    this.reduceMotion,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final bool? reduceMotion;

  static (double, double) scaleAt(double p) {
    const keys = [
      (0.0, 1.0, 1.0),
      (0.25, 1.05, 0.92),
      (0.60, 0.98, 1.03),
      (1.0, 1.0, 1.0),
    ];
    final q = p.clamp(0.0, 1.0);
    var i = 0;
    while (i < keys.length - 2 && q > keys[i + 1].$1) {
      i++;
    }
    final a = keys[i];
    final b = keys[i + 1];
    final k = (q - a.$1) / (b.$1 - a.$1);
    return (a.$2 + (b.$2 - a.$2) * k, a.$3 + (b.$3 - a.$3) * k);
  }

  @override
  State<OtterJelly> createState() => _OtterJellyState();
}

class _OtterJellyState extends State<OtterJelly>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: OtterDur.snap);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent _) {
    final reduced =
        widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (!widget.enabled || reduced) return;
    _c.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Listener(
      onPointerDown: _down,
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final (sx, sy) = _c.isAnimating
              ? OtterJelly.scaleAt(OtterCurve.ease.transform(_c.value))
              : (1.0, 1.0);
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(sx, sy, 1),
            child: child,
          );
        },
      ),
    ),
  );
}

/// 等宽平滑数字滚动（对齐 `GtCountUp` / `OtCountUp`）；支持 `double` 与自定义格式化。
class OtterCountUp extends StatefulWidget {
  const OtterCountUp({
    required this.value,
    required this.format,
    required this.style,
    this.duration = OtterDur.enter,
    this.replay = 0,
    this.reduceMotion,
    super.key,
  });

  final double value;
  final String Function(double v) format;
  final TextStyle style;
  final Duration duration;
  final int replay;
  final bool? reduceMotion;

  @override
  State<OtterCountUp> createState() => _OtterCountUpState();
}

class _OtterCountUpState extends State<OtterCountUp>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: widget.duration);
  late final _t = CurvedAnimation(parent: _c, curve: OtterCurve.ease);
  double _from = 0;
  bool _started = false;

  bool get _reduced =>
      widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _run(0);
    }
  }

  @override
  void didUpdateWidget(OtterCountUp old) {
    super.didUpdateWidget(old);
    if (old.duration != widget.duration) {
      _c.duration = widget.duration;
    }
    if (old.replay != widget.replay) {
      _run(0);
    } else if (old.value != widget.value) {
      _run(_current(old.value));
    }
  }

  double _current(double target) => _from + (target - _from) * _t.value;

  void _run(double from) {
    _from = from;
    if (_reduced) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.style.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return AnimatedBuilder(
      animation: _t,
      builder: (context, _) => Text(
        widget.format(_current(widget.value)),
        style: s,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// 触感卡片交互包裹：悬停轻抬 `-2px`、按下缩放至 `0.96`（尊重减弱动效）。
class OtterPressCard extends StatefulWidget {
  const OtterPressCard({
    required this.child,
    this.enabled = true,
    this.hoverLift = 2.0,
    this.pressScale = 0.96,
    this.reduceMotion,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final double hoverLift;
  final double pressScale;
  final bool? reduceMotion;

  @override
  State<OtterPressCard> createState() => _OtterPressCardState();
}

class _OtterPressCardState extends State<OtterPressCard> {
  bool _hover = false;
  bool _down = false;

  bool get _reduced =>
      widget.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _reduced) return widget.child;
    final dy = _down ? 0.0 : (_hover ? -widget.hoverLift : 0.0);
    final scale = _down ? widget.pressScale : 1.0;
    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _down = false;
        }),
        child: Listener(
          onPointerDown: (_) => setState(() => _down = true),
          onPointerUp: (_) => setState(() => _down = false),
          onPointerCancel: (_) => setState(() => _down = false),
          child: AnimatedContainer(
            duration: OtterDur.press,
            curve: OtterCurve.spring,
            transformAlignment: Alignment.center,
            transform: Matrix4.identity()
              ..translateByDouble(0.0, dy, 0.0, 1.0)
              ..scaleByDouble(scale, scale, 1.0, 1.0),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
