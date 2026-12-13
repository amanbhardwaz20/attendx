// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:attendx/student/semester_recap.dart';

void main() {
  final entry = {
    'semesters': {'id': 'term1', 'title': 'Semester 1 · 2026–27'},
    'report': {
      'attended': 9,
      'total': 10,
      'days': 5,
      'subjects': [
        {'name': 'Applied Mathematics', 'attended': 9, 'total': 10},
      ],
      'weeks': [
        {'week': '2026-12-07', 'attended': 9, 'total': 10},
      ],
    },
  };

  testWidgets('semester recap navigates slides and replays on a phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SemesterRecap(entries: [entry], onRefresh: () async {}),
        ),
      ),
    );
    expect(find.text('Your semester at a glance'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Showing up'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Your strongest subject'), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Your busiest attendance week'), findsOneWidget);
    await tester.tap(find.text('Replay'));
    await tester.pumpAndSettle();
    expect(find.text('Your semester at a glance'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
