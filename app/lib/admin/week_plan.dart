import '../core/data.dart' as db;

List<DateTime> changeWeeks(DateTime today, DateTime start, DateTime end) {
  final days = <DateTime>[];
  for (
    var d = start;
    !d.isAfter(end);
    d = DateTime(d.year, d.month, d.day + 1)
  ) {
    if (d.isAfter(today) && (d.weekday == 1 || d == start)) days.add(d);
  }
  return days;
}

class PlanLine {
  PlanLine(this.original, this.next);
  final db.Row? original;
  db.Row? next;
  bool changed = false;
  db.Row get patch => {
    if (original != null)
      for (final key in ['id', 'updated_at', 'ends_on']) key: original![key],
    'next': next,
  };
  void reset() {
    next = db.record(original!['payload']);
    changed = false;
  }
}

List<PlanLine> copyPlan(
  List<db.Row> slots,
  DateTime week,
  DateTime end,
  List branches,
  List groups,
) {
  final lines = <PlanLine>[];
  for (final s in slots) {
    final first = DateTime.parse(s['starts_on']);
    final date = week.add(
      Duration(days: (first.weekday - week.weekday + 7) % 7),
    );
    if (s['active'] != true ||
        date.isBefore(first) ||
        date.isAfter(end) ||
        date.weekday < week.weekday ||
        (s['ends_on'] != null && date.isAfter(DateTime.parse(s['ends_on'])))) {
      continue;
    }
    final p = db.record(s['payload']);
    final b = p['branches'] as List? ?? [];
    final g = p['lab_groups'] as List? ?? [];
    if (branches.isNotEmpty && !branches.any(b.contains)) continue;
    if (groups.isNotEmpty && g.isNotEmpty && !groups.any(g.contains)) continue;
    lines.add(
      PlanLine(
        {
          ...s,
          'payload': {...p, 'starts_on': db.dayKey(date)},
        },
        {...p, 'starts_on': db.dayKey(date)},
      ),
    );
  }
  lines.sort(
    (a, b) => "${a.next!['starts_on']}${a.next!['start_time']}".compareTo(
      "${b.next!['starts_on']}${b.next!['start_time']}",
    ),
  );
  return lines;
}
