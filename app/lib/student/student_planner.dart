// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../core/data.dart' as db;
import '../core/design.dart';

class StudentPlanner {
  const StudentPlanner(this.repo);
  final db.AttendxRepository repo;

  Future<db.Row> workspaceOverview(int semesterNo, DateTime today) async =>
      db.record(
        await repo.call('student_workspace_overview', {
          'p_semester_no': semesterNo,
          'p_today': db.dayKey(today),
        }),
      );

  Future<void> setSemester({
    required int semesterNo,
    required String title,
    required DateTime startsOn,
    DateTime? endsOn,
  }) => repo.call('student_set_semester', {
    'data': {
      'semester_no': semesterNo,
      'title': title.trim(),
      'starts_on': db.dayKey(startsOn),
      if (endsOn != null) 'ends_on': db.dayKey(endsOn),
    },
  });

  Future<void> saveSubject({
    String? id,
    required int semesterNo,
    required String name,
    required String code,
    required String teachingKind,
  }) => repo.call('student_save_subject', {
    'data': {
      if (id != null && id.isNotEmpty) 'id': id,
      'semester_no': semesterNo,
      'name': name.trim(),
      'code': code.trim().toUpperCase(),
      'teaching_kind': teachingKind,
      'active': true,
    },
  });

  Future<void> removeSubject(String subjectId) =>
      repo.call('student_remove_subject', {'subject_key': subjectId});

  Future<void> saveWeeklySlot({
    String? id,
    required int semesterNo,
    required String subjectId,
    required int weekday,
    required String kind,
    required String startTime,
    required String endTime,
    required String location,
    required String teacher,
    required DateTime startsOn,
    DateTime? endsOn,
  }) => repo.call('student_save_weekly_slot', {
    'data': {
      if (id != null && id.isNotEmpty) 'id': id,
      'semester_no': semesterNo,
      'student_subject_id': subjectId,
      'weekday': weekday,
      'kind': kind,
      'start_time': startTime,
      'end_time': endTime,
      'location': location.trim(),
      'teacher': teacher.trim(),
      'starts_on': db.dayKey(startsOn),
      if (endsOn != null) 'ends_on': db.dayKey(endsOn),
      'active': true,
    },
  });

  Future<void> deleteWeeklySlot(String slotId) =>
      repo.call('student_delete_weekly_slot', {'slot_key': slotId});

  Future<void> saveSession({
    String? id,
    required int semesterNo,
    required String subjectId,
    required DateTime localDate,
    required String kind,
    required String startTime,
    required String endTime,
    required String location,
    required String teacher,
  }) => repo.call('student_save_session', {
    'data': {
      if (id != null && id.isNotEmpty) 'id': id,
      'semester_no': semesterNo,
      'student_subject_id': subjectId,
      'local_date': db.dayKey(localDate),
      'kind': kind,
      'start_time': startTime,
      'end_time': endTime,
      'location': location.trim(),
      'teacher': teacher.trim(),
    },
  });

  Future<void> cancelSession(
    String sessionId, {
    required bool cancel,
    String? reason,
  }) => repo.call('student_cancel_session', {
    'session_key': sessionId,
    'cancel_flag': cancel,
    if (reason != null && reason.trim().isNotEmpty) 'reason_text': reason.trim(),
  });

  Future<void> markPersonalAttendance(String sessionId, String status) =>
      repo.call('student_mark_personal_attendance', {
        'session_key': sessionId,
        'new_status': status,
      });

  Future<void> saveEvent({
    String? id,
    required int semesterNo,
    required String title,
    required DateTime eventDate,
    required String kind,
    required String description,
  }) => repo.call('student_save_event', {
    'data': {
      if (id != null && id.isNotEmpty) 'id': id,
      'semester_no': semesterNo,
      'title': title.trim(),
      'event_date': db.dayKey(eventDate),
      'kind': kind,
      'description': description.trim(),
    },
  });

  Future<void> removeEvent(String eventId) =>
      repo.call('student_remove_event', {'event_key': eventId});

  Future<void> saveExamPeriod({
    String? id,
    required int semesterNo,
    required String title,
    required String examKind,
    required DateTime startsOn,
    required DateTime endsOn,
    required String details,
  }) => repo.call('student_save_exam_period', {
    'data': {
      if (id != null && id.isNotEmpty) 'id': id,
      'semester_no': semesterNo,
      'title': title.trim(),
      'exam_kind': examKind,
      'starts_on': db.dayKey(startsOn),
      'ends_on': db.dayKey(endsOn),
      'details': details.trim(),
    },
  });

  Future<void> deleteExamPeriod(String periodId) =>
      repo.call('student_delete_exam_period', {'period_key': periodId});

  Future<void> saveExamPaper({
    String? id,
    required String periodId,
    required String subjectCode,
    required String subjectName,
    required DateTime examDate,
    String? startsAt,
    String? endsAt,
    String? location,
  }) => repo.call('student_save_exam_paper', {
    'data': {
      if (id != null && id.isNotEmpty) 'id': id,
      'period_id': periodId,
      'subject_code': subjectCode.trim().toUpperCase(),
      'subject_name': subjectName.trim(),
      'exam_date': db.dayKey(examDate),
      if (startsAt != null && startsAt.isNotEmpty) 'starts_at': startsAt,
      if (endsAt != null && endsAt.isNotEmpty) 'ends_at': endsAt,
      if (location != null && location.trim().isNotEmpty)
        'location': location.trim(),
    },
  });

  Future<void> deleteExamPaper(String paperId) =>
      repo.call('student_delete_exam_paper', {'paper_key': paperId});
}

class AdminFinalBadge extends StatelessWidget {
  const AdminFinalBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = accent(context, 4);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: .28)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 12, color: fg),
            const SizedBox(width: 4),
            Text(
              'Admin · Final',
              style: TextStyle(
                color: fg,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SemesterSelectorPanel extends StatelessWidget {
  const SemesterSelectorPanel({
    required this.semesterNo,
    required this.semesterInfo,
    required this.offline,
    this.onSelect,
    required this.onConfigure,
    super.key,
  });

  final int semesterNo;
  final db.Row semesterInfo;
  final bool offline;
  final ValueChanged<int>? onSelect;
  final VoidCallback onConfigure;

  @override
  Widget build(BuildContext context) {
    final startsOn = db.value(semesterInfo, 'starts_on');
    final effEnd = db.value(semesterInfo, 'effective_end_on');
    final endSemExam = db.value(semesterInfo, 'end_sem_first_exam');
    final locked = semesterInfo['locked'] == true;
    final statusLine = endSemExam.isNotEmpty
        ? 'Last class day: ${db.displayDay(effEnd)} (1 day before End-Sem exam)'
        : effEnd.isNotEmpty
        ? '${db.displayDay(startsOn)} – ${db.displayDay(effEnd)}'
        : startsOn.isNotEmpty
        ? 'Started ${db.displayDay(startsOn)} · End date auto-set by End-Sem exam'
        : 'Attendance resets per semester · Set start date anytime';

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AccentIcon(Icons.school_outlined, tone: 0, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          db.value(semesterInfo, 'title', 'Semester $semesterNo'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        if (locked) const AdminFinalBadge(),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusLine,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (!locked && !offline)
                IconButton(
                  tooltip: 'Configure semester dates',
                  onPressed: onConfigure,
                  icon: const Icon(Icons.edit_calendar_outlined),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Active semester (1–8) · Change semester in Profile',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

Future<bool> showConfigureSemesterDialog(
  BuildContext context,
  StudentPlanner planner,
  int semesterNo,
  db.Row currentInfo,
) async {
  final title = TextEditingController(
    text: db.value(currentInfo, 'title', 'Semester $semesterNo'),
  );
  DateTime startsOn =
      DateTime.tryParse(db.value(currentInfo, 'starts_on')) ?? DateTime.now();
  DateTime? endsOn = DateTime.tryParse(db.value(currentInfo, 'ends_on'));
  bool saving = false;
  String? error;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Configure Semester $semesterNo'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: title,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Semester title'),
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Start date'),
                subtitle: Text(db.displayDay(db.dayKey(startsOn))),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: startsOn,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) setState(() => startsOn = picked);
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('End date (optional)'),
                subtitle: Text(
                  endsOn == null
                      ? 'Unknown · Auto-ends 1 day before End-Sem exam'
                      : db.displayDay(db.dayKey(endsOn!)),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (endsOn != null)
                      IconButton(
                        tooltip: 'Clear end date',
                        onPressed: () => setState(() => endsOn = null),
                        icon: const Icon(Icons.clear),
                      ),
                    const Icon(Icons.event_outlined),
                  ],
                ),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: endsOn ?? startsOn.add(const Duration(days: 120)),
                    firstDate: startsOn,
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) setState(() => endsOn = picked);
                },
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.setSemester(
                        semesterNo: semesterNo,
                        title: title.text.trim().isEmpty
                            ? 'Semester $semesterNo'
                            : title.text.trim(),
                        startsOn: startsOn,
                        endsOn: endsOn,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : 'Save semester'),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  return ok ?? false;
}

Future<bool> showStudentSubjectDialog(
  BuildContext context,
  StudentPlanner planner,
  int semesterNo, {
  db.Row? existing,
}) async {
  final name = TextEditingController(text: db.value(existing ?? {}, 'name'));
  final code = TextEditingController(text: db.value(existing ?? {}, 'code'));
  var kind = db.value(existing ?? {}, 'teaching_kind', 'lecture');
  if (!['lecture', 'lab', 'tutorial'].contains(kind)) kind = 'lecture';
  bool saving = false;
  String? error;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(existing == null ? 'Add subject' : 'Edit subject'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: name,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Subject name'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: code,
                maxLength: 30,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Subject code',
                  hintText: 'e.g., CS401',
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const [
                  DropdownMenuItem(value: 'lecture', child: Text('Lecture')),
                  DropdownMenuItem(value: 'lab', child: Text('Lab')),
                  DropdownMenuItem(value: 'tutorial', child: Text('Tutorial')),
                ],
                onChanged: (v) => setState(() => kind = v ?? 'lecture'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (name.text.trim().isEmpty || code.text.trim().isEmpty) {
                      setState(() => error = 'Enter subject name and code.');
                      return;
                    }
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.saveSubject(
                        id: existing?['id'] as String?,
                        semesterNo: semesterNo,
                        name: name.text,
                        code: code.text,
                        teachingKind: kind,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    ),
  );
  name.dispose();
  code.dispose();
  return ok ?? false;
}

Future<bool> showWeeklySlotDialog(
  BuildContext context,
  StudentPlanner planner,
  int semesterNo,
  List<db.Row> studentSubjects,
  DateTime today,
) async {
  if (studentSubjects.isEmpty) {
    toast(context, 'Add a personal subject first on the Subjects tab.');
    return false;
  }
  var subjectId = db.value(studentSubjects.first, 'id');
  var weekday = today.weekday.clamp(1, 6);
  var kind = db.value(studentSubjects.first, 'teaching_kind', 'lecture');
  if (!['lecture', 'lab', 'tutorial'].contains(kind)) kind = 'lecture';
  TimeOfDay start = const TimeOfDay(hour: 9, minute: 0);
  TimeOfDay end = const TimeOfDay(hour: 10, minute: 0);
  final location = TextEditingController(text: 'Classroom');
  final teacher = TextEditingController();
  DateTime startsOn = today;
  bool saving = false;
  String? error;

  String fmtTod(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  const weekdays = {
    1: 'Monday',
    2: 'Tuesday',
    3: 'Wednesday',
    4: 'Thursday',
    5: 'Friday',
    6: 'Saturday',
  };

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Add weekly class · Sem $semesterNo'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: subjectId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Subject'),
                items: [
                  for (final sub in studentSubjects)
                    DropdownMenuItem(
                      value: db.value(sub, 'id'),
                      child: Text(
                        '${db.value(sub, 'code')} · ${db.value(sub, 'name')}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  final sub = studentSubjects.firstWhere(
                    (s) => db.value(s, 'id') == v,
                    orElse: () => studentSubjects.first,
                  );
                  setState(() {
                    subjectId = v;
                    final k = db.value(sub, 'teaching_kind', 'lecture');
                    if (['lecture', 'lab', 'tutorial'].contains(k)) kind = k;
                  });
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                initialValue: weekday,
                decoration: const InputDecoration(
                  labelText: 'Day of week (Mon–Sat; Sundays are holidays)',
                ),
                items: [
                  for (final entry in weekdays.entries)
                    DropdownMenuItem(value: entry.key, child: Text(entry.value)),
                ],
                onChanged: (v) => setState(() => weekday = v ?? 1),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: 'Class type'),
                items: const [
                  DropdownMenuItem(value: 'lecture', child: Text('Lecture')),
                  DropdownMenuItem(value: 'lab', child: Text('Lab')),
                  DropdownMenuItem(value: 'tutorial', child: Text('Tutorial')),
                ],
                onChanged: (v) => setState(() => kind = v ?? 'lecture'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: start,
                        );
                        if (t != null) setState(() => start = t);
                      },
                      child: Text('Start: ${fmtTod(start)}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: end,
                        );
                        if (t != null) setState(() => end = t);
                      },
                      child: Text('End: ${fmtTod(end)}'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Starts from date'),
                subtitle: Text(db.displayDay(db.dayKey(startsOn))),
                trailing: const Icon(Icons.date_range_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: startsOn,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) setState(() => startsOn = picked);
                },
              ),
              TextField(
                controller: location,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Room / location'),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: teacher,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Faculty (optional)'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.saveWeeklySlot(
                        semesterNo: semesterNo,
                        subjectId: subjectId,
                        weekday: weekday,
                        kind: kind,
                        startTime: fmtTod(start),
                        endTime: fmtTod(end),
                        location: location.text.trim().isEmpty
                            ? 'Classroom'
                            : location.text.trim(),
                        teacher: teacher.text,
                        startsOn: startsOn,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : 'Save weekly slot'),
          ),
        ],
      ),
    ),
  );
  location.dispose();
  teacher.dispose();
  return ok ?? false;
}

Future<bool> showSingleClassDialog(
  BuildContext context,
  StudentPlanner planner,
  int semesterNo,
  List<db.Row> studentSubjects,
  DateTime initialDate,
) async {
  if (studentSubjects.isEmpty) {
    toast(context, 'Add a personal subject first on the Subjects tab.');
    return false;
  }
  var subjectId = db.value(studentSubjects.first, 'id');
  var kind = db.value(studentSubjects.first, 'teaching_kind', 'lecture');
  if (!['lecture', 'lab', 'tutorial'].contains(kind)) kind = 'lecture';
  DateTime localDate = initialDate;
  TimeOfDay start = const TimeOfDay(hour: 10, minute: 0);
  TimeOfDay end = const TimeOfDay(hour: 11, minute: 0);
  final location = TextEditingController(text: 'Classroom');
  final teacher = TextEditingController();
  bool saving = false;
  String? error;

  String fmtTod(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Add class · Sem $semesterNo'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: subjectId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Subject'),
                items: [
                  for (final sub in studentSubjects)
                    DropdownMenuItem(
                      value: db.value(sub, 'id'),
                      child: Text(
                        '${db.value(sub, 'code')} · ${db.value(sub, 'name')}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  final sub = studentSubjects.firstWhere(
                    (s) => db.value(s, 'id') == v,
                    orElse: () => studentSubjects.first,
                  );
                  setState(() {
                    subjectId = v;
                    final k = db.value(sub, 'teaching_kind', 'lecture');
                    if (['lecture', 'lab', 'tutorial'].contains(k)) kind = k;
                  });
                },
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Class date'),
                subtitle: Text(db.displayDay(db.dayKey(localDate))),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: localDate,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) setState(() => localDate = picked);
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const [
                  DropdownMenuItem(value: 'lecture', child: Text('Lecture')),
                  DropdownMenuItem(value: 'lab', child: Text('Lab')),
                  DropdownMenuItem(value: 'tutorial', child: Text('Tutorial')),
                ],
                onChanged: (v) => setState(() => kind = v ?? 'lecture'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: start,
                        );
                        if (t != null) setState(() => start = t);
                      },
                      child: Text('Start: ${fmtTod(start)}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: end,
                        );
                        if (t != null) setState(() => end = t);
                      },
                      child: Text('End: ${fmtTod(end)}'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: location,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Room / location'),
              ),
              TextField(
                controller: teacher,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Faculty (optional)'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.saveSession(
                        semesterNo: semesterNo,
                        subjectId: subjectId,
                        localDate: localDate,
                        kind: kind,
                        startTime: fmtTod(start),
                        endTime: fmtTod(end),
                        location: location.text.trim().isEmpty
                            ? 'Classroom'
                            : location.text.trim(),
                        teacher: teacher.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : 'Add class'),
          ),
        ],
      ),
    ),
  );
  location.dispose();
  teacher.dispose();
  return ok ?? false;
}

Future<bool> showStudentEventDialog(
  BuildContext context,
  StudentPlanner planner,
  int semesterNo,
  DateTime initialDate,
) async {
  final title = TextEditingController();
  final desc = TextEditingController();
  DateTime date = initialDate;
  String kind = 'holiday';
  bool saving = false;
  String? error;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(kind == 'holiday' ? 'Mark holiday' : 'Add campus event'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Sundays and scheduled holidays are excluded automatically. Mark any date as a holiday here.',
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: kind,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const [
                  DropdownMenuItem(value: 'holiday', child: Text('Holiday (non-class day)')),
                  DropdownMenuItem(value: 'event', child: Text('Campus event (non-class day)')),
                ],
                onChanged: (v) => setState(() => kind = v ?? 'holiday'),
              ),
              if (kind != 'holiday')
                TextField(
                  controller: title,
                  maxLength: 120,
                  decoration: const InputDecoration(
                    labelText: 'Event title',
                    hintText: 'e.g., Annual Tech Fest / Sports Day',
                  ),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Date'),
                subtitle: Text(db.displayDay(db.dayKey(date))),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: date,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) setState(() => date = picked);
                },
              ),
              if (kind != 'holiday')
                TextField(
                  controller: desc,
                  maxLength: 300,
                  decoration: const InputDecoration(labelText: 'Notes (optional)'),
                ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (kind != 'holiday' && title.text.trim().length < 2) {
                      setState(() => error = 'Enter an event title.');
                      return;
                    }
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.saveEvent(
                        semesterNo: semesterNo,
                        title: kind == 'holiday' ? 'Holiday' : title.text,
                        eventDate: date,
                        kind: kind,
                        description: kind == 'holiday' ? '' : desc.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : (kind == 'holiday' ? 'Mark holiday' : 'Save event')),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  desc.dispose();
  return ok ?? false;
}

Future<bool> showStudentExamPeriodDialog(
  BuildContext context,
  StudentPlanner planner,
  int semesterNo,
  DateTime today,
) async {
  final title = TextEditingController(text: 'End-Sem Exam');
  final details = TextEditingController();
  String examKind = 'end_sem';
  DateTime startsOn = today.add(const Duration(days: 7));
  DateTime endsOn = today.add(const Duration(days: 17));
  bool saving = false;
  String? error;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Add exam schedule · Sem $semesterNo'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Exam days are never counted in attendance. Setting an End-Sem Exam automatically sets 1 day before its first paper/date as the last teaching day of the semester.',
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: examKind,
                decoration: const InputDecoration(labelText: 'Exam type'),
                items: const [
                  DropdownMenuItem(value: 'end_sem', child: Text('End-Sem Exam (sets last semester day)')),
                  DropdownMenuItem(value: 'mid_sem', child: Text('Mid-Sem / Internal Exam')),
                  DropdownMenuItem(value: 'other', child: Text('Other Exam / Viva')),
                ],
                onChanged: (v) {
                  setState(() {
                    examKind = v ?? 'other';
                    if (examKind == 'mid_sem' && title.text == 'End-Sem Exam') {
                      title.text = 'Mid-Sem Exam';
                    } else if (examKind == 'end_sem' &&
                        title.text == 'Mid-Sem Exam') {
                      title.text = 'End-Sem Exam';
                    }
                  });
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: title,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Exam title'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('First exam date'),
                subtitle: Text(db.displayDay(db.dayKey(startsOn))),
                trailing: const Icon(Icons.date_range_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: startsOn,
                    firstDate: DateTime(2024),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) {
                    setState(() {
                      startsOn = picked;
                      if (endsOn.isBefore(startsOn)) endsOn = startsOn;
                    });
                  }
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Last exam date'),
                subtitle: Text(db.displayDay(db.dayKey(endsOn))),
                trailing: const Icon(Icons.event_available_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: endsOn,
                    firstDate: startsOn,
                    lastDate: startsOn.add(const Duration(days: 90)),
                  );
                  if (picked != null) setState(() => endsOn = picked);
                },
              ),
              TextField(
                controller: details,
                maxLength: 500,
                decoration: const InputDecoration(labelText: 'Notes (optional)'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (title.text.trim().length < 2) {
                      setState(() => error = 'Enter an exam title.');
                      return;
                    }
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.saveExamPeriod(
                        semesterNo: semesterNo,
                        title: title.text,
                        examKind: examKind,
                        startsOn: startsOn,
                        endsOn: endsOn,
                        details: details.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : 'Save exam'),
          ),
        ],
      ),
    ),
  );
  title.dispose();
  details.dispose();
  return ok ?? false;
}

Future<bool> showStudentExamPaperDialog(
  BuildContext context,
  StudentPlanner planner,
  db.Row period,
  List<db.Row> subjects,
) async {
  final startsOn = DateTime.parse(db.value(period, 'starts_on'));
  final endsOn = DateTime.parse(db.value(period, 'ends_on'));
  DateTime examDate = startsOn;
  final subjectName = TextEditingController(
    text: subjects.isNotEmpty ? db.value(subjects.first, 'name') : '',
  );
  final subjectCode = TextEditingController(
    text: subjects.isNotEmpty ? db.value(subjects.first, 'code') : '',
  );
  final location = TextEditingController();
  bool saving = false;
  String? error;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('Add paper · ${db.value(period, 'title')}'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: subjectName,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Subject name'),
              ),
              TextField(
                controller: subjectCode,
                maxLength: 30,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Subject code'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Exam date'),
                subtitle: Text(db.displayDay(db.dayKey(examDate))),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: examDate,
                    firstDate: startsOn,
                    lastDate: endsOn,
                  );
                  if (picked != null) setState(() => examDate = picked);
                },
              ),
              TextField(
                controller: location,
                maxLength: 120,
                decoration: const InputDecoration(labelText: 'Hall / room (optional)'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: saving
                ? null
                : () async {
                    if (subjectName.text.trim().isEmpty) {
                      setState(() => error = 'Enter subject name.');
                      return;
                    }
                    setState(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      await planner.saveExamPaper(
                        periodId: db.value(period, 'id'),
                        subjectCode: subjectCode.text,
                        subjectName: subjectName.text,
                        examDate: examDate,
                        location: location.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setState(() {
                        saving = false;
                        error = db.userError(e);
                      });
                    }
                  },
            child: Text(saving ? 'Saving…' : 'Add paper'),
          ),
        ],
      ),
    ),
  );
  subjectName.dispose();
  subjectCode.dispose();
  location.dispose();
  return ok ?? false;
}
