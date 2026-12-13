// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'data.dart' as db;
import 'visuals.dart';
export 'visuals.dart';

const brand = cobalt;

ThemeData attendxTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: brand,
    brightness: brightness,
    primary: dark ? cobaltBright : cobalt,
    onPrimary: Colors.white,
    surface: dark ? const Color(0xff1c1c1e) : Colors.white,
    surfaceContainerLowest: dark ? const Color(0xff121214) : Colors.white,
    surfaceContainerLow: dark
        ? const Color(0xff242426)
        : const Color(0xfff9f9fb),
    surfaceContainer: dark ? const Color(0xff2c2c2e) : const Color(0xffe5e5ea),
    surfaceContainerHigh: dark
        ? const Color(0xff3a3a3c)
        : const Color(0xffdcdcde),
    primaryContainer: dark ? const Color(0xff0f2d56) : const Color(0xffe5f1ff),
    onPrimaryContainer: dark
        ? const Color(0xff99ccff)
        : const Color(0xff004a99),
    outlineVariant: dark ? const Color(0xff38383a) : const Color(0xffd8d8df),
  );
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? const Color(0xff000000)
        : const Color(0xfff2f2f7),
  );
  final hairline = scheme.outlineVariant.withValues(alpha: dark ? .8 : .75);
  OutlineInputBorder fieldBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        letterSpacing: -1.0,
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.4),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: hairline, width: 0.8),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      border: fieldBorder(hairline),
      enabledBorder: fieldBorder(hairline),
      focusedBorder: fieldBorder(scheme.primary, 1.5),
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 44),
        side: BorderSide(color: hairline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
          size: 22,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => base.textTheme.labelSmall?.copyWith(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w600,
        ),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface.withValues(alpha: dark ? .92 : .94),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: hairline, width: 0.7)),
    ),
    dividerTheme: DividerThemeData(color: hairline),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: scheme.surface),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const AttendXLogoMark(size: 36),
      const SizedBox(width: 10),
      Text(
        'AttendX',
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: -0.7,
        ),
      ),
    ],
  );
}

class Panel extends StatelessWidget {
  const Panel({required this.child, this.padding = 20, this.tone, super.key});

  final Widget child;
  final double padding;
  final int? tone;

  @override
  Widget build(BuildContext context) {
    final tint = tone;
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      color: tint == null
          ? null
          : Color.alphaBlend(
              accent(context, tint).$1.withValues(alpha: dark ? .45 : .60),
              colors.surface,
            ),
      child: Padding(padding: EdgeInsets.all(padding), child: child),
    );
  }
}

class PageBody extends StatelessWidget {
  const PageBody({required this.children, this.onRefresh, super.key});

  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 920;
    final gutter = wide ? 32.0 : 16.0;
    final content = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(gutter, 22, gutter, wide ? 36 : 112),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final child in children)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: child,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    return onRefresh == null
        ? content
        : RefreshIndicator(onRefresh: onRefresh!, child: content);
  }
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {this.subtitle, this.action, super.key});

  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 12,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.9,
                  ),
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle!,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          ?action,
        ],
      ),
    ],
  );
}

class WorkspaceShortcut extends StatelessWidget {
  const WorkspaceShortcut(
    this.label,
    this.icon,
    this.onTap, {
    this.tone = 0,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final int tone;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = accent(context, tone);
    return FilledButton.tonalIcon(
      onPressed: onTap,
      icon: Icon(icon, size: 19),
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: background,
        foregroundColor: foreground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
          side: BorderSide(color: foreground.withValues(alpha: .16), width: .8),
        ),
      ),
    );
  }
}

class ToneBanner extends StatelessWidget {
  const ToneBanner({
    required this.icon,
    required this.title,
    required this.message,
    this.tone = 0,
    super.key,
  });

  final IconData icon;
  final String title;
  final String message;
  final int tone;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = accent(context, tone);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: foreground.withValues(alpha: .20),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 24, color: foreground),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(message, style: TextStyle(color: foreground)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyMessage extends StatelessWidget {
  const EmptyMessage(
    this.message, {
    this.icon = Icons.event_available_outlined,
    super.key,
  });

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Panel(
    child: Row(
      children: [
        AccentIcon(icon, tone: 0, size: 40),
        const SizedBox(width: 12),
        Expanded(child: Text(message)),
      ],
    ),
  );
}

class StatusTag extends StatelessWidget {
  const StatusTag(this.status, {super.key});

  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (background, foreground) = switch (status) {
      'present' || 'approved' || 'conducted' || 'active' => accent(context, 1),
      'absent' || 'rejected' || 'cancelled' => accent(context, 2),
      'holiday' || 'exam break' || 'pending' => accent(context, 3),
      _ => (colors.surfaceContainer, colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: foreground.withValues(alpha: .22),
          width: 0.7,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Text(
          db.titleCase(status),
          style: TextStyle(
            color: foreground,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class AsyncContent<T> extends StatelessWidget {
  const AsyncContent({
    required this.future,
    required this.builder,
    required this.retry,
    this.loadingScene = LoadingScene.overview,
    super.key,
  });

  final Future<T> future;
  final Widget Function(T) builder;
  final VoidCallback retry;
  final LoadingScene loadingScene;

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting &&
          !snapshot.hasData) {
        return AttendxLoading(loadingScene);
      }
      if (snapshot.hasError) {
        return Material(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    db.userError(snapshot.error!),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: retry,
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      final page = builder(snapshot.data as T);
      return loadingScene.isLaunch ? page : MotionEntrance(child: page);
    },
  );
}

void toast(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(message)));

Future<bool> confirm(
  BuildContext context,
  String title,
  String explanation,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(explanation),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class AdaptiveTiles extends StatelessWidget {
  const AdaptiveTiles({required this.children, this.minimum = 260, super.key});

  final List<Widget> children;
  final double minimum;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cols = (constraints.maxWidth / minimum).floor().clamp(1, 4);
      final width = (constraints.maxWidth - (cols - 1) * 12) / cols;
      return Wrap(
        runSpacing: 12,
        spacing: 12,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class Metric extends StatelessWidget {
  const Metric(
    this.label,
    this.value,
    this.icon, {
    this.tone = 0,
    this.horizontal = false,
    super.key,
  });

  final String label;
  final String value;
  final IconData icon;
  final int tone;
  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (background, foreground) = accent(context, tone);
    final badge = DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: foreground.withValues(alpha: .16),
          width: 0.7,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(icon, size: 19, color: foreground),
      ),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: horizontal || value.length > 9 ? 18 : 26,
            fontWeight: FontWeight.w800,
            color: colors.onSurface,
            letterSpacing: -0.5,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: foreground,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: dark ? .85 : .75),
          width: 0.8,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: horizontal
            ? Row(
                children: [
                  badge,
                  const SizedBox(width: 12),
                  Expanded(child: details),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [badge, const SizedBox(height: 11), details],
              ),
      ),
    );
  }
}
