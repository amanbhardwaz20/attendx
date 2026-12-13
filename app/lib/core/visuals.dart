import 'dart:math' as math;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const cobalt = Color(0xff007aff);
const cobaltBright = Color(0xff0a84ff);
const obsidian = Color(0xff060d1f);
const ice = Color(0xffc4e8ff);
const mint = Color(0xff30d158);
const peach = Color(0xffff9f0a);
const rose = Color(0xffff453a);
const sky = Color(0xff64d2ff);

Duration motion(BuildContext context, [int milliseconds = 240]) => Duration(
  milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : milliseconds,
);

/// Apple-calibrated semantic surface and foreground ink pairs.
(Color, Color) accent(BuildContext context, int tone) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (tone) {
    1 =>
      dark
          ? (const Color(0xff123220), const Color(0xff34d399))
          : (const Color(0xffe8faee), const Color(0xff136f38)),
    2 =>
      dark
          ? (const Color(0xff3a1618), const Color(0xffff6961))
          : (const Color(0xffffebea), const Color(0xffb91c1c)),
    3 =>
      dark
          ? (const Color(0xff38260e), const Color(0xffffb340))
          : (const Color(0xfffff4df), const Color(0xffa14a00)),
    4 =>
      dark
          ? (const Color(0xff1d1c3e), const Color(0xff8e8dff))
          : (const Color(0xffececff), const Color(0xff3f3ec9)),
    _ =>
      dark
          ? (const Color(0xff112645), const Color(0xff409cff))
          : (const Color(0xffe8f2ff), const Color(0xff005bbf)),
  };
}

/// Custom-painted Apple-style squircle tile containing the geometric AX check-monogram.
class AttendXLogoMark extends StatelessWidget {
  const AttendXLogoMark({
    this.size = 38,
    this.rounded = true,
    super.key,
  });

  final double size;
  final bool rounded;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _LogoMarkPainter(rounded: rounded),
      ),
    ),
  );
}

class _LogoMarkPainter extends CustomPainter {
  const _LogoMarkPainter({required this.rounded});

  final bool rounded;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final rect = Offset.zero & Size(s, s);
    final radius = Radius.circular(rounded ? s * 0.24 : 0);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cobaltBright, Color(0xff005ce6), Color(0xff091b4a)],
        ).createShader(rect),
    );
    canvas.drawCircle(
      Offset(s * 0.24, s * 0.18),
      s * 0.45,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: .22),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: Offset(s * 0.24, s * 0.18), radius: s * 0.45)),
    );

    if (rounded) {
      canvas.drawRRect(
        rrect.deflate(s * 0.02),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, s * 0.025)
          ..color = Colors.white.withValues(alpha: .24),
      );
    }

    Offset pt(double nx, double ny) => Offset(nx * s / 100, ny * s / 100);

    // Subtle orbital arc behind the monogram
    canvas.drawArc(
      Rect.fromCircle(center: pt(50, 50), radius: s * 0.34),
      -math.pi * 0.85,
      math.pi * 1.1,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, s * 0.024)
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: .18),
    );

    final mainStroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.09
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final checkStroke = Paint()
      ..color = mint
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.08
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final secondaryStroke = Paint()
      ..color = ice
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.09
      ..strokeCap = StrokeCap.round;

    // Geometric "A" strokes
    canvas.drawPath(
      Path()
        ..moveTo(pt(19, 71).dx, pt(19, 71).dy)
        ..lineTo(pt(37, 27).dx, pt(37, 27).dy)
        ..lineTo(pt(45, 47).dx, pt(45, 47).dy),
      mainStroke,
    );

    // Emerald checkmark crossbar
    canvas.drawPath(
      Path()
        ..moveTo(pt(26, 56).dx, pt(26, 56).dy)
        ..lineTo(pt(35, 66).dx, pt(35, 66).dy)
        ..lineTo(pt(54, 41).dx, pt(54, 41).dy),
      checkStroke,
    );

    // Interlocking "X" strokes
    canvas.drawLine(pt(57, 29), pt(80, 71), secondaryStroke);
    canvas.drawLine(pt(80, 29), pt(57, 71), mainStroke);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoMarkPainter oldDelegate) =>
      oldDelegate.rounded != rounded;
}

class AccentIcon extends StatelessWidget {
  const AccentIcon(this.icon, {this.tone = 0, this.size = 41, super.key});

  final IconData icon;
  final int tone;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = accent(context, tone);
    return Container(
      alignment: Alignment.center,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(size * .30),
        border: Border.all(
          color: foreground.withValues(alpha: .16),
          width: 0.8,
        ),
      ),
      child: Icon(icon, color: foreground, size: size * .50),
    );
  }
}

/// Precision orbital geometric artwork for Apple-inspired hero and launch surfaces.
class OrbitArtwork extends StatelessWidget {
  const OrbitArtwork({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(painter: const _OrbitPainter(), size: Size.infinite),
    ),
  );
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 200;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(unit);

    // Concentric precision rings
    final thinRing = Paint()
      ..color = Colors.white.withValues(alpha: .15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25;
    for (final radius in const [44.0, 68.0, 92.0]) {
      canvas.drawCircle(Offset.zero, radius, thinRing);
    }

    // Glowing progress arc
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 68),
      -math.pi * 0.72,
      math.pi * 1.18,
      false,
      Paint()
        ..color = sky.withValues(alpha: .62)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4.2
        ..strokeCap = StrokeCap.round,
    );

    // Emerald inner attendance arc
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: 44),
      -math.pi * 0.35,
      math.pi * 1.32,
      false,
      Paint()
        ..color = mint.withValues(alpha: .78)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.8
        ..strokeCap = StrokeCap.round,
    );

    // Frosted center glass medallion
    canvas.drawCircle(
      Offset.zero,
      25,
      Paint()..color = Colors.white.withValues(alpha: .14),
    );
    canvas.drawCircle(
      Offset.zero,
      25,
      Paint()
        ..color = Colors.white.withValues(alpha: .35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-8, 1)
        ..lineTo(-2, 7)
        ..lineTo(9, -6),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // Accent orbital nodes
    canvas.drawCircle(const Offset(53, -43), 4.5, Paint()..color = sky);
    canvas.drawCircle(const Offset(-61, 29), 4, Paint()..color = mint);
    canvas.drawCircle(const Offset(26, 88), 3, Paint()..color = ice);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OrbitPainter oldDelegate) => false;
}

class GradientPanel extends StatelessWidget {
  const GradientPanel({
    required this.child,
    this.padding = const EdgeInsets.all(22),
    this.colors = const [Color(0xff081d47), Color(0xff0051d5)],
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: colors,
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: Colors.white.withValues(alpha: .14),
        width: 0.9,
      ),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class WorkspaceHero extends StatelessWidget {
  const WorkspaceHero({
    required this.title,
    required this.date,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
    this.admin = false,
    super.key,
  });

  final String title;
  final String date;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onAction;
  final bool admin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pillColor = admin ? sky : mint;
    return MotionEntrance(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: admin
                  ? const [Color(0xff071124), Color(0xff112d5e)]
                  : const [Color(0xff071b42), Color(0xff0051d5)],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: .16),
              width: 0.9,
            ),
            borderRadius: BorderRadius.circular(24),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              children: [
                PositionedDirectional(
                  end: box.maxWidth >= 500 ? 28 : -26,
                  bottom: -6,
                  child: Opacity(
                    opacity: box.maxWidth >= 500 ? .95 : .32,
                    child: const SizedBox(
                      width: 158,
                      height: 158,
                      child: OrbitArtwork(),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    22,
                    22,
                    box.maxWidth >= 500 ? 196 : 22,
                    22,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: .18),
                            width: 0.7,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: pillColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 7),
                              Flexible(
                                child: Text(
                                  date,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: Colors.white.withValues(alpha: .92),
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.9,
                          ),
                        ),
                      ),
                      const SizedBox(height: 15),
                      FilledButton.icon(
                        onPressed: onAction,
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: obsidian,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(999),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                        ),
                        icon: Icon(actionIcon, size: 19),
                        label: Text(
                          actionLabel,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MotionEntrance extends StatelessWidget {
  const MotionEntrance({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: motion(context, 360),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, (1 - value) * 8),
        child: child,
      ),
    ),
  );
}

enum LoadingScene {
  startup('Getting AttendX ready', Icons.verified_outlined, 0),
  workspace('Opening your workspace', Icons.lock_open_rounded, 4),
  overview('Loading your overview', Icons.space_dashboard_outlined, 0),
  timetable('Loading the timetable', Icons.calendar_view_week_outlined, 4),
  subjects('Loading subjects', Icons.school_outlined, 0),
  records('Loading attendance records', Icons.fact_check_outlined, 1),
  exams('Loading exams', Icons.event_note_outlined, 3),
  reports('Preparing attendance reports', Icons.query_stats_outlined, 4),
  inbox('Opening your inbox', Icons.inbox_outlined, 2),
  people('Loading students', Icons.people_outline, 0),
  recap('Loading your semester recap', Icons.auto_awesome_outlined, 4),
  backup('Checking backup and restore', Icons.shield_outlined, 1),
  settings('Loading settings', Icons.settings_outlined, 0);

  const LoadingScene(this.label, this.icon, this.tone);

  final String label;
  final IconData icon;
  final int tone;

  bool get isLaunch => this == startup || this == workspace;
}

class AttendxLoading extends StatelessWidget {
  const AttendxLoading(
    this.scene, {
    this.label,
    this.compact = false,
    super.key,
  });

  final LoadingScene scene;
  final String? label;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final title = label ?? scene.label;
    final launch = scene.isLaunch;
    final (tint, ink) = accent(context, scene.tone);
    final foreground = launch ? Colors.white : colors.onSurface;
    final progressColor = launch ? cobaltBright : ink;
    final progress = LinearProgressIndicator(
      value: reduced ? .32 : null,
      backgroundColor: launch ? Colors.white12 : tint,
      color: progressColor,
      minHeight: 4,
      borderRadius: BorderRadius.circular(99),
    );
    final header = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: launch
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        if (launch) ...[
          SizedBox(
            height: 112,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const SizedBox(width: 196, height: 112, child: OrbitArtwork()),
                MotionEntrance(
                  child: scene == LoadingScene.startup
                      ? const AttendXLogoMark(size: 62)
                      : Container(
                          width: 58,
                          height: 58,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [cobaltBright, Color(0xff0051d5)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            border: Border.all(color: Colors.white38),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(scene.icon, color: Colors.white, size: 28),
                        ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'AttendX',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.9,
            ),
          ),
          const SizedBox(height: 8),
        ] else ...[
          AccentIcon(scene.icon, tone: scene.tone),
          const SizedBox(height: 12),
        ],
        Text(
          title,
          textAlign: launch ? TextAlign.center : TextAlign.start,
          style:
              (launch ? theme.textTheme.bodyLarge : theme.textTheme.titleMedium)
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 15),
        if (launch) SizedBox(width: 174, child: progress) else progress,
      ],
    );
    final contents = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (launch)
          header
        else
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: colors.outlineVariant, width: 0.8),
            ),
            child: Padding(padding: const EdgeInsets.all(18), child: header),
          ),
        if (!launch && !compact) ...[
          const SizedBox(height: 15),
          _SectionPlaceholders(scene, tint: tint),
        ],
      ],
    );
    final content = SingleChildScrollView(
      padding: EdgeInsets.all(compact ? 4 : 20),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: launch ? 350 : 780),
          child: contents,
        ),
      ),
    );
    return Material(
      color: launch ? Colors.black : Colors.transparent,
      child: Semantics(
        liveRegion: true,
        label: title,
        child: ExcludeSemantics(
          child: launch
              ? DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(
                      radius: 1.15,
                      center: Alignment(.42, -.55),
                      colors: [
                        Color(0xff0b2f6e),
                        Color(0xff050c1a),
                        Colors.black,
                      ],
                    ),
                  ),
                  child: SafeArea(child: Center(child: content)),
                )
              : content,
        ),
      ),
    );
  }
}

class _SectionPlaceholders extends StatelessWidget {
  const _SectionPlaceholders(this.scene, {required this.tint});

  final LoadingScene scene;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surfaceContainer;
    Widget block(double height, {double? width, Color? color}) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color ?? base,
        borderRadius: BorderRadius.circular(14),
      ),
    );
    Widget row({double lead = 37}) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          block(lead, width: lead, color: tint),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                block(11, width: 155),
                const SizedBox(height: 7),
                block(8, width: 92),
              ],
            ),
          ),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(6),
      child: switch (scene) {
        LoadingScene.timetable || LoadingScene.exams => Column(
          children: [
            Row(
              children: [
                for (var day = 0; day < 7; day++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: block(50, color: day == 1 ? tint : base),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 19),
            row(lead: 29),
            row(lead: 29),
          ],
        ),
        LoadingScene.reports || LoadingScene.subjects => SizedBox(
          height: 115,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final height in const [48.0, 78.0, 62.0, 99.0, 82.0, 113.0])
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: block(height, color: height >= 90 ? tint : base),
                  ),
                ),
            ],
          ),
        ),
        LoadingScene.overview ||
        LoadingScene.recap ||
        LoadingScene.backup => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            block(68, color: tint),
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(child: block(77)),
                const SizedBox(width: 11),
                Expanded(child: block(77)),
              ],
            ),
          ],
        ),
        _ => Column(children: [row(), row(), row()]),
      },
    );
  }
}

/// The main column keeps its reading order on small screens.
class WorkspaceColumns extends StatelessWidget {
  const WorkspaceColumns({
    required this.primary,
    required this.secondary,
    super.key,
  });

  final Widget primary;
  final Widget secondary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => size.maxWidth >= 700
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: primary),
              const SizedBox(width: 16),
              Expanded(flex: 2, child: secondary),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [primary, const SizedBox(height: 14), secondary],
          ),
  );
}

class TimelineMarker extends StatelessWidget {
  const TimelineMarker(this.time, {super.key});

  final String time;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: colors.primary,
            shape: BoxShape.circle,
            border: Border.all(
              color: colors.primary.withValues(alpha: .28),
              width: 3,
            ),
          ),
        ),
        const SizedBox(width: 9),
        Flexible(
          child: Text(
            time,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}
