import 'dart:async';
import 'dart:io';

import 'package:attendx/core/data.dart';
import 'package:attendx/core/design.dart';
import 'package:attendx/core/legal_support.dart';
import 'package:attendx/core/offline_cache.dart';
import 'package:attendx/student/student_planner.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeDeleteRepo implements AttendxRepository {
  _FakeDeleteRepo(this.rows);
  final List<Map<String, dynamic>> rows;

  @override
  Future<dynamic> call(String name, [Map<String, dynamic>? args]) async => null;

  @override
  Future<List<Map<String, dynamic>>> list(
    String table, {
    String select = '*',
    String? order,
    bool descending = false,
    bool active = false,
    Map<String, Object> filters = const {},
    int max = 10000,
  }) async => rows;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('offline error detection reports clear message instead of server text', () {
    expect(isOfflineError(const SocketException('Failed host lookup')), isTrue);
    expect(isOfflineError(TimeoutException('timed out')), isTrue);
    expect(
      isOfflineError(
        const FunctionException(status: 0, details: 'ClientException: SocketException'),
      ),
      isTrue,
    );
    expect(
      userError(const SocketException('Network is unreachable')),
      'No internet connection. Check your Wi-Fi or mobile data and try again.',
    );
    expect(
      userError(
        const FunctionException(status: 503, details: 'SocketException: Failed host lookup'),
      ),
      'No internet connection. Check your Wi-Fi or mobile data and try again.',
    );
  });

  test('OfflineCache isolates data by user & semester and clears on sign-out', () async {
    SharedPreferences.setMockInitialValues({});
    await OfflineCache.saveBoot('user-a', {'full_name': 'Aarav'}, {'threshold_bps': 7500});
    await OfflineCache.saveWorkspace('user-a', 4, {'summary': {'total': 10, 'attended': 8}});
    await OfflineCache.saveWorkspace('user-b', 4, {'summary': {'total': 5, 'attended': 5}});

    final boot = await OfflineCache.loadBoot('user-a');
    expect(boot, isNotNull);
    expect(boot!.$1?['full_name'], 'Aarav');

    final wsA = await OfflineCache.loadWorkspace('user-a', 4);
    expect(wsA?.$1['summary']['attended'], 8);

    await OfflineCache.clearUser('user-a');
    expect(await OfflineCache.loadBoot('user-a'), isNull);
    expect(await OfflineCache.loadWorkspace('user-a', 4), isNull);
    expect((await OfflineCache.loadWorkspace('user-b', 4))?.$1['summary']['total'], 5);
  });

  testWidgets('SemesterSelectorPanel shows active semester (Profile-only change), End-Sem rule, and Admin lock', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
        home: Scaffold(
          body: SemesterSelectorPanel(
            semesterNo: 4,
            semesterInfo: const {
              'title': 'Semester 4',
              'starts_on': '2026-12-01',
              'effective_end_on': '2027-04-19',
              'end_sem_first_exam': '2027-04-20',
              'locked': true,
            },
            offline: false,
            onConfigure: () {},
          ),
        ),
      ),
    );
    expect(find.text('Semester 4'), findsOneWidget);
    expect(find.text('Admin · Final'), findsOneWidget);
    expect(find.textContaining('1 day before End-Sem exam'), findsOneWidget);
    expect(find.textContaining('Change semester in Profile'), findsOneWidget);
    expect(find.text('Sem 1'), findsNothing);
    expect(find.text('Sem 10'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Non-institutional legal pages & red 48h Delete Account render cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
        home: const TermsConditionsPage(),
      ),
    );
    expect(find.textContaining('NOT an official college'), findsOneWidget);
    expect(find.textContaining('48 hours'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
        home: DeleteAccountPage(
          key: const ValueKey('empty-delete'),
          repo: _FakeDeleteRepo(const []),
          profile: const {
            'id': 'student-1',
            'role': 'student',
            'full_name': 'Kavya',
            'enrollment': 'V301',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('48-Hour Auto-Approve Grace Period'), findsOneWidget);
    final submitBtn = find.widgetWithText(FilledButton, 'Submit Deletion Request');
    await tester.ensureVisible(submitBtn);
    final btn = tester.widget<FilledButton>(submitBtn);
    final bg = btn.style?.backgroundColor?.resolve({});
    expect(bg, attendxTheme().colorScheme.error);

    // Pending 48-hour deletion renders grace-period countdown and cancel button
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
        home: DeleteAccountPage(
          key: const ValueKey('pending-delete'),
          repo: _FakeDeleteRepo([
            {
              'id': 'req-1',
              'status': 'pending',
              'created_at': DateTime.now().toUtc().toIso8601String(),
              'scheduled_delete_at': DateTime.now()
                  .add(const Duration(hours: 47, minutes: 55))
                  .toUtc()
                  .toIso8601String(),
              'reason': 'Graduated',
            },
          ]),
          profile: const {
            'id': 'student-1',
            'role': 'student',
            'full_name': 'Kavya',
            'enrollment': 'V301',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pending Deletion Request'), findsOneWidget);
    expect(find.textContaining('Auto-deletes in 47h'), findsOneWidget);
    expect(find.text('Keep My Account (Cancel Deletion)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
