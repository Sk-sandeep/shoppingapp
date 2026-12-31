import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Launches the signature warped "genie / funnel suction" fly-to-bag animation
/// observed in the reference video: the product image stretches into a curved
/// funnel whose narrow mouth slides straight into the floating orange bag icon.
Future<void> launchGenieFlyToBag({
  required BuildContext context,
  required GlobalKey sourceKey,
  required GlobalKey targetKey,
  required VoidCallback onArrived,
  Color fallbackTint = const Color(0xFFF7CFD6),
}) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  final sourceBox = sourceKey.currentContext?.findRenderObject() as RenderBox?;
  final targetBox = targetKey.currentContext?.findRenderObject() as RenderBox?;

  if (overlay == null || sourceBox == null || targetBox == null) {
    onArrived();
    return;
  }

  final sourceTopLeft = sourceBox.localToGlobal(Offset.zero);
  final sourceRect = sourceTopLeft & sourceBox.size;
  final targetTopLeft = targetBox.localToGlobal(Offset.zero);
  final targetCenter = targetTopLeft +
      Offset(targetBox.size.width * 0.5, targetBox.size.height * 0.42);

  // Capture the actual rendered product card image for true pixel-warped suction.
  ui.Image? snapshot;
  final boundary = sourceKey.currentContext?.findRenderObject();
  if (boundary is RenderRepaintBoundary) {
    try {
      snapshot = await boundary.toImage(pixelRatio: 1.5);
    } catch (_) {
      snapshot = null;
    }
  }

  if (!context.mounted) {
    snapshot?.dispose();
    return;
  }

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _GenieOverlayWidget(
      snapshot: snapshot,
      sourceRect: sourceRect,
      targetCenter: targetCenter,
      fallbackTint: fallbackTint,
      onComplete: () {
        entry.remove();
        snapshot?.dispose();
        onArrived();
      },
    ),
  );

  overlay.insert(entry);
}

class _GenieOverlayWidget extends StatefulWidget {
  const _GenieOverlayWidget({
    required this.snapshot,
    required this.sourceRect,
    required this.targetCenter,
    required this.fallbackTint,
    required this.onComplete,
  });

  final ui.Image? snapshot;
  final Rect sourceRect;
  final Offset targetCenter;
  final Color fallbackTint;
  final VoidCallback onComplete;

  @override
  State<_GenieOverlayWidget> createState() => _GenieOverlayWidgetState();
}

class _GenieOverlayWidgetState extends State<_GenieOverlayWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    )
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          widget.onComplete();
        }
      })
      ..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              size: Size.infinite,
              painter: _GenieSuctionPainter(
                image: widget.snapshot,
                sourceRect: widget.sourceRect,
                targetCenter: widget.targetCenter,
                progress: _controller.value,
                fallbackTint: widget.fallbackTint,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _GenieSuctionPainter extends CustomPainter {
  _GenieSuctionPainter({
    required this.image,
    required this.sourceRect,
    required this.targetCenter,
    required this.progress,
    required this.fallbackTint,
  });

  final ui.Image? image;
  final Rect sourceRect;
  final Offset targetCenter;
  final double progress;
  final Color fallbackTint;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0);
    // Slight anticipation then brisk suction into the bag mouth.
    final headT = Curves.easeInOutCubic.transform((t * 1.38).clamp(0.0, 1.0));
    final tailT = Curves.easeInCubic.transform(((t - 0.14) / 0.86).clamp(0.0, 1.0));

    final opacity = t > 0.82 ? (1.0 - (t - 0.82) / 0.18).clamp(0.0, 1.0) : 1.0;

    if (image == null) {
      // Clean fallback curved badge if snapshot capture wasn't available.
      final p = Curves.easeInOutCubic.transform(t);
      final cx = ui.lerpDouble(sourceRect.center.dx, targetCenter.dx, p)!;
      final cy = ui.lerpDouble(sourceRect.center.dy, targetCenter.dy, p)! -
          math.sin(p * math.pi) * 44;
      final r = ui.lerpDouble(sourceRect.shortestSide * 0.42, 8, p)!;
      canvas.drawCircle(
        Offset(cx, cy),
        r,
        Paint()..color = fallbackTint.withValues(alpha: opacity),
      );
      return;
    }

    const slices = 38;
    final imgW = image!.width.toDouble();
    final imgH = image!.height.toDouble();

    final srcTopY = sourceRect.top;
    final srcBottomY = sourceRect.bottom;
    final srcCenterX = sourceRect.center.dx;
    final srcWidth = sourceRect.width;

    // Slight curved arc bowing outward away from target mid-flight.
    final arcBow = (srcCenterX < targetCenter.dx ? -1.0 : 1.0) * 28.0;

    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..color = Color.fromRGBO(255, 255, 255, opacity);

    for (var i = 0; i < slices; i++) {
      // u = 0 is top edge of product image, u = 1 is bottom edge (enters bag first).
      final u0 = i / slices;
      final u1 = (i + 1) / slices;

      // Bottom edge leads into the bag while top edge trails behind.
      final sliceProgress = ui.lerpDouble(tailT, headT, u0)!;
      final nextProgress = ui.lerpDouble(tailT, headT, u1)!;

      final y0 = ui.lerpDouble(
        ui.lerpDouble(srcTopY, srcBottomY, u0)!,
        targetCenter.dy,
        sliceProgress,
      )!;
      final y1 = ui.lerpDouble(
        ui.lerpDouble(srcTopY, srcBottomY, u1)!,
        targetCenter.dy,
        nextProgress,
      )!;

      // Smooth S-curve funnel horizontal center toward bag mouth.
      final easeX = Curves.easeInOutCubic.transform(sliceProgress);
      final bow = math.sin(sliceProgress * math.pi) * arcBow * (1.0 - u0 * 0.45);
      final cx = ui.lerpDouble(srcCenterX, targetCenter.dx, easeX)! + bow;

      // Pinch width tightly as each slice approaches the bag opening.
      final pinch = math.pow(1.0 - sliceProgress, 1.35).toDouble();
      final sliceWidth =
          math.max(6.0, ui.lerpDouble(10.0, srcWidth, pinch)! * (1.0 - 0.14 * t));

      final dstRect = Rect.fromLTWH(
        cx - sliceWidth * 0.5,
        math.min(y0, y1) - 0.8,
        sliceWidth,
        (y1 - y0).abs() + 2.0,
      );

      final srcRect = Rect.fromLTWH(
        0,
        u0 * imgH,
        imgW,
        (u1 - u0) * imgH,
      );

      canvas.drawImageRect(image!, srcRect, dstRect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GenieSuctionPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
