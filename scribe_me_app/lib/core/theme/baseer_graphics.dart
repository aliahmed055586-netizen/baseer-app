import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Custom vector graphics for Baseer.
///
/// Two rules govern all of them:
///  * they are **decorative** — decorative painters are excluded by
///    its host widget, because a screen reader announcing "graphic" between a
///    heading and a button is noise, not information;
///  * they are **cheap** — no images, no assets, one repaint per animation frame,
///    and they stop when their `TickerMode` is disabled (a hidden `IndexedStack`
///    tab does not burn the battery animating nothing).

/// The Baseer emblem: a geometric eye built from two arcs and a diamond iris,
/// with acoustic wavefronts radiating from it.
class BaseerEmblem extends StatelessWidget {
  const BaseerEmblem({super.key, this.size = 120, this.animate = true});

  final double size;
  final bool animate;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: animate
              ? _Ticker(
                  builder: (t) => CustomPaint(painter: _EmblemPainter(t)),
                )
              : CustomPaint(painter: _EmblemPainter(0)),
        ),
      );
}

/// The compact logo mark for the app bar: iris + one wavefront.
class BaseerLogoMark extends StatelessWidget {
  const BaseerLogoMark({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(painter: _LogoPainter()),
        ),
      );
}

/// The live-listening indicator: rings that breathe while the microphone is open.
class ListeningPulseRing extends StatelessWidget {
  const ListeningPulseRing({
    super.key,
    required this.active,
    this.size = 44,
    this.color,
  });

  final bool active;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final face = color ?? (active ? AppColors.emerald : AppColors.textLow);
    // A static ring when idle: the difference between "listening" and "not" must
    // be legible without motion, and motion stops when the tab is hidden.
    if (!active) {
      return ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(painter: _RingPainter(progress: 1, color: face, staticRing: true)),
        ),
      );
    }
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: _Ticker(
          builder: (t) => CustomPaint(painter: _RingPainter(progress: t, color: face)),
        ),
      ),
    );
  }
}

/// The sonar/radar sweep used by Walking & Hazard Mode.
class SonarRadarPulse extends StatelessWidget {
  const SonarRadarPulse({super.key, required this.active, this.size = 92, this.color});

  final bool active;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final face = color ?? (active ? AppColors.emerald : AppColors.textLow);
    final painter = _SonarPainter(color: face, active: active);
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: active ? _Ticker(builder: (t) => CustomPaint(painter: painter..t = t)) : CustomPaint(painter: painter),
      ),
    );
  }
}

/// A live waveform: bar heights follow the phase of the animation and the
/// amplitude follows the speaking state, so it reads as "voice is moving through
/// here" rather than as decoration.
class AudioWaveform extends StatelessWidget {
  const AudioWaveform({
    super.key,
    this.bars = 18,
    this.height = 44,
    this.active = false,
    this.amplitude = 1,
    this.color,
  });

  final int bars;
  final double height;
  final bool active;
  final double amplitude;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final face = color ?? AppColors.cyan;
    final painter = _WavePainter(bars: bars, color: face, active: active, amplitude: amplitude);
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        // The idle state is a flat line of equal bars: still a waveform shape, no
        // motion, no CPU.
        child: active ? _Ticker(builder: (t) => CustomPaint(painter: painter..t = t)) : CustomPaint(painter: painter),
      ),
    );
  }
}

/// The framing overlay: four corner brackets plus a centre reticle, used where an
/// image is being analysed. It is the visual "the camera is pointed at this" cue
/// a low-vision user recognises instantly, and it costs one painter.
class BaseerViewfinderFrame extends StatelessWidget {
  const BaseerViewfinderFrame({
    super.key,
    this.height = 190,
    this.color,
    this.label,
    this.child,
  });

  final double height;
  final Color? color;
  final String? label;
  final Widget? child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
          constraints:BoxConstraints(minHeight:height,minWidth:double.infinity),
          child: CustomPaint(
            painter: _ViewfinderPainter(color: color ?? AppColors.cyan),
            child: Center(heightFactor:1,
              child: child ??
                  (label == null
                      ? const SizedBox.shrink()
                      : Text(
                          label!,
                          textAlign: TextAlign.center,
                          style: AppTypography.label.copyWith(color: AppColors.textMidOf(context)),
                        )),
            ),
          ),
      );
}

class _ViewfinderPainter extends CustomPainter {
  _ViewfinderPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final arm = size.shortestSide * 0.12;
    final inset = 10.0;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = color;

    void corner(Offset origin, double dx, double dy) {
      canvas.drawLine(origin, origin.translate(arm * dx, 0), paint);
      canvas.drawLine(origin, origin.translate(0, arm * dy), paint);
    }

    final tl = Offset(inset, inset);
    final tr = Offset(size.width - inset, inset);
    final bl = Offset(inset, size.height - inset);
    final br = Offset(size.width - inset, size.height - inset);
    corner(tl, 1, 1);
    corner(tr, -1, 1);
    corner(bl, 1, -1);
    corner(br, -1, -1);

    // Faint guide lines: enough to read as a frame, not enough to hide the content.
    final guide = Paint()
      ..color = color.withValues(alpha: 0.18)
      ..strokeWidth = 1;
    canvas.drawRect(
      Rect.fromPoints(tl.translate(inset, inset), br.translate(-inset, -inset)),
      guide..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_ViewfinderPainter old) => old.color != color;
}

/// The launch screen: the emblem breathing over the obsidian background while the
/// app restores its session. It exists so the first thing a user perceives is the
/// identity, not a bare spinner.
class BaseerSplash extends StatelessWidget {
  const BaseerSplash({super.key, this.label});

  final String? label;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: AppColors.bg,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BaseerEmblem(size: 148),
              const SizedBox(height: 28),
              Text(
                'Baseer',
                style: AppTypography.display.copyWith(
                  color: AppColors.textHi,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 10),
              if (label != null)
                Semantics(
                  liveRegion: true,
                  label: label,
                  child: Text(
                    label!,
                    textAlign: TextAlign.center,
                    style: AppTypography.body.copyWith(color: AppColors.textLow),
                  ),
                ),
              const SizedBox(height: 28),
              const SizedBox(
                width: 120,
                child: LinearProgressIndicator(minHeight: 4),
              ),
            ],
          ),
        ),
      );
}

/// Decorative geometric wavefronts for the Home hero card.
class WaveHeaderGraphic extends StatelessWidget {
  const WaveHeaderGraphic({super.key, this.height = 96, this.color});

  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _WaveHeaderPainter(color: color ?? AppColors.cyan)),
        ),
      );
}

/// Drives a repeating 0..1 phase and rebuilds one painter per frame.
class _Ticker extends StatefulWidget {
  const _Ticker({required this.builder});

  final Widget Function(double t) builder;

  /// Long enough to read as breathing rather than blinking; short enough that a
  /// listening user sees motion immediately after toggling.
  static const Duration period = Duration(milliseconds: 2400);

  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: _Ticker.period);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.of(context) || MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(child:AnimatedBuilder(
        animation: _controller,
        builder: (_, __) => widget.builder(_controller.value),
      ));
}

class _EmblemPainter extends CustomPainter {
  _EmblemPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;

    // Ambient glow behind the mark.
    canvas.drawCircle(
      center,
      r * 0.95,
      Paint()
        ..shader = RadialGradient(
          colors: [AppColors.cyan.withValues(alpha: 0.22), Colors.transparent],
        ).createShader(Rect.fromCircle(center: center, radius: r * 0.95)),
    );

    // Acoustic wavefronts: three arcs per side, phase-shifted so they travel.
    for (var i = 0; i < 3; i++) {
      final phase = (t + i / 3) % 1;
      final radius = r * (0.55 + phase * 0.42);
      final alpha = (1 - phase) * 0.5;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..color = AppColors.cyan.withValues(alpha: alpha);
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawArc(rect, -math.pi * 0.32, math.pi * 0.64, false, paint);
      canvas.drawArc(rect, math.pi * 0.68, math.pi * 0.64, false, paint);
    }

    // The eye outline: a lens formed by two arcs.
    final eyeWidth = r * 1.5;
    final eyeHeight = r * 0.86;
    final eye = Rect.fromCenter(center: center, width: eyeWidth, height: eyeHeight);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = AppColors.textHi;
    canvas.drawArc(eye, math.pi, math.pi, false, outline);
    canvas.drawArc(eye, 0, math.pi, false, outline);

    // Iris: a rotated square (geometric, not organic) with a glowing core.
    final irisPaint = Paint()..color = AppColors.cyan;
    final irisPath = Path();
    const irisR = 0.0;
    final irisSize = r * 0.3;
    irisPath.addPolygon([
      Offset(center.dx, center.dy - irisSize),
      Offset(center.dx + irisSize, center.dy + irisR),
      Offset(center.dx, center.dy + irisSize),
      Offset(center.dx - irisSize, center.dy + irisR),
    ], true);
    canvas.drawPath(irisPath, irisPaint);
    canvas.drawCircle(
      center,
      irisSize * 0.42,
      Paint()..color = AppColors.bg,
    );
    canvas.drawCircle(
      center,
      irisSize * 0.42,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = AppColors.emerald,
    );
  }

  @override
  bool shouldRepaint(_EmblemPainter old) => old.t != t;
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..shader = AppColors.jewelGradient.createShader(Rect.fromCircle(center: center, radius: r)),
    );
    // Lens
    final eye = Rect.fromCenter(center: center, width: r * 1.1, height: r * 0.62);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..color = const Color(0xFF04121F);
    canvas.drawArc(eye, math.pi, math.pi, false, outline);
    canvas.drawArc(eye, 0, math.pi, false, outline);
    canvas.drawCircle(center, r * 0.2, Paint()..color = const Color(0xFF04121F));
  }

  @override
  bool shouldRepaint(CustomPainter old) => false;
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.color, this.staticRing = false});

  final double progress;
  final Color color;
  final bool staticRing;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.width / 2;

    if (staticRing) {
      canvas.drawCircle(
        center,
        maxR * 0.82,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color.withValues(alpha: 0.55),
      );
      return;
    }

    for (var i = 0; i < 3; i++) {
      final phase = (progress + i / 3) % 1;
      canvas.drawCircle(
        center,
        maxR * (0.35 + phase * 0.62),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..color = color.withValues(alpha: (1 - phase) * 0.7),
      );
    }
    canvas.drawCircle(center, maxR * 0.3, Paint()..color = color);
    canvas.drawCircle(center, maxR * 0.3, Paint()..color = AppColors.bg..blendMode = BlendMode.dstIn);
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color || old.staticRing != staticRing;
}

class _SonarPainter extends CustomPainter {
  _SonarPainter({required this.color, required this.active});

  final Color color;
  final bool active;
  double t = 0;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = color.withValues(alpha: 0.25);
    for (final scale in [0.45, 0.72, 1.0]) {
      canvas.drawCircle(center, r * scale, grid);
    }
    canvas.drawLine(center, Offset(center.dx, center.dy - r), grid);
    canvas.drawLine(center, Offset(center.dx + r, center.dy), grid);
    canvas.drawLine(center, Offset(center.dx, center.dy + r), grid);
    canvas.drawLine(center, Offset(center.dx - r, center.dy), grid);

    if (!active) {
      canvas.drawCircle(center, r * 0.22, Paint()..color = color.withValues(alpha: 0.4));
      return;
    }

    // The sweep: a fading wedge plus a bright leading edge.
    final sweep = t * 2 * math.pi;
    final wedge = Path()
      ..moveTo(center.dx, center.dy)
      ..arcTo(Rect.fromCircle(center: center, radius: r), sweep - 1.1, 1.1, false)
      ..close();
    canvas.drawPath(
      wedge,
      Paint()
        ..shader = SweepGradient(
          startAngle: sweep - 1.1,
          endAngle: sweep,
          colors: [color.withValues(alpha: 0), color.withValues(alpha: 0.45)],
          transform: GradientRotation(sweep - 1.1),
        ).createShader(Rect.fromCircle(center: center, radius: r)),
    );
    canvas.drawLine(
      center,
      Offset(center.dx + r * math.cos(sweep), center.dy + r * math.sin(sweep)),
      Paint()
        ..strokeWidth = 2.4
        ..color = color,
    );
    canvas.drawCircle(center, r * 0.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SonarPainter old) => true;
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.bars,
    required this.color,
    required this.active,
    required this.amplitude,
  });

  final int bars;
  final Color color;
  final bool active;
  final double amplitude;
  double t = 0;

  @override
  void paint(Canvas canvas, Size size) {
    final barWidth = size.width / (bars * 1.7);
    final gap = (size.width - barWidth * bars) / (bars - 1);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth;

    for (var i = 0; i < bars; i++) {
      final x = i * (barWidth + gap) + barWidth / 2;
      final wave = active
          ? (0.35 + 0.65 * (0.5 + 0.5 * math.sin((t * 2 * math.pi) + i * 0.7))).clamp(0.1, 1.0)
          : 0.28;
      final h = size.height * wave * (active ? amplitude : 1);
      paint.color = color.withValues(alpha: active ? 0.55 + wave * 0.45 : 0.45);
      canvas.drawLine(
        Offset(x, size.height / 2 - h / 2),
        Offset(x, size.height / 2 + h / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => true;
}

class _WaveHeaderPainter extends CustomPainter {
  _WaveHeaderPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (var line = 0; line < 3; line++) {
      final path = Path();
      final baseY = size.height * (0.45 + line * 0.16);
      path.moveTo(0, baseY);
      for (var x = 0.0; x <= size.width; x += 6) {
        final progress = x / size.width;
        final y = baseY +
            math.sin(progress * math.pi * 3 + line) * (size.height * 0.16) *
                (1 - progress * 0.4);
        path.lineTo(x, y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = line == 0 ? 2.4 : 1.6
          ..color = color.withValues(alpha: line == 0 ? 0.45 : 0.22),
      );
    }
  }

  @override
  bool shouldRepaint(_WaveHeaderPainter old) => old.color != color;
}
