import 'package:attendx/core/design.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('dashboard hero fits compact screens and large text', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2), disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: WorkspaceHero(
              title: 'Admin overview',
              date: 'Saturday, 12 December 2026',
              actionLabel: 'Weekly timetable',
              actionIcon: Icons.view_week_outlined,
              onAction: () => opened = true,
              admin: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Admin overview'), findsOneWidget);
    await tester.ensureVisible(find.text('Weekly timetable'));
    await tester.tap(find.text('Weekly timetable'));
    expect(opened, isTrue);
  });

  testWidgets('redesigned AX BrandMark and Apple theme tokens render cleanly', (
    tester,
  ) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = attendxTheme(brightness);
      expect(
        theme.scaffoldBackgroundColor,
        brightness == Brightness.light
            ? const Color(0xfff2f2f7)
            : const Color(0xff000000),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(
            body: Column(
              children: [
                BrandMark(),
                SizedBox(height: 12),
                Metric('Overall', '84.5%', Icons.verified_outlined, tone: 1),
              ],
            ),
          ),
        ),
      );
      expect(find.text('AttendX'), findsOneWidget);
      expect(find.text('84.5%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
