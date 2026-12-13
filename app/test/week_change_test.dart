import 'package:attendx/admin/admin.dart';
import 'package:attendx/admin/week_plan.dart';
import 'package:attendx/admin/review_queue.dart';
import 'package:attendx/core/data.dart' as db;
import 'package:attendx/core/design.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

db.Row slot(String date) => {
  'id': 'math',
  'starts_on': date,
  'active': true,
  'updated_at': '2026-12-10T12:00:00Z',
  'payload': {
    'kind': 'lecture',
    'subject_id': 's',
    'start_time': '09:00',
    'end_time': '10:00',
    'branches': ['b'],
    'lab_groups': ['g'],
    'location': 'Room 1',
  },
};

class FakePlans implements db.AttendxRepository {
  final writes = <db.Row>[];
  @override
  Future<dynamic> call(String name, [db.Row? args]) async {
    if (name == 'admin_week_change_status') {
      return writes.isEmpty
          ? {}
          : {
              'id': 'revision',
              'effective': writes.first['boundary'],
              'ended': 1,
              'added': 0,
            };
    }
    writes.add(args!);
    return 'revision';
  }

  @override
  Future<List<db.Row>> list(
    String table, {
    String select = '*',
    String? order,
    bool descending = false,
    bool active = false,
    Map<String, Object> filters = const {},
    int max = 10000,
  }) async => switch (table) {
    'branches' => [
      {'id': 'b', 'name': 'ECE', 'active': true},
    ],
    'lab_groups' => [
      {'id': 'g', 'name': 'LG5', 'active': true},
    ],
    'subjects' => [
      {'id': 's', 'name': 'Maths', 'active': true},
    ],
    'weekly_slots' => [slot('2026-01-05')],
    _ => [],
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Only future weeks, including partial term and last Monday', () {
    expect(
      changeWeeks(
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 30),
        DateTime(2027, 1, 11),
      ).map(db.dayKey),
      ['2026-12-30', '2027-01-04', '2027-01-11'],
    );
    expect(
      changeWeeks(
        DateTime(2027, 1, 4, 2),
        DateTime(2027, 1, 4),
        DateTime(2027, 1, 6),
      ),
      isEmpty,
    );
  });
  test('Copy excludes later, paused, stopped and other group plans', () {
    final a = slot('2026-12-07');
    final x = copyPlan(
      [
        a,
        slot('2027-01-11'),
        {...a, 'active': false},
        {...a, 'ends_on': '2027-01-03'},
        slot('2026-12-08')..['payload']['lab_groups'] = ['x'],
      ],
      DateTime(2027, 1, 4),
      DateTime(2027, 2, 10),
      ['b'],
      ['g'],
    );
    expect(x.single.next!['starts_on'], '2027-01-04');
    x.single.next = null;
    x.single.reset();
    expect(x.single.next!['location'], 'Room 1');
    expect(a['payload']['starts_on'], isNull);
  });
  testWidgets('Phone draft, review, back, publish and undo', (t) async {
    db.CollegeClock.initialize();
    final repo = FakePlans();
    t.view.physicalSize = const Size(360, 760);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    void noop() {}
    await t.pumpWidget(
      MaterialApp(
        theme: attendxTheme(Brightness.light),
        home: Scaffold(
          body: AdminPage(
            repo: repo,
            index: 18,
            settings: const {'timezone': 'Asia/Kolkata'},
            onSettings: noop,
            onQueueChanged: noop,
            openReview: (_) {},
            reviewQueue: const ReviewQueue(),
            queueAvailable: true,
            openWeekly: noop,
            openProfile: noop,
            openWeeklyCombined: noop,
            openExams: noop,
            openSemesters: noop,
            openSemester: (_, i) {},
            semester: {
              'id': 't',
              'title': 'Semester 2',
              'starts_on': db.dayKey(
                DateTime.now().subtract(const Duration(days: 3)),
              ),
              'ends_on': db.dayKey(
                DateTime.now().add(const Duration(days: 100)),
              ),
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String s) async {
      final f = find.text(s).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap('Change timetable from a week');
    await tap('Copy timetable');
    await tap('Edit');
    await tap('Continue');
    await t.enterText(
      find.widgetWithText(TextFormField, 'Room or lab'),
      'Studio 2',
    );
    await tap('Save');
    await tap('Preview changes (1)');
    expect(find.textContaining('Studio 2'), findsOneWidget);
    expect(repo.writes, isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap('Revert');
    expect(find.textContaining('Studio 2'), findsNothing);
    await tap('End from week');
    await tap('Preview changes (1)');
    expect(repo.writes, isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Weekly draft'), findsOneWidget);
    await tap('Preview changes (1)');
    await tap('Publish changes');
    await tap('Publish timetable');
    expect(repo.writes.single['edits'].single['next'], isNull);
    await tap('Undo last change');
    await tap('Restore timetable');
    expect(repo.writes.last['change_id'], 'revision');
    expect(t.takeException(), isNull);
  });
}
