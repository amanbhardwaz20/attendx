// ignore: deprecated_member_use
import 'package:flutter/material.dart';

const plum = Color(0xff251344);
const lilac = Color(0xffdac9ff);
const mint = Color(0xffb8f4d8);
const peach = Color(0xffffd3b8);
const rose = Color(0xffffc9db);

Duration motion(BuildContext context, [int milliseconds = 260]) => Duration(
  milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : milliseconds,
);

/// Colored surfaces use explicit foreground pairs in both themes.
(Color, Color) accent(BuildContext context, int tone) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (tone) {
    1 =>
      dark
          ? (const Color(0xff174136), mint)
          : (const Color(0xffdef6ea), const Color(0xff145443)),
    2 =>
      dark
          ? (const Color(0xff532c36), rose)
          : (const Color(0xffffe5ec), const Color(0xff822843)),
    3 =>
      dark
          ? (const Color(0xff493225), peach)
          : (const Color(0xffffead7), const Color(0xff814118)),
    4 =>
      dark
          ? (const Color(0xff243956), const Color(0xffc8e1ff))
          : (const Color(0xffe3eeff), const Color(0xff284d83)),
    _ =>
      dark
          ? (const Color(0xff392d59), lilac)
          : (const Color(0xffebe1ff), const Color(0xff563199)),
  };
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
        borderRadius: BorderRadius.circular(size * .32),
      ),
      child: Icon(icon, color: foreground, size: size * .52),
    );
  }
}

/// Decorative campus motif. Its interactive counterpart is the real dashboard.
class CampusArtwork extends StatelessWidget {
  const CampusArtwork({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(painter: const _CampusPainter(), size: Size.infinite),
    ),
  );
}

class _CampusPainter extends CustomPainter {
  const _CampusPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 200;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(unit);
    final line = Paint()
      ..color = Colors.white.withValues(alpha: .23)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.15;
    canvas.save();
    canvas.rotate(-.62);
    canvas.drawOval(const Rect.fromLTWH(-95, -41, 190, 82), line);
    canvas.drawOval(const Rect.fromLTWH(-107, -50, 214, 100), line);
    canvas.restore();

    void tile(
      Offset center,
      Size size,
      double angle,
      Color color, {
      bool check = false,
    }) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      final rect = Offset(-size.width / 2, -size.height / 2) & size;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(15)),
        Paint()..color = color,
      );
      final mark = Paint()
        ..color = plum
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      if (check) {
        canvas.drawPath(
          Path()
            ..moveTo(-11, 1)
            ..lineTo(-3, 9)
            ..lineTo(13, -8),
          mark,
        );
      } else {
        for (var i = 0; i < 3; i++) {
          final x = (i - 1) * 8.0;
          canvas.drawLine(Offset(x, 9), Offset(x, 2 - i * 5), mark);
        }
      }
      canvas.restore();
    }

    tile(const Offset(-40, 25), const Size(55, 55), -.24, lilac);
    tile(const Offset(47, -33), const Size(49, 49), .23, peach, check: true);
    tile(const Offset(7, 1), const Size(64, 64), -.13, mint, check: true);
    canvas.drawCircle(const Offset(-58, -48), 4, Paint()..color = rose);
    canvas.drawCircle(const Offset(73, 33), 5, Paint()..color = lilac);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CampusPainter oldDelegate) => false;
}

class GradientPanel extends StatelessWidget {
  const GradientPanel({
    required this.child,
    this.padding = const EdgeInsets.all(22),
    this.colors = const [plum, Color(0xff5b3093)],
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
      borderRadius: BorderRadius.circular(27),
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
    final color = admin ? sky : mint;
    return MotionEntrance(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(25),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: admin
                  ? const [midnight, Color(0xff254966)]
                  : const [plum, Color(0xff554098)],
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              children: [
                PositionedDirectional(
                  end: box.maxWidth >= 500 ? 34 : -20,
                  bottom: 6,
                  child: Opacity(
                    opacity: box.maxWidth >= 500 ? 1 : .37,
                    child: const SizedBox(
                      width: 154,
                      height: 135,
                      child: CampusArtwork(),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    22,
                    22,
                    box.maxWidth >= 500 ? 192 : 22,
                    22,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        date,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: color,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(height: 13),
                      FilledButton.icon(
                        onPressed: onAction,
                        style: FilledButton.styleFrom(
                          backgroundColor: color,
                          foregroundColor: midnight,
                        ),
                        icon: Icon(actionIcon),
                        label: Text(actionLabel),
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
    duration: motion(context, 400),
    curve: Curves.easeOutCubic,
    child: child,
    builder: (context, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, (1 - value) * 10),
        child: child,
      ),
    ),
  );
}

const midnight = Color(0xff102239);
const amber = Color(0xffffcd80);
const sky = Color(0xffa5e7ff);

enum LoadingScene {
  startup('Getting AttendX ready', Icons.bolt_rounded, 3),
  workspace('Opening your workspace', Icons.lock_open_rounded, 4),
  overview('Loading your overview', Icons.space_dashboard_outlined, 4),
  timetable('Loading the timetable', Icons.view_week_outlined, 3),
  subjects('Loading subjects', Icons.school_outlined, 0),
  records('Loading attendance records', Icons.fact_check_outlined, 1),
  exams('Loading exams', Icons.event_note_outlined, 3),
  reports('Preparing attendance reports', Icons.query_stats_outlined, 4),
  inbox('Opening your inbox', Icons.inbox_outlined, 2),
  people('Loading students', Icons.people_outline, 0),
  recap('Loading your semester recap', Icons.auto_awesome_outlined, 2),
  backup('Checking backup and restore', Icons.shield_outlined, 1),
  settings('Loading settings', Icons.settings_outlined, 4);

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
    final progressColor = launch ? mint : ink;
    final progress = LinearProgressIndicator(
      value: reduced ? .32 : null,
      backgroundColor: launch ? Colors.white24 : tint,
      color: progressColor,
      minHeight: 4,
      borderRadius: BorderRadius.circular(4),
    );
    final header = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: launch
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        if (launch) ...[
          SizedBox(
            height: 107,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const SizedBox(width: 191, height: 110, child: CampusArtwork()),
                MotionEntrance(
                  child: Container(
                    width: 55,
                    height: 55,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(colors: [mint, sky]),
                      border: Border.all(color: Colors.white54),
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: Icon(scene.icon, color: midnight, size: 28),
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
              fontWeight: FontWeight.w900,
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
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w700),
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
              gradient: LinearGradient(
                colors: [
                  colors.surface,
                  Color.alphaBlend(tint.withValues(alpha: .42), colors.surface),
                ],
              ),
              borderRadius: BorderRadius.circular(21),
              border: Border.all(color: colors.outlineVariant),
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
      color: launch ? midnight : Colors.transparent,
      child: Semantics(
        liveRegion: true,
        label: title,
        child: ExcludeSemantics(
          child: launch
              ? DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: RadialGradient(
                      radius: 1.1,
                      center: Alignment(.48, -.6),
                      colors: [Color(0xff51468a), Color(0xff191e3b), midnight],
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
        borderRadius: BorderRadius.circular(13),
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
          width: 11,
          height: 11,
          decoration: BoxDecoration(
            color: colors.primary,
            shape: BoxShape.circle,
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
