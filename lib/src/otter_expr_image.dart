import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'otter_expr_anim.dart';
import 'otter_expr_store.dart';
import 'otter_webp_loop.dart';

/// 小獭表情：静帧走 asset（`still/<key>.webp`）；动图走 [OtterExprStore] (`anim/<key>.webp`) + 统一 [OtterWebpLoop]。
///
/// 播放实现与 xspay `YyWebpLoopAnimation` 同路：引擎 codec 自驱，不拆帧、不花屏；
/// 按逻辑尺寸 × DPR 限制解码目标尺寸，避免小头像解全量 540×540 位图。
class OtterExprImage extends StatefulWidget {
  const OtterExprImage({
    super.key,
    required this.exprKey,
    required this.still,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.filterQuality = FilterQuality.medium,
    this.semanticLabel,
    this.gaplessPlayback = true,
    this.color,
    this.colorBlendMode,
    this.playing,
  });

  final String exprKey;
  final bool still;
  final double? width;
  final double? height;
  final BoxFit fit;
  final FilterQuality filterQuality;
  final String? semanticLabel;
  final bool gaplessPlayback;
  final Color? color;
  final BlendMode? colorBlendMode;
  final bool? playing;

  @override
  State<OtterExprImage> createState() => _OtterExprImageState();
}

class _OtterExprImageState extends State<OtterExprImage> {
  Future<File?>? _file;
  Future<Uint8List?>? _bytes;

  @override
  void initState() {
    super.initState();
    _kick();
  }

  @override
  void didUpdateWidget(covariant OtterExprImage old) {
    super.didUpdateWidget(old);
    if (old.exprKey != widget.exprKey || old.still != widget.still) {
      _reload();
    } else if (old.width != widget.width || old.height != widget.height) {
      if (!widget.still && _bytes == null) {
        _kick();
      } else {
        setState(() {});
      }
    }
  }

  void _reload() {
    _file = null;
    _bytes = null;
    _kick();
    setState(() {});
  }

  void _kick() {
    if (widget.still) return;
    _file ??= OtterExprStore.animFile(widget.exprKey);
    final req = _file!;
    req.then((f) {
      if (!mounted || !identical(_file, req) || f == null) return;
      _bytes ??= OtterExprAnim.bytesFor(f);
      setState(() {});
    });
  }

  int? _decodeSize(BuildContext context, double? logical) {
    if (logical == null || !logical.isFinite || logical <= 0) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final px = (logical * dpr).round();
    return px.clamp(64, OtterExprStore.animSize);
  }

  Widget _still() => Image.asset(
        OtterExprStore.stillAssetPath(widget.exprKey),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        filterQuality: widget.filterQuality,
        semanticLabel: widget.semanticLabel,
        gaplessPlayback: widget.gaplessPlayback,
        color: widget.color,
        colorBlendMode: widget.color == null ? null : widget.colorBlendMode,
        errorBuilder: (_, _, _) =>
            SizedBox(width: widget.width, height: widget.height),
      );

  @override
  Widget build(BuildContext context) {
    if (widget.still) return _still();
    final bytesFut = _bytes;
    if (bytesFut == null) return _still();
    final targetW = _decodeSize(context, widget.width);
    final targetH = _decodeSize(context, widget.height);
    final shouldPlay = widget.playing ??
        !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    return FutureBuilder<Uint8List?>(
      future: bytesFut,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) return _still();
        return OtterWebpLoop.memory(
          bytes: bytes,
          width: widget.width,
          height: widget.height,
          targetWidth: targetW,
          targetHeight: targetH,
          fit: widget.fit,
          filterQuality: widget.filterQuality,
          semanticLabel: widget.semanticLabel,
          color: widget.color,
          colorBlendMode: widget.colorBlendMode,
          playing: shouldPlay,
          fallback: (_) => _still(),
        );
      },
    );
  }
}
