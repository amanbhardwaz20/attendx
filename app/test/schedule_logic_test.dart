import 'package:attendx/core/attendance_math.dart';
import 'package:attendx/student/schedule_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 10, 12);
  Map<String, dynamic> period(String status, int start, int end) => {
    'attendance_status': status,
    'starts_at': DateTime.utc(2026, 12, 10, start).toIso8601String(),
    'ends_at': DateTime.utc(2026, 12, 10, end).toIso8601String(),
  };

  test('a class marked present in advance still appears as upcoming', () {
    final marked = period('present', 14, 15);
    final classes = [
      period('pending', 16, 17),
      marked,
      period('cancelled', 13, 14),
    ];
    expect(currentOrNextClass(classes, now)?.row, marked);
    expect(currentOrNextClass(classes, now)?.underway, false);
  });

  test('an ongoing class takes priority over a future class', () {
    final ongoing = period('absent', 11, 13);
    expect(
      currentOrNextClass([period('present', 14, 15), ongoing], now)?.underway,
      true,
    );
    expect(
      currentOrNextClass([
        period('present', 9, 10),
        period('holiday', 14, 15),
      ], now),
      isNull,
    );
  });

  test('a class paused for exams is excluded from the next-class card', () {
    final paused = {...period('pending', 14, 15), 'exam_excluded': true};
    final allowed = period('pending', 16, 17);
    expect(currentOrNextClass([paused, allowed], now)?.row, allowed);
  });

  test(
    'projections replace an already-counted mark instead of adding another',
    () {
      const current = AttendanceCount(3, 4);
      final counted = beforeClassProjection(current, {
        'counted': true,
        'attendance_status': 'present',
      });
      expect(counted.projected(true), 75);
      expect(counted.projected(false), 50);
      final pending = beforeClassProjection(current, {'counted': false});
      expect(pending.projected(true), 80);
      expect(pending.projected(false), 60);
    },
  );
}
