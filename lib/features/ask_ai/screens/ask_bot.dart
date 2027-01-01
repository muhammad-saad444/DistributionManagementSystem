// The little robot in the dashboard's bottom right corner: it waves and dances for a few seconds,
// says it is there to help, rests, and starts again. Tapping it opens Ask depotOS.
import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:an_agency/core/ui/app_theme.dart';

class AskBot extends StatefulWidget {
  final VoidCallback onTap;
  const AskBot({super.key, required this.onTap});

  static const dance = Duration(seconds: 7);
  static const rest = Duration(seconds: 20); // standing still costs the device nothing

  /// Closed with its ×: stays away until the app is opened again.
  static bool closed = false;

  @override
  State<AskBot> createState() => _AskBotState();
}

class _AskBotState extends State<AskBot> with SingleTickerProviderStateMixin {
  late final _move = AnimationController(vsync: this, duration: AskBot.dance);
  Timer? _next;
  bool _talking = false;

  @override
  void initState() {
    super.initState();
    _move.addStatusListener((s) {
      if (s != AnimationStatus.completed || !mounted) return;
      setState(() => _talking = false);
      _next = Timer(AskBot.rest, _start);
    });
    if (!AskBot.closed) _next = Timer(const Duration(seconds: 1), _start);
  }

  void _start() {
    if (!mounted) return;
    setState(() => _talking = true);
    // Phones and PCs set to reduce motion get the message without the dancing.
    if (!MediaQuery.disableAnimationsOf(context)) _move.forward(from: 0);
  }

  void _close() {
    AskBot.closed = true;
    _next?.cancel();
    _move.stop();
    setState(() {});
  }

  @override
  void dispose() {
    _next?.cancel();
    _move.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AskBot.closed) return const SizedBox.shrink();
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      IgnorePointer(
        ignoring: !_talking,
        child: AnimatedOpacity(
          opacity: _talking ? 1 : 0,
          duration: const Duration(milliseconds: 250),
          child: _bubble(),
        ),
      ),
      Semantics(
        button: true,
        label: 'Ask depotOS',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: RepaintBoundary(child: CustomPaint(size: const Size(96, 116), painter: BotPainter(_move))),
          ),
        ),
      ),
    ]);
  }

  Widget _bubble() => Container(
        width: 190,
        margin: const EdgeInsets.only(top: 6),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border),
          borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(AppRadius.sheet), topRight: Radius.circular(AppRadius.sheet), bottomLeft: Radius.circular(AppRadius.sheet)),
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 14, offset: Offset(0, 4))],
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 0, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Ask me anything!', style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.text)),
                  const SizedBox(height: 3),
                  Text("I'm here to help you.", style: GoogleFonts.inter(fontSize: 13, color: AppColors.muted)),
                ]),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Hide',
            onPressed: _close,
            icon: const Icon(Icons.close, size: 16, color: AppColors.muted),
          ),
        ]),
      );
}

/// Draws the robot, [move] 0..1 through one dance. It starts and ends standing still.
class BotPainter extends CustomPainter {
  final Animation<double> move;
  BotPainter(this.move) : super(repaint: move);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 121);
    final p = move.value;
    // 0 standing still, 1 dancing; eases in and out at the ends.
    final on = Curves.easeInOut.transform(min(1.0, min(p, 1 - p) * 10));
    final beat = p * AskBot.dance.inMilliseconds / 1000 * 2 * pi; // one turn a second
    final sway = sin(beat) * .11 * on, hop = sin(beat).abs() * 7 * on;

    final navy = Paint()..color = AppColors.navy;
    final dark = Paint()..color = AppColors.navyDark;
    final brass = Paint()..color = AppColors.amber;
    final face = Paint()..color = AppColors.brandSoft;
    Paint line(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w;
    RRect box(double l, double t, double r, double b, double radius) => RRect.fromLTRBR(l, t, r, b, Radius.circular(radius));

    canvas.drawOval(Rect.fromCenter(center: const Offset(50, 116), width: 46 - hop, height: 6), Paint()..color = const Color(0x26000000));

    canvas.translate(50, 114);
    canvas.rotate(sway);
    canvas.translate(-50, -114 - hop);

    // Feet, lifted in turn
    final step = sin(beat) * 5 * on;
    canvas.drawRRect(box(35, 95 - max(0, step), 47, 114 - max(0, step), 5), dark);
    canvas.drawRRect(box(53, 95 + min(0, step), 65, 114 + min(0, step), 5), dark);

    // Arms: hanging at rest, up and waving while dancing
    void arm(double side) {
      final wave = sin(beat * 2 + (side > 0 ? 0 : pi / 2)) * .42;
      final angle = (1.25 * (1 - on)) + ((-1.0 + wave) * on); // from pointing down to pointing up
      final shoulder = Offset(50 + side * 21, 72);
      final hand = shoulder + Offset(side * cos(angle), sin(angle)) * 23;
      canvas.drawLine(shoulder, hand, line(AppColors.navyMid, 7));
      canvas.drawCircle(hand, 6, brass);
    }

    arm(-1);
    arm(1);

    // Body
    canvas.drawRRect(box(29, 63, 71, 99, 12), navy);
    canvas.drawCircle(const Offset(50, 80), 6, brass);

    // Head, nodding to the other side
    canvas.translate(50, 62);
    canvas.rotate(-sway * 1.4);
    canvas.translate(-50, -62);
    canvas.drawLine(const Offset(50, 22), const Offset(50, 14), line(AppColors.navyMid, 3));
    canvas.drawCircle(const Offset(50, 11), 5, brass);
    canvas.drawRRect(box(24, 21, 76, 61, 15), navy);
    canvas.drawRRect(box(30, 28, 70, 54, 10), face);
    final blink = (p * 14) % 3.5 < .25 && on > 0 ? .15 : 1.0;
    for (final x in const [41.0, 59.0]) {
      canvas.drawOval(Rect.fromCenter(center: Offset(x, 38), width: 6, height: 8 * blink), dark);
    }
    canvas.drawArc(Rect.fromCenter(center: const Offset(50, 43), width: 16, height: 10), .25, pi - .5, false, line(AppColors.navyDark, 2.4));
  }

  @override
  bool shouldRepaint(BotPainter old) => old.move != move;
}
