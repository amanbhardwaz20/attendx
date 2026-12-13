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
}
