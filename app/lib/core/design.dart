// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'data.dart' as db;
import 'visuals.dart';
export 'visuals.dart';

const brand = Color(0xff5941a5);

ThemeData attendxTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: brand,
    brightness: brightness,
    primary: dark ? const Color(0xffd3c4ff) : const Color(0xff5437a4),
    onPrimary: dark ? midnight : Colors.white,
    surface: dark ? const Color(0xff24283a) : const Color(0xfffffdff),
    surfaceContainerLowest: dark ? const Color(0xff1b1f2e) : Colors.white,
    surfaceContainerLow: dark
        ? const Color(0xff2b3044)
        : const Color(0xfff4effb),
    surfaceContainer: dark ? const Color(0xff333951) : const Color(0xffeae4f2),
    primaryContainer: dark ? const Color(0xff473d70) : const Color(0xffebdfff),
    onPrimaryContainer: dark ? lilac : plum,
  );
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Inter',
    colorScheme: scheme,
    scaffoldBackgroundColor: dark
        ? const Color(0xff171a29)
        : const Color(0xfff6f4fa),
  );
  final outline = scheme.outlineVariant.withValues(alpha: .75);
  OutlineInputBorder fieldBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(15),
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        letterSpacing: -1.15,
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.4),
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: outline),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      border: fieldBorder(outline),
      enabledBorder: fieldBorder(outline),
      focusedBorder: fieldBorder(scheme.primary, 1.6),
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primaryContainer,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => base.textTheme.labelSmall?.copyWith(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w800
              : FontWeight.w600,
        ),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      shape: Border(bottom: BorderSide(color: outline)),
    ),
    dividerTheme: DividerThemeData(color: outline),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: scheme.surface),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
    ),
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 39,
        height: 39,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xffffbf65), Color(0xffffdbaa)],
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
          ),
          borderRadius: BorderRadius.circular(13),
        ),
        child: const Icon(Icons.bolt_rounded, color: midnight, size: 24),
      ),
      const SizedBox(width: 10),
      Text(
        'AttendX',
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w900,
          letterSpacing: -0.8,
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
    return Card(
      color: tint == null
          ? null
          : Color.alphaBlend(
              accent(context, tint).$1.withValues(alpha: .65),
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
    final gutter = MediaQuery.sizeOf(context).width >= 920 ? 32.0 : 16.0;
    final content = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 36),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1200),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final child in children)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 15),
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
                    letterSpacing: -1,
                  ),
                ),
              ),
              if (subtitle != null)
                Text(subtitle!, style: Theme.of(context).textTheme.bodyMedium),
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
      icon: Icon(icon),
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: background,
        foregroundColor: foreground,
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
        borderRadius: BorderRadius.circular(19),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 25, color: foreground),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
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
        CircleAvatar(
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
          child: Icon(icon, size: 20),
        ),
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
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(30),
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
    final (background, foreground) = accent(context, tone);
    final mark = DecoratedBox(
      decoration: BoxDecoration(
        color: foreground.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Icon(icon, size: 20, color: foreground),
      ),
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: horizontal || value.length > 9 ? 18 : 27,
            fontWeight: FontWeight.w800,
            color: foreground,
            letterSpacing: -.55,
          ),
        ),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(color: foreground)),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(19),
      ),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: horizontal
            ? Row(
                children: [
                  mark,
                  const SizedBox(width: 12),
                  Expanded(child: details),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [mark, const SizedBox(height: 9), details],
              ),
      ),
    );
  }
}
