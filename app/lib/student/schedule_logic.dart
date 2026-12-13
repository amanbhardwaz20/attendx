import '../core/attendance_math.dart';
import '../core/data.dart' as db;

({db.Row row, bool underway})? currentOrNextClass(
  List<db.Row> classes,
  DateTime now,
) {
  final eligible =
      classes.where((row) {
        final ends = DateTime.tryParse(db.value(row, 'ends_at'));
        return ends != null &&
            ends.isAfter(now) &&
            row['state'] != 'cancelled' &&
            row['attendance_credited'] != true &&
            row['exam_excluded'] != true &&
            !['cancelled', 'holiday'].contains(row['attendance_status']);
      }).toList()..sort(
        (a, b) => DateTime.parse(
          db.value(a, 'starts_at'),
        ).compareTo(DateTime.parse(db.value(b, 'starts_at'))),
      );
  if (eligible.isEmpty) return null;
  final first = eligible.first;
  return (
    row: first,
    underway: !DateTime.parse(db.value(first, 'starts_at')).isAfter(now),
  );
}

AttendanceCount beforeClassProjection(AttendanceCount current, db.Row session) {
  if (session['counted'] != true || current.total == 0) return current;
  final recordedPresent = session['attendance_status'] == 'present';
  final attended = current.attended - (recordedPresent ? 1 : 0);
  final total = current.total - 1;
  if (attended < 0 || attended > total) return current;
  return AttendanceCount(attended, total);
}
