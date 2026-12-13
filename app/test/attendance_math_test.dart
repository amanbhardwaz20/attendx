import 'package:attendx/core/attendance_math.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('V21 shows the exact threshold without a five point buffer', () {
    for (final percent in [76, 80, 81, 100]) {
      expect(AttendanceCount(percent, 100).standing(7500), 'Safe');
    }
    expect(const AttendanceCount(74, 100).standing(7500), 'Below minimum');
    expect(const AttendanceCount(4, 5).standing(8000), 'At minimum');
  });
  test('exact cutoff, safe misses and next-session projections', () {
    const minimum = 7500;
    const tally = AttendanceCount(15, 18);
    expect(tally.percentage, closeTo(83.3333, .0001));
    expect(tally.safeMisses(minimum), 2);
    expect(tally.projected(true), closeTo(84.2105, .0001));
    expect(tally.projected(false), closeTo(78.9474, .0001));
    expect(const AttendanceCount(1, 1).standing(minimum), 'Safe');
    expect(const AttendanceCount(1, 1).safeMisses(minimum), 0);
    expect(const AttendanceCount(13, 15).standing(minimum), 'Safe');
    expect(const AttendanceCount(3, 4).safeMisses(minimum), 0);
    expect(const AttendanceCount(3, 4).standing(minimum), 'At minimum');
  });

  test('minimum future attendance and a 100 percent target', () {
    expect(const AttendanceCount(7, 10).safeMisses(7500), isNull);
    expect(const AttendanceCount(7, 10).recovery(7500), 2);
    expect(const AttendanceCount(3, 5).recovery(8000), 5);
    expect(const AttendanceCount(3, 4).recovery(10000), isNull);
    expect(const AttendanceCount(4, 4).recovery(10000), 0);
  });

  test('empty or invalid denominator and configured basis points', () {
    const empty = AttendanceCount(0, 0);
    expect(empty.percentage, isNull);
    expect(empty.safeMisses(7500), isNull);
    expect(empty.recovery(7500), 0);
    expect(empty.projected(true), 100);
    expect(empty.projected(false), 0);
    expect(() => empty.recovery(10001), throwsRangeError);
    expect(const AttendanceCount(1, 3).safeMisses(3333), 0);
    expect(const AttendanceCount(1, 3).recovery(3334), 1);
  });

  test('safe absence and recovery are exact for many valid input pairs', () {
    for (final target in [1, 2500, 6667, 7500, 8000, 9999, 10000]) {
      for (var total = 1; total < 25; total++) {
        for (var attended = 0; attended <= total; attended++) {
          final tally = AttendanceCount(attended, total);
          final misses = tally.safeMisses(target);
          final recovery = tally.recovery(target);
          if (misses != null) {
            expect(attended * 10000 >= (total + misses) * target, isTrue);
            expect(attended * 10000 < (total + misses + 1) * target, isTrue);
            expect(recovery, 0);
          } else if (recovery != null) {
            expect(
              (attended + recovery) * 10000 >= (total + recovery) * target,
              isTrue,
            );
            expect(
              (attended + recovery - 1) * 10000 <
                  (total + recovery - 1) * target,
              isTrue,
            );
          } else {
            expect(target, 10000);
          }
        }
      }
    }
  });

  test(
    'lab aggregation respects unequal counts, weights and empty components',
    () {
      const components = [
        LabComponentCount(AttendanceCount(2, 2), 3),
        LabComponentCount(AttendanceCount(2, 8), 1),
        LabComponentCount(AttendanceCount(0, 0), 40),
      ];
      expect(labPercentage(components, 'by_session'), 40);
      expect(labPercentage(components, 'equal_components'), 62.5);
      expect(labPercentage(components, 'weighted_components'), 81.25);
      expect(labPercentage([components.last], 'by_session'), isNull);
    },
  );
}
