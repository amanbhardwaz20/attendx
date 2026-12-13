import 'dart:async';
// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/attendance_math.dart';
import 'schedule_logic.dart';
import 'semester_recap.dart';
import '../core/data.dart' as db;
import '../core/design.dart';
import '../core/export.dart';
import '../core/push.dart';
import '../core/student_password.dart';
import '../admin/forms.dart';

class StudentPage extends StatefulWidget {
  const StudentPage({
    required this.repo,
    required this.index,
    required this.profile,
    required this.settings,
    required this.push,
    required this.open,
    this.semesters = const [],
    this.semester,
    this.showRecap = false,
    this.onSemester,
    super.key,
  });
  final db.AttendxRepository repo;
  final int index;
  final db.Row profile, settings;
  final PushRegistration push;
  final ValueChanged<int> open;
  final List<db.Row> semesters;
  final db.Row? semester;
  final bool showRecap;
  final ValueChanged<db.Row>? onSemester;
  @override
  State<StudentPage> createState() => _StudentPageState();
}

class _StudentPageState extends State<StudentPage> {
  late final clock = db.CollegeClock(db.value(widget.settings, 'timezone'));
  late DateTime start =
      termStart ?? clock.now().subtract(const Duration(days: 30));
  late DateTime end = boundTerm(clock.now());
  DateTime? get termStart =>
      DateTime.tryParse(widget.semester?['starts_on']?.toString() ?? '');
  DateTime? get termEnd =>
      DateTime.tryParse(widget.semester?['ends_on']?.toString() ?? '');
  DateTime boundTerm(DateTime day) {
    final date = DateTime(day.year, day.month, day.day);
    if (termStart != null && date.isBefore(termStart!)) return termStart!;
    if (termEnd != null && date.isAfter(termEnd!)) return termEnd!;
    return date;
  }

  DateTime semesterMonday(DateTime now) {
    final focus = boundTerm(now);
    return focus.subtract(Duration(days: focus.weekday - 1));
  }

  Future<db.Row> semesterSummary() =>
      widget.repo.summary(start: termStart, end: termEnd);
  int get target => db.number(widget.settings, 'threshold_bps');
  String? subject, component, status, kind;
  DateTime? calendarDay, timetableDay, historyMonth;
  void setPeriod(DateTime first, DateTime last, [String? preset]) {
    start = boundTerm(first);
    end = boundTerm(last);
    calendarDay = null;
    historyMonth = null;
    reportPreset = preset;
    unawaited(refresh());
  }

  bool showCombined = false, checkInOnly = false;
  String? timetableKind;
  String? expandedSession, reportPreset;
  late Future<_StudentData> request = load();
  late final RealtimeChannel updates;
  Timer? pulse;
  final marking = <String>{};

  @override
  void initState() {
    super.initState();
    if (widget.index == 5 || widget.index == 6) return;
    updates = widget.repo.client.channel(
      'student-${widget.index}-${identityHashCode(this)}',
    );
    for (final table in [
      'attendance',
      'session_roster',
      'class_sessions',
      'college_events',
      'exam_periods',
      'exam_papers',
      'semesters',
      'notifications',
    ]) {
      updates.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: table,
        callback: (_) {
          if (mounted) unawaited(refresh());
        },
      );
    }
    updates.subscribe();
    if (widget.index == 0 || widget.index == 1) {
      pulse = Timer.periodic(
        const Duration(seconds: 40),
        (_) => unawaited(refresh()),
      );
    }
  }

  @override
  void dispose() {
    pulse?.cancel();
    if (widget.index != 5 && widget.index != 6) {
      unawaited(widget.repo.client.removeChannel(updates));
    }
    super.dispose();
  }

  Future<_StudentData> load() async {
    final now = clock.now();
    final repo = widget.repo;
    if (widget.index == 0) {
      final data = db.record(
        await repo.call(
          widget.semester == null
              ? 'student_overview'
              : 'student_semester_overview',
          {
            'today': db.dayKey(now),
            if (widget.semester != null)
              'selected_semester': widget.semester!['id'],
          },
        ),
      );
      return _StudentData(
        summary: db.record(data['summary']),
        history: db.rows(data['history']),
        events: db.rows(data['events']),
        announcements: db.rows(data['announcements']),
        notifications: db.rows(data['notifications']),
        recent: db.rows(data['recent']),
        unread: db.number(data, 'unread'),
      );
    }
    if (widget.index == 1) {
      final monday = calendarDay ?? semesterMonday(now);
      final sunday = monday.add(const Duration(days: 6));
      final data = await Future.wait([
        repo.history(start: boundTerm(monday), end: boundTerm(sunday)),
        repo.list('college_events', order: 'event_date'),
        repo.examPeriods(from: boundTerm(monday), to: boundTerm(sunday)),
      ]);
      return _StudentData(
        history: db.rows(data[0]),
        events: db.rows(data[1]),
        exams: db.rows(data[2]),
      );
    }
    if (widget.index == 8) {
      final items = await repo.list(
        'semester_recaps',
        select: 'report,semesters(id,title,starts_on,ends_on,closed_at)',
      );
      items.sort(
        (a, b) => db
            .value(db.record(b['semesters']), 'ends_on')
            .compareTo(db.value(db.record(a['semesters']), 'ends_on')),
      );
      return _StudentData(recaps: items);
    }
    if (widget.index == 7) {
      return _StudentData(
        exams: await repo.examPeriods(from: boundTerm(now), to: termEnd),
      );
    }
    if (widget.index == 2) {
      return _StudentData(summary: await semesterSummary());
    }
    if (widget.index == 3) {
      final data = await Future.wait([
        repo.history(
          start: boundTerm(start),
          end: boundTerm(end),
          subject: subject,
          component: component,
          status: status,
          kind: kind,
        ),
        semesterSummary(),
        repo.list('college_events', order: 'event_date'),
      ]);
      return _StudentData(
        history: db.rows(data[0]),
        summary: db.record(data[1]),
        events: db.rows(data[2]),
      );
    }
    final data = await Future.wait([
      repo.summary(start: boundTerm(start), end: boundTerm(end)),
      repo.history(start: boundTerm(start), end: boundTerm(end)),
    ]);
    return _StudentData(summary: db.record(data[0]), history: db.rows(data[1]));
  }

  Future<void> refresh() async {
    if (!mounted) return;
    final next = load();
    setState(() {
      request = next;
    });
    try {
      await next;
    } catch (_) {
      /* The async view displays the error. */
    }
  }

  Future<void> mark(db.Row row, String choice) async {
    final key = db.value(row, 'session_id');
    if (marking.contains(key) || !mounted) return;
    if (!await confirm(
          context,
          'Mark ${db.titleCase(choice).toLowerCase()}?',
          'Update your attendance for ${db.value(row, 'subject_name')}.',
          'Save ${choice.toLowerCase()}',
        ) ||
        !mounted) {
      return;
    }
    setState(() => marking.add(key));
    try {
      await widget.repo.call('student_set_attendance', {
        'session_key': key,
        'new_status': choice,
      });
      if (mounted) toast(context, 'Attendance updated.');
      await refresh();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => marking.remove(key));
    }
  }

  Future<void> requestCorrection(db.Row row) async {
    final session = db.value(row, 'session_id');
    if (session.isEmpty || !marking.add(session)) return;
    setState(() {});
    final current = db.value(row, 'attendance_status');
    final requested = switch (current) {
      'present' => 'absent',
      'absent' => 'present',
      _ => null,
    };
    try {
      final form = await editFields(
        context,
        'Request an attendance correction',
        [
          if (requested == null)
            const FieldSpec(
              'new_status',
              'Requested status',
              kind: FieldKind.choice,
              required: true,
              choices: {'present': 'Present', 'absent': 'Absent'},
            ),
          const FieldSpec(
            'explanation',
            'Reason',
            lines: 3,
            required: true,
            minLength: 3,
            maxLength: 500,
          ),
        ],
        introduction: ToneBanner(
          icon: Icons.edit_calendar_outlined,
          title: db.value(row, 'subject_name', 'Class'),
          message: [
            db.displayDay(db.value(row, 'local_date')),
            if (requested == null)
              'Current mark · None recorded'
            else
              '${db.titleCase(current)} → ${db.titleCase(requested)}',
          ].join('\n'),
          tone: 4,
        ),
        action: 'Send request',
      );
      if (form == null || !mounted) return;
      await widget.repo.call('student_attendance_request', {
        'session_key': session,
        'new_status': requested ?? form['new_status'],
        'explanation': form['explanation'],
      });
      if (mounted) {
        toast(context, 'Correction request sent to the administrator.');
      }
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => marking.remove(session));
    }
  }

  Future<void> pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: termStart ?? DateTime(2020),
      lastDate: termEnd ?? DateTime(2100),
      initialDateRange: DateTimeRange(start: start, end: end),
    );
    if (picked != null && mounted) {
      setPeriod(picked.start, picked.end);
    }
  }

  Widget rangeControls() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      if (widget.index == 3)
        for (final label in ['Today', 'This week', 'This month'])
          OutlinedButton(
            onPressed: () {
              final now = clock.now();
              final first = switch (label) {
                'This week' => now.subtract(Duration(days: now.weekday - 1)),
                'This month' => DateTime(now.year, now.month),
                _ => now,
              };
              setPeriod(first, now);
            },
            child: Text(label),
          ),
      OutlinedButton.icon(
        onPressed: pickRange,
        icon: const Icon(Icons.date_range_outlined),
        label: Text('${db.dayKey(start)} – ${db.dayKey(end)}'),
      ),
    ],
  );

  Future<void> classProjection(db.Row row) async {
    final key = row['subject_id'];
    final request = semesterSummary();
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(db.value(row, 'subject_name')),
        scrollable: true,
        content: FutureBuilder<db.Row>(
          future: request,
          builder: (context, result) {
            if (result.hasError) return Text(db.userError(result.error!));
            if (!result.hasData) {
              return const AttendxLoading(LoadingScene.reports, compact: true);
            }
            final subject = db
                .rows(result.data!['subjects'])
                .where((course) => course['id'] == key)
                .firstOrNull;
            if (subject == null) {
              return const Text(
                'Subject projections are unavailable for this class.',
              );
            }
            final current = db.count(subject);
            final tally = beforeClassProjection(current, row);
            final excluded = [
              'holiday',
              'cancelled',
            ].contains(row['attendance_status']);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ProgressRow('Current subject attendance', current, flat: true),
                if (subject['is_lab'] == true)
                  const Text('Projections use the number of sessions.'),
                if (excluded)
                  const Text('This class is excluded from your attendance.')
                else ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('If you attend this class'),
                    trailing: Text(db.percentage(tally.projected(true))),
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('If you miss this class'),
                    trailing: Text(db.percentage(tally.projected(false))),
                  ),
                ],
              ],
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  String sessionStatus(db.Row row) =>
      row['attendance_credited'] == true &&
          row['attendance_status'] == 'present'
      ? 'attendance credit'
      : row['exam_excluded'] == true
      ? 'exam break'
      : db.value(row, 'attendance_status');

  Widget session(db.Row row, {bool compact = false}) {
    final key = db.value(row, 'session_id');
    final expanded = !compact || expandedSession == key;
    final paused = row['exam_excluded'] == true;
    final isToday = row['local_date'] == db.dayKey(clock.now());
    final startTime = clock.time(db.value(row, 'starts_at'));
    final endTime = clock.time(db.value(row, 'ends_at'));
    final (sessionIcon, sessionTone) = switch (row['kind']) {
      'lab' => (Icons.science_outlined, 1),
      'tutorial' => (Icons.menu_book_outlined, 3),
      _ => (Icons.school_outlined, 0),
    };
    final detail = [
      '$startTime–$endTime',
      db.titleCase(db.value(row, 'kind')),
      db.value(row, 'location'),
      db.value(row, 'branches'),
      db.value(row, 'lab_groups'),
      db.value(row, 'component_name'),
      db.value(row, 'teacher'),
    ].where((item) => item.isNotEmpty).join(' · ');
    return Panel(
      padding: 15,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: AccentIcon(sessionIcon, tone: sessionTone, size: 35),
            title: Text(
              db.value(row, 'subject_name'),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(detail),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StatusTag(sessionStatus(row)),
                if (compact)
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 19,
                  ),
              ],
            ),
            onTap: compact
                ? () => setState(() => expandedSession = expanded ? null : key)
                : null,
          ),
          if (compact &&
              isToday &&
              !paused &&
              row['attendance_credited'] != true)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => classProjection(row),
                icon: const Icon(Icons.insights_outlined),
                label: const Text('Class projection'),
              ),
            ),
          if (expanded && row['can_mark'] == true)
            Wrap(
              spacing: 8,
              children: [
                if (row['attendance_status'] != 'present')
                  FilledButton.tonalIcon(
                    onPressed: marking.contains(row['session_id'])
                        ? null
                        : () => mark(row, 'present'),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Mark present'),
                  ),
                if (row['attendance_status'] != 'absent')
                  TextButton(
                    onPressed: marking.contains(row['session_id'])
                        ? null
                        : () => mark(row, 'absent'),
                    child: const Text('Mark absent'),
                  ),
              ],
            )
          else if (expanded &&
              !paused &&
              row['attendance_credited'] != true &&
              widget.semester?['closed_at'] == null &&
              db.value(row, 'local_date').compareTo(db.dayKey(clock.now())) <
                  0 &&
              !['cancelled', 'holiday'].contains(row['attendance_status']))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: marking.contains(key)
                    ? null
                    : () => requestCorrection(row),
                icon: const Icon(Icons.edit_calendar_outlined),
                label: const Text('Request correction'),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> dayList(
    List<db.Row> history,
    List<db.Row> events, {
    bool showDate = true,
    bool compact = false,
  }) {
    final days = {
      for (final row in history) db.value(row, 'local_date'),
      for (final event in events) db.value(event, 'event_date'),
    }.toList()..sort();
    return [
      for (final day in days) ...[
        if (showDate) _Section(db.displayDay(day)),
        for (final event in events.where((event) => event['event_date'] == day))
          Panel(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_busy_outlined),
              title: Text(db.value(event, 'title')),
              subtitle: Text(db.value(event, 'description')),
              trailing: const StatusTag('holiday'),
            ),
          ),
        for (final row in history.where((row) => row['local_date'] == day))
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TimelineMarker(clock.time(db.value(row, 'starts_at'))),
                const SizedBox(height: 6),
                session(row, compact: true),
              ],
            )
          else
            session(row),
      ],
    ];
  }

  Widget home(_StudentData data) {
    final now = clock.now();
    final today = db.dayKey(now);
    final tally = db.count(data.summary);
    final classes = data.history
        .where(
          (row) => row['local_date'] == today && row['exam_excluded'] != true,
        )
        .toList();
    final pendingCheckIns = classes
        .where(
          (row) =>
              row['can_mark'] == true && row['attendance_status'] == 'pending',
        )
        .toList();
    final visibleClasses = checkInOnly ? pendingCheckIns : classes;
    final completedCheckIns = classes
        .where(
          (row) =>
              row['can_mark'] == true &&
              ['present', 'absent'].contains(row['attendance_status']),
        )
        .length;
    final totalCheckIns = completedCheckIns + pendingCheckIns.length;
    final next = currentOrNextClass(data.history, now);
    final nextRow = next?.row;
    final nextDay = nextRow == null ? null : db.value(nextRow, 'local_date');
    final activeToday = classes.any(
      (row) =>
          row['exam_excluded'] != true &&
          !['cancelled', 'holiday'].contains(row['attendance_status']),
    );
    final holidays = data.events
        .where((row) => db.value(row, 'event_date').compareTo(today) >= 0)
        .take(3);
    final summaries = db.rows(data.summary['subjects']);
    final labs = summaries.where((row) => row['is_lab'] == true);
    final termPicker = widget.semesters.isEmpty
        ? null
        : Panel(
            child: Row(
              children: [
                const CircleAvatar(child: Icon(Icons.school_outlined)),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    initialValue: widget.semester?['id'] as String?,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'View semester',
                    ),
                    items: [
                      for (final row in widget.semesters)
                        DropdownMenuItem(
                          value: db.value(row, 'id'),
                          child: Text(
                            db.value(row, 'title'),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) {
                      final item = widget.semesters
                          .where((row) => row['id'] == id)
                          .firstOrNull;
                      if (item != null) widget.onSemester?.call(item);
                    },
                  ),
                ),
              ],
            ),
          );
    final date = DateFormat('EEEE, d MMMM yyyy').format(now);
    final upcomingLabel = nextRow == null
        ? (activeToday ? 'No more classes today' : 'None scheduled')
        : next!.underway
        ? 'In progress'
        : nextDay == today
        ? 'Next class today · ${clock.time(db.value(nextRow, 'starts_at'))}'
        : 'Next class · ${db.displayDay(nextDay!)} · ${clock.time(db.value(nextRow, 'starts_at'))}';
    return PageBody(
      onRefresh: refresh,
      children: [
        WorkspaceHero(
          title:
              'Hi, ${db.value(widget.profile, 'full_name').split(' ').first}',
          date: date,
          actionLabel: 'Open timetable',
          actionIcon: Icons.calendar_month_outlined,
          onAction: () => widget.open(1),
        ),
        Panel(
          padding: 14,
          tone: 4,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const PageTitle('Quick actions'),
              if (totalCheckIns > 0) ...[
                Text(
                  '$completedCheckIns of $totalCheckIns open class check-ins recorded',
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: LinearProgressIndicator(
                    value: completedCheckIns / totalCheckIns,
                    minHeight: 6,
                    semanticsLabel: 'Open class check-ins recorded',
                  ),
                ),
                const SizedBox(height: 9),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 5,
                children: [
                  if (pendingCheckIns.isNotEmpty)
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          setState(() => checkInOnly = !checkInOnly),
                      icon: Icon(
                        checkInOnly
                            ? Icons.list_rounded
                            : Icons.fact_check_outlined,
                      ),
                      label: Text(
                        checkInOnly
                            ? 'Show all classes'
                            : 'Check in (${pendingCheckIns.length})',
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: () => widget.open(7),
                    icon: const Icon(Icons.assignment_outlined),
                    label: const Text('Exams'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => widget.open(4),
                    icon: const Icon(Icons.query_stats_outlined),
                    label: const Text('My reports'),
                  ),
                ],
              ),
            ],
          ),
        ),
        WorkspaceColumns(
          primary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Section(
                'Today’s classes',
                action: TextButton.icon(
                  onPressed: () => widget.open(5),
                  icon: Badge(
                    isLabelVisible: data.unread > 0,
                    label: Text('${data.unread}'),
                    child: const Icon(Icons.inbox_outlined),
                  ),
                  label: const Text('Inbox'),
                ),
              ),
              if (nextRow != null)
                ToneBanner(
                  icon: Icons.schedule_rounded,
                  title: db.value(nextRow, 'subject_name'),
                  message: upcomingLabel,
                  tone: 3,
                )
              else
                ToneBanner(
                  icon: Icons.schedule_rounded,
                  title: upcomingLabel,
                  message: date,
                  tone: 3,
                ),
              const SizedBox(height: 12),
              if (classes.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    ChoiceChip(
                      label: const Text('All classes'),
                      selected: !checkInOnly,
                      onSelected: (_) => setState(() => checkInOnly = false),
                    ),
                    ChoiceChip(
                      label: Text('Needs check-in (${pendingCheckIns.length})'),
                      selected: checkInOnly,
                      onSelected: (_) => setState(() => checkInOnly = true),
                    ),
                  ],
                ),
                const SizedBox(height: 9),
              ],
              if (checkInOnly && classes.isNotEmpty && visibleClasses.isEmpty)
                const EmptyMessage(
                  'You have no open check-ins to complete today.',
                  icon: Icons.task_alt_outlined,
                ),
              if (classes.isEmpty)
                const EmptyMessage(
                  'There are no classes on your timetable today.',
                ),
              for (final row in visibleClasses)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TimelineMarker(clock.time(db.value(row, 'starts_at'))),
                      const SizedBox(height: 6),
                      session(row),
                    ],
                  ),
                ),
            ],
          ),
          secondary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (termPicker != null) ...[
                termPicker,
                const SizedBox(height: 12),
              ],
              _AttendanceHero(tally, target, action: () => widget.open(2)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  WorkspaceShortcut(
                    'Exam calendar',
                    Icons.assignment_outlined,
                    () => widget.open(7),
                    tone: 1,
                  ),
                  WorkspaceShortcut(
                    'Reports',
                    Icons.query_stats_outlined,
                    () => widget.open(4),
                    tone: 4,
                  ),
                  if (widget.showRecap)
                    WorkspaceShortcut(
                      'Semester recap',
                      Icons.auto_awesome_outlined,
                      () => widget.open(8),
                      tone: 3,
                    ),
                ],
              ),
            ],
          ),
        ),
        _Section(
          'Subject attendance',
          action: TextButton(
            onPressed: () => widget.open(2),
            child: const Text('All subjects'),
          ),
        ),
        if (summaries.isEmpty)
          const EmptyMessage(
            'Subject attendance appears when classes are assigned.',
          ),
        AdaptiveTiles(
          children: [
            for (final row in summaries.take(4))
              _ProgressRow(db.value(row, 'name'), db.count(row)),
          ],
        ),
        const _Section('Lab attendance'),
        if (labs.isEmpty)
          const EmptyMessage('Your lab subjects will appear here.'),
        AdaptiveTiles(
          children: [
            for (final row in labs.take(4))
              _ProgressRow(
                db.value(row, 'name'),
                db.count(row),
                displayPercentage: combinedLab(row, data.summary),
              ),
          ],
        ),
        const _Section('Recent attendance'),
        if (data.recent.isEmpty) const EmptyMessage('No recent attendance.'),
        for (final row in data.recent.reversed.take(3))
          Panel(
            padding: 12,
            child: ListTile(
              dense: true,
              title: Text(db.value(row, 'subject_name')),
              subtitle: Text(db.displayDay(db.value(row, 'local_date'))),
              trailing: StatusTag(db.value(row, 'attendance_status')),
            ),
          ),
        const _Section('Upcoming holidays'),
        if (holidays.isEmpty) const EmptyMessage('No upcoming holidays.'),
        for (final row in holidays)
          Panel(
            padding: 14,
            child: Text(
              '${db.displayDay(db.value(row, 'event_date'))} · ${db.value(row, 'title')}',
            ),
          ),
        _Section(
          'Announcements and notifications',
          action: TextButton(
            onPressed: () => widget.open(5),
            child: const Text('Open inbox'),
          ),
        ),
        if (data.announcements.isEmpty && data.notifications.isEmpty)
          const EmptyMessage('You’re all caught up.'),
        for (final row in [
          ...data.announcements,
          ...data.notifications.where(
            (item) => item['announcement_id'] == null,
          ),
        ].take(5))
          Panel(
            padding: 13,
            child: ListTile(
              dense: true,
              title: Text(db.value(row, 'title')),
              subtitle: Text(db.value(row, 'body')),
            ),
          ),
      ],
    );
  }

  Widget timetable(_StudentData data) {
    final now = clock.now();
    final monday = calendarDay ?? semesterMonday(now);
    final last = monday.add(const Duration(days: 6));
    final focused =
        timetableDay ??
        (calendarDay == null ? boundTerm(now) : boundTerm(monday));
    final termTitle = widget.semester == null
        ? ''
        : db.value(widget.semester!, 'title').trim();
    final termSubtitle = termTitle.isEmpty
        ? null
        : int.tryParse(termTitle) != null
        ? 'Semester $termTitle'
        : termTitle;
    final palette = Theme.of(context).colorScheme;
    final (examBackground, examForeground) = accent(context, 2);
    final (holidayBackground, holidayForeground) = accent(context, 1);
    final key = db.dayKey(focused);
    final daySessions = data.history
        .where(
          (row) => row['local_date'] == key && row['exam_excluded'] != true,
        )
        .toList();
    final kinds = {
      for (final row in daySessions)
        if (db.value(row, 'kind').isNotEmpty) db.value(row, 'kind'),
    }.toList()..sort();
    final activeKind = kinds.contains(timetableKind) ? timetableKind : null;
    final visibleSessions = activeKind == null
        ? daySessions
        : daySessions.where((row) => row['kind'] == activeKind).toList();
    final dayEvents = data.events
        .where((row) => row['event_date'] == key)
        .toList();
    final dayExams = data.exams.where((period) => examContains(period, key));
    bool canStep(int amount) {
      final next = monday.add(Duration(days: 7 * amount));
      return !(termStart != null &&
              next.add(const Duration(days: 6)).isBefore(termStart!)) &&
          !(termEnd != null && next.isAfter(termEnd!));
    }

    void step(int amount) {
      calendarDay = monday.add(Duration(days: 7 * amount));
      timetableDay = boundTerm(calendarDay!);
      unawaited(refresh());
    }

    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle('Weekly timetable', subtitle: termSubtitle),
        Panel(
          padding: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous week',
                    onPressed: canStep(-1) ? () => step(-1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      '${DateFormat('d MMM').format(monday)} – ${DateFormat('d MMM yyyy').format(last)}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next week',
                    onPressed: canStep(1) ? () => step(1) : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final day = monday.add(Duration(days: i));
                          final dayKey = db.dayKey(day);
                          final active = dayKey == key;
                          final dateAvailable =
                              db.dayKey(boundTerm(day)) == dayKey;
                          final isToday = dayKey == db.dayKey(now);
                          final holiday = data.events.any(
                            (item) => item['event_date'] == dayKey,
                          );
                          final exam = data.exams.any(
                            (period) => examContains(period, dayKey),
                          );
                          final count = data.history
                              .where((item) => item['local_date'] == dayKey)
                              .length;
                          return Tooltip(
                            message:
                                '${DateFormat('EEEE, d MMMM').format(day)} · $count classes${holiday ? ' · Holiday' : ''}${exam ? ' · Exams' : ''}${dateAvailable ? '' : ' · Outside semester'}',
                            child: Semantics(
                              selected: active,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: dateAvailable
                                    ? () => setState(() => timetableDay = day)
                                    : null,
                                child: AnimatedContainer(
                                  duration: motion(context, 200),
                                  curve: Curves.easeOutCubic,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(
                                      color: isToday
                                          ? palette.primary
                                          : Colors.transparent,
                                    ),
                                    color: active
                                        ? palette.primary
                                        : exam
                                        ? examBackground
                                        : holiday
                                        ? holidayBackground
                                        : palette.surfaceContainerLow,
                                  ),
                                  child: Column(
                                    children: [
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          DateFormat('EEE').format(day),
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: active
                                                    ? palette.onPrimary
                                                    : dateAvailable
                                                    ? palette.onSurface
                                                    : palette.onSurfaceVariant
                                                          .withValues(
                                                            alpha: .55,
                                                          ),
                                              ),
                                        ),
                                      ),
                                      Text(
                                        '${day.day}',
                                        style: TextStyle(
                                          color: active
                                              ? palette.onPrimary
                                              : dateAvailable
                                              ? palette.onSurface
                                              : palette.onSurfaceVariant
                                                    .withValues(alpha: .55),
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Icon(
                                        exam
                                            ? Icons.assignment_outlined
                                            : holiday
                                            ? Icons.event_busy
                                            : Icons.circle,
                                        size: exam || holiday ? 12 : 5,
                                        color: count == 0 && !exam && !holiday
                                            ? Colors.transparent
                                            : active
                                            ? palette.onPrimary
                                            : exam
                                            ? examForeground
                                            : holiday
                                            ? holidayForeground
                                            : palette.primary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
              Align(
                alignment: Alignment.center,
                child: TextButton(
                  onPressed: () {
                    calendarDay = null;
                    timetableDay = null;
                    unawaited(refresh());
                  },
                  child: const Text('Jump to today'),
                ),
              ),
            ],
          ),
        ),
        _Section(DateFormat('EEEE, d MMMM').format(focused)),
        if (kinds.length > 1)
          Wrap(
            spacing: 8,
            runSpacing: 5,
            children: [
              ChoiceChip(
                label: const Text('All sessions'),
                selected: activeKind == null,
                onSelected: (_) => setState(() => timetableKind = null),
              ),
              for (final type in kinds)
                ChoiceChip(
                  label: Text(db.titleCase(type)),
                  selected: activeKind == type,
                  onSelected: (_) => setState(() => timetableKind = type),
                ),
            ],
          ),
        for (final period in dayExams) examPanel(period, date: key),
        if (daySessions.isEmpty && dayEvents.isEmpty && dayExams.isEmpty)
          const EmptyMessage('No classes, holidays or exams on this day.'),
        if (daySessions.isNotEmpty || dayEvents.isNotEmpty)
          ...dayList(
            visibleSessions,
            dayEvents,
            showDate: false,
            compact: true,
          ),
      ],
    );
  }

  bool examContains(db.Row period, String day) =>
      db.value(period, 'starts_on').compareTo(day) <= 0 &&
      db.value(period, 'ends_on').compareTo(day) >= 0;

  Widget examPanel(db.Row period, {String? date}) {
    final first = db.value(period, 'starts_on'),
        last = db.value(period, 'ends_on');
    final range = first == last
        ? db.displayDay(first)
        : '${db.displayDay(first)} – ${db.displayDay(last)}';
    final notes = db.value(period, 'details');
    final papers =
        db
            .rows(period['exam_papers'])
            .where((paper) => date == null || paper['exam_date'] == date)
            .toList()
          ..sort(
            (a, b) =>
                db.value(a, 'exam_date').compareTo(db.value(b, 'exam_date')),
          );
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const AccentIcon(Icons.assignment_outlined, tone: 2),
            title: Text(
              db.value(period, 'title'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            subtitle: Text(notes.isEmpty ? range : '$range · $notes'),
          ),
          for (final paper in papers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.article_outlined),
              title: Text(db.value(db.record(paper['subjects']), 'name')),
              subtitle: Text(
                [
                  db.displayDay(db.value(paper, 'exam_date')),
                  ?db.examTime(paper),
                ].join(' · '),
              ),
            ),
          const Text(
            'Only classes listed on the exam timetable count for attendance.',
          ),
        ],
      ),
    );
  }

  Widget exams(_StudentData data) => PageBody(
    onRefresh: refresh,
    children: [
      const PageTitle(
        'Exams',
        subtitle: 'Upcoming exam dates and college instructions',
      ),
      if (data.exams.isEmpty)
        const EmptyMessage('The college has not published any upcoming exams.'),
      for (final period in data.exams) examPanel(period),
    ],
  );

  double? combinedLab(db.Row subject, db.Row summary) => labPercentage([
    for (final row
        in db
            .rows(summary['components'])
            .where((row) => row['subject_id'] == subject['id']))
      LabComponentCount(db.count(row), (row['weight'] as num).toDouble()),
  ], db.value(subject, 'policy'));

  List<Widget> combinedAttendance(db.Row summary) {
    final bundles = db.rows(summary['bundles']);
    if (bundles.isEmpty) return [];
    return [
      const _Section('Combined attendance'),
      AdaptiveTiles(
        children: [
          for (final row in bundles)
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ProgressRow(
                    db.value(row, 'name'),
                    db.count(row),
                    flat: true,
                  ),
                  const SizedBox(height: 6),
                  if (db.count(row).total > 0)
                    Text(
                      db.count(row).standing(target),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                  if (db.rows(row['risk_parts']).isNotEmpty)
                    ToneBanner(
                      icon: Icons.info_outline,
                      title: 'At risk in individual classes',
                      message: db
                          .rows(row['risk_parts'])
                          .map(
                            (part) =>
                                "${part['name']} · ${db.percentage(db.count(part).percentage)}",
                          )
                          .join('\n'),
                    ),
                  Text(
                    db.value(row, 'parts'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  TextButton(
                    onPressed: () => showCalculator(row, combined: true),
                    child: const Text('Next-class projections'),
                  ),
                ],
              ),
            ),
        ],
      ),
    ];
  }

  void showCalculator(db.Row row, {bool combined = false}) {
    final tally = db.count(row);
    final safe = tally.safeMisses(target);
    final recovery = tally.recovery(target);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(db.value(row, 'name')),
        scrollable: true,
        content: SizedBox(
          width: 435,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ProgressRow(
                combined ? 'Linked sessions' : 'Subject sessions',
                tally,
                flat: true,
              ),
              const SizedBox(height: 12),
              if (row['is_lab'] == true || combined)
                const Text('Projections use recorded session counts.'),
              for (final item in {
                'If you attend the next class': db.percentage(
                  tally.projected(true),
                ),
                'If you miss the next class': db.percentage(
                  tally.projected(false),
                ),
                'Safe consecutive misses': safe?.toString() ?? '—',
                'Consecutive classes needed': tally.total == 0
                    ? '—'
                    : recovery?.toString() ?? 'Unreachable',
              }.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.key),
                  trailing: Text(item.value),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  String teachingKind(db.Row row) =>
      db.value(row, 'teaching_kind', row['is_lab'] == true ? 'lab' : 'lecture');

  Widget subjects(_StudentData data) {
    final summaries = db.rows(data.summary['subjects']);
    return PageBody(
      onRefresh: refresh,
      children: [
        const PageTitle(
          'Subjects and labs',
          subtitle: 'Attendance by subject and scheduled lab component',
        ),
        if (summaries.isEmpty)
          const EmptyMessage(
            'There are no subjects on your attendance record.',
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Individual')),
              ButtonSegment(value: true, label: Text('Linked subjects')),
            ],
            selected: {showCombined},
            onSelectionChanged: (value) =>
                setState(() => showCombined = value.first),
          ),
        ),
        if (showCombined && db.rows(data.summary['bundles']).isEmpty)
          const EmptyMessage(
            'No lecture, lab or tutorial links are assigned to your classes.',
          ),
        if (showCombined) ...combinedAttendance(data.summary),
        if (!showCombined)
          for (final section in const {
            'lecture': 'Lectures',
            'tutorial': 'Tutorials',
            'lab': 'Labs',
          }.entries)
            if (summaries.any((row) => teachingKind(row) == section.key)) ...[
              _Section(section.value),
              AdaptiveTiles(
                minimum: 310,
                children: [
                  for (final row in summaries.where(
                    (row) => teachingKind(row) == section.key,
                  ))
                    Panel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            '${db.value(row, 'code')} · ${db.value(row, 'name')}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 17,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _ProgressRow(
                            'Attendance',
                            db.count(row),
                            displayPercentage: row['is_lab'] == true
                                ? combinedLab(row, data.summary)
                                : null,
                            flat: true,
                          ),
                          if (row['is_lab'] != true)
                            Text(db.count(row).standing(target)),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.tonalIcon(
                              onPressed: () => showCalculator(row),
                              icon: const Icon(Icons.insights_outlined),
                              label: const Text('Next-class projections'),
                            ),
                          ),
                          if (row['is_lab'] == true) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Lab policy · ${db.titleCase(db.value(row, 'policy'))}',
                            ),
                            for (final component
                                in db
                                    .rows(data.summary['components'])
                                    .where(
                                      (component) =>
                                          component['subject_id'] == row['id'],
                                    ))
                              Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: _ProgressRow(
                                  db.value(component, 'name'),
                                  db.count(component),
                                  flat: true,
                                ),
                              ),
                          ],
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton(
                              onPressed: () => showSubject(
                                db.value(row, 'id'),
                                db.value(row, 'name'),
                              ),
                              child: const Text('View history'),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
      ],
    );
  }

  void showSubject(String key, String label) {
    final data = widget.repo.history(
      start: DateTime(2020),
      end: clock.now(),
      subject: key,
    );
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: SizedBox(
          width: 580,
          height: 420,
          child: FutureBuilder<List<db.Row>>(
            future: data,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(db.userError(snapshot.error!));
              if (!snapshot.hasData) {
                return const AttendxLoading(
                  LoadingScene.records,
                  compact: true,
                );
              }
              if (snapshot.data!.isEmpty) {
                return const Center(child: Text('No past sessions.'));
              }
              final entries = snapshot.data!.reversed.toList();
              return ListView.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final row = entries[index];
                  return ListTile(
                    title: Text(db.displayDay(db.value(row, 'local_date'))),
                    subtitle: Text(
                      db.value(
                        row,
                        'component_name',
                        db.titleCase(db.value(row, 'kind')),
                      ),
                    ),
                    trailing: StatusTag(db.value(row, 'attendance_status')),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Widget filter(
    String label,
    String? current,
    Map<String, String> choices,
    ValueChanged<String?> changed,
  ) => SizedBox(
    width: 180,
    child: DropdownButtonFormField<String>(
      initialValue: current ?? '',
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: '', child: Text('All')),
        for (final choice in choices.entries)
          DropdownMenuItem(
            value: choice.key,
            child: Text(choice.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        changed(value == '' ? null : value);
        unawaited(refresh());
      },
    ),
  );

  Widget history(_StudentData data) {
    final month = historyMonth ?? DateTime(end.year, end.month);
    void shiftMonth(int offset) => setState(() {
      historyMonth = DateTime(month.year, month.month + offset);
      calendarDay = null;
    });
    final events = data.events.where((event) {
      final day = db.value(event, 'event_date');
      return (status == null || status == 'holiday') &&
          subject == null &&
          component == null &&
          kind == null &&
          day.compareTo(db.dayKey(start)) >= 0 &&
          day.compareTo(db.dayKey(end)) <= 0;
    }).toList();
    final shown = calendarDay == null
        ? data.history
        : data.history
              .where((row) => row['local_date'] == db.dayKey(calendarDay!))
              .toList();
    final shownEvents = calendarDay == null
        ? events
        : events
              .where((row) => row['event_date'] == db.dayKey(calendarDay!))
              .toList();
    return PageBody(
      onRefresh: refresh,
      children: [
        const PageTitle(
          'Attendance history',
          subtitle: 'Filter records or select a date on the calendar',
        ),
        rangeControls(),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            filter('Subject', subject, {
              for (final row in db.rows(data.summary['subjects']))
                db.value(row, 'id'): db.value(row, 'name'),
            }, (v) => subject = v),
            filter('Lab component', component, {
              for (final row in db.rows(data.summary['components']))
                db.value(row, 'id'): db.value(row, 'name'),
            }, (v) => component = v),
            filter('Status', status, {
              for (final s in [
                'present',
                'absent',
                'pending',
                'cancelled',
                'holiday',
              ])
                s: db.titleCase(s),
            }, (v) => status = v),
            filter('Session type', kind, {
              for (final s in ['lecture', 'lab', 'tutorial'])
                s: db.titleCase(s),
            }, (v) => kind = v),
          ],
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Previous month',
                    onPressed: month.isAfter(DateTime(start.year, start.month))
                        ? () => shiftMonth(-1)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Text(
                      DateFormat('MMMM yyyy').format(month),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    onPressed: month.isBefore(DateTime(end.year, end.month))
                        ? () => shiftMonth(1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 3,
                children: [
                  for (
                    var i = 1;
                    i <= DateTime(month.year, month.month + 1, 0).day;
                    i++
                  )
                    Builder(
                      builder: (context) {
                        final day = DateTime(month.year, month.month, i);
                        final flags = data.history
                            .where((row) => row['local_date'] == db.dayKey(day))
                            .map((row) => db.value(row, 'attendance_status'))
                            .toSet();
                        if (events.any(
                          (event) => event['event_date'] == db.dayKey(day),
                        )) {
                          flags.add('holiday');
                        }
                        return FilterChip(
                          label: Text('$i${flags.isEmpty ? '' : ' •'}'),
                          tooltip:
                              '${db.displayDay(db.dayKey(day))}${flags.isEmpty ? '' : ' · ${flags.map(db.titleCase).join(', ')}'}',
                          selected:
                              calendarDay != null &&
                              db.dayKey(calendarDay!) == db.dayKey(day),
                          onSelected:
                              day.isBefore(
                                    DateTime(
                                      start.year,
                                      start.month,
                                      start.day,
                                    ),
                                  ) ||
                                  day.isAfter(end)
                              ? null
                              : (selected) => setState(
                                  () => calendarDay = selected ? day : null,
                                ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
        if (calendarDay != null)
          TextButton(
            onPressed: () => setState(() => calendarDay = null),
            child: const Text('Show all dates'),
          ),
        Text(
          '${shown.where((row) => row['attendance_status'] == 'present').length} present · ${shown.where((row) => row['attendance_status'] == 'absent').length} absent · ${shown.length} sessions',
        ),
        if (shown.isEmpty && shownEvents.isEmpty)
          const EmptyMessage('No records match these filters.'),
        ...dayList(shown, shownEvents),
      ],
    );
  }

  Widget reports(_StudentData data) {
    final selected = db.count(data.summary);
    final days = Duration(days: clock.now().weekday - 1);
    final now = clock.now();
    final subjects =
        db
            .rows(data.summary['subjects'])
            .where((row) => db.count(row).total > 0)
            .toList()
          ..sort(
            (a, b) =>
                db.count(a).percentage!.compareTo(db.count(b).percentage!),
          );
    void chooseRange(String preset, DateTime date) {
      setPeriod(date, now, preset);
    }

    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Attendance reports',
          subtitle: 'Review past attendance and export a date range',
          action: TextButton(
            onPressed: () => widget.open(2),
            child: const Text('Subject projections'),
          ),
        ),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Reporting period',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  if (termEnd == null ||
                      !boundTerm(
                        now,
                      ).isBefore(DateTime(now.year, now.month, now.day)))
                    ChoiceChip(
                      label: const Text('Today'),
                      selected: reportPreset == 'today',
                      onSelected: (_) => chooseRange('today', now),
                    ),
                  if (termStart != null)
                    ChoiceChip(
                      label: const Text('Semester'),
                      selected: reportPreset == 'term',
                      onSelected: (_) => chooseRange('term', termStart!),
                    ),
                  if (termEnd == null ||
                      !boundTerm(
                        now,
                      ).isBefore(DateTime(now.year, now.month, now.day)))
                    ChoiceChip(
                      label: const Text('This week'),
                      selected: reportPreset == 'week',
                      onSelected: (_) =>
                          chooseRange('week', now.subtract(days)),
                    ),
                  if (termEnd == null ||
                      !boundTerm(
                        now,
                      ).isBefore(DateTime(now.year, now.month, now.day)))
                    ChoiceChip(
                      label: const Text('This month'),
                      selected: reportPreset == 'month',
                      onSelected: (_) =>
                          chooseRange('month', DateTime(now.year, now.month)),
                    ),
                  ChoiceChip(
                    label: const Text('Last 30 days'),
                    selected: reportPreset == '30',
                    onSelected: (_) => chooseRange(
                      '30',
                      boundTerm(now).subtract(const Duration(days: 29)),
                    ),
                  ),
                ],
              ),
              rangeControls(),
            ],
          ),
        ),
        _AttendanceHero(selected, target, label: 'Attendance in this period'),
        AdaptiveTiles(
          minimum: 145,
          children: [
            Metric(
              'Present',
              '${selected.attended}',
              Icons.check_circle_outline,
            ),
            Metric('Absent', '${selected.missed}', Icons.remove_circle_outline),
            Metric(
              'Recorded',
              '${selected.total}',
              Icons.library_books_outlined,
            ),
          ],
        ),
        if (selected.total > 0 && selected.safeMisses(target) == null)
          EmptyMessage(
            'Attendance in this date range is below ${db.percentage(target / 100)}.',
            icon: Icons.warning_amber,
          ),

        Panel(child: _Trend(db.rows(data.summary['weeks']))),
        ...combinedAttendance(data.summary),
        const _Section('Subject and lab component breakdown'),
        if (subjects.isEmpty)
          const EmptyMessage(
            'No subject attendance has been recorded for this period.',
          ),
        AdaptiveTiles(
          children: [
            for (final row in [
              ...subjects,
              ...db
                  .rows(data.summary['components'])
                  .where((row) => db.count(row).total > 0),
            ])
              _ProgressRow(
                db.value(row, 'name'),
                db.count(row),
                displayPercentage: row['is_lab'] == true
                    ? combinedLab(row, data.summary)
                    : null,
              ),
          ],
        ),
        const _Section('Export your report'),
        ExportActions(
          name: 'attendx-attendance',
          heading: 'My attendance · ${db.dayKey(start)} to ${db.dayKey(end)}',
          headers: const [
            'Date',
            'Subject',
            'Component',
            'Type',
            'Attendance',
            'Counted',
          ],
          entries: [
            for (final row in data.history)
              [
                db.value(row, 'local_date'),
                db.value(row, 'subject_name'),
                db.value(row, 'component_name'),
                db.titleCase(db.value(row, 'kind')),
                db.titleCase(sessionStatus(row)),
                row['counted'] == true ? 'Yes' : 'No',
              ],
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.index == 5) return InboxPage(widget.repo);
    if (widget.index == 6) {
      return _Profile(widget.repo, widget.profile, widget.push);
    }
    return AsyncContent(
      future: request,
      retry: refresh,
      loadingScene: switch (widget.index) {
        1 => LoadingScene.timetable,
        2 => LoadingScene.subjects,
        3 => LoadingScene.records,
        4 => LoadingScene.reports,
        7 => LoadingScene.exams,
        8 => LoadingScene.recap,
        _ => LoadingScene.overview,
      },
      builder: (data) => switch (widget.index) {
        0 => home(data),
        1 => timetable(data),
        2 => subjects(data),
        3 => history(data),
        7 => exams(data),
        8 => SemesterRecap(
          entries: widget.showRecap
              ? data.recaps.where((row) {
                  final finalized = DateTime.tryParse(
                    db.value(db.record(row['semesters']), 'closed_at'),
                  );
                  return finalized != null &&
                      finalized
                          .add(const Duration(days: 7))
                          .isAfter(DateTime.now());
                }).toList()
              : const [],
          onRefresh: refresh,
        ),
        _ => reports(data),
      },
    );
  }
}

class _StudentData {
  const _StudentData({
    this.summary = const {},
    this.history = const [],
    this.events = const [],
    this.recaps = const [],
    this.exams = const [],
    this.announcements = const [],
    this.notifications = const [],
    this.recent = const [],
    this.unread = 0,
  });
  final db.Row summary;
  final int unread;
  final List<db.Row> history,
      events,
      exams,
      announcements,
      notifications,
      recent,
      recaps;
}

class _Section extends StatelessWidget {
  const _Section(this.label, {this.action});
  final String label;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
      ),
      ?action,
    ],
  );
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow(
    this.label,
    this.tally, {
    this.displayPercentage,
    this.flat = false,
  });
  final String label;
  final AttendanceCount tally;
  final double? displayPercentage;
  final bool flat;
  @override
  Widget build(BuildContext context) {
    final progress = displayPercentage ?? tally.percentage;
    final child = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              db.percentage(progress),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _MotionProgress(progress),
        const SizedBox(height: 6),
        Text(
          '${tally.total} conducted · ${tally.attended} attended · ${tally.missed} missed',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
    return flat ? child : Panel(child: child);
  }
}

class _AttendanceHero extends StatelessWidget {
  const _AttendanceHero(
    this.tally,
    this.target, {
    this.action,
    this.label = 'Overall attendance',
  });
  final String label;
  final AttendanceCount tally;
  final int target;
  final VoidCallback? action;
  @override
  Widget build(BuildContext context) {
    final progress = tally.percentage;
    final ringColor = progress == null
        ? lilac
        : progress * 100 >= target
        ? mint
        : peach;
    return GradientPanel(
      colors: const [Color(0xff174553), Color(0xff176452)],
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: Color(0xffe1f8f1),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  tally.standing(target),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${tally.attended} attended of ${tally.total} conducted · ${db.percentage(target / 100)} required',
                  style: const TextStyle(color: Color(0xffe1f8f1)),
                ),
                if (action != null)
                  TextButton(
                    onPressed: action,
                    style: TextButton.styleFrom(foregroundColor: mint),
                    child: const Text('Explore subject attendance'),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 100,
            height: 100,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: (progress ?? 0) / 100),
                    duration: motion(context, 780),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, _) => CircularProgressIndicator(
                      value: value,
                      strokeWidth: 8,
                      strokeCap: StrokeCap.round,
                      backgroundColor: Colors.white24,
                      color: ringColor,
                      semanticsLabel: label,
                      semanticsValue: db.percentage(progress),
                    ),
                  ),
                ),
                Text(
                  db.percentage(progress),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Trend extends StatelessWidget {
  const _Trend(this.weeks);
  final List<db.Row> weeks;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Weekly attendance trend',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
      ),
      const SizedBox(height: 10),
      if (weeks.isEmpty) const Text('No conducted sessions in this period.'),
      for (final week in weeks)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              SizedBox(
                width: 90,
                child: Text(db.displayDay(db.value(week, 'week'))),
              ),
              Expanded(
                child: _MotionProgress(db.count(week).percentage, tone: 1),
              ),
              const SizedBox(width: 8),
              Text(db.percentage(db.count(week).percentage)),
            ],
          ),
        ),
    ],
  );
}

class _MotionProgress extends StatelessWidget {
  const _MotionProgress(this.percent, {this.tone = 0});

  final double? percent;
  final int tone;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = accent(context, tone);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: ((percent ?? 0) / 100).clamp(0.0, 1.0)),
      duration: motion(context, 600),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) => LinearProgressIndicator(
        value: value,
        backgroundColor: background,
        color: foreground,
        minHeight: 8,
        borderRadius: BorderRadius.circular(12),
        semanticsValue: db.percentage(percent),
      ),
    );
  }
}

class ExportActions extends StatelessWidget {
  const ExportActions({
    required this.name,
    required this.heading,
    required this.headers,
    required this.entries,
    super.key,
  });
  final String name, heading;
  final List<String> headers;
  final List<List<String>> entries;
  Future<void> export(BuildContext context, bool pdf) async {
    try {
      if (pdf) {
        await exportPdf(name, heading, headers, entries);
      } else {
        await exportCsv(name, headers, entries);
      }
    } catch (error) {
      if (context.mounted) toast(context, db.userError(error));
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 9,
    runSpacing: 8,
    children: [
      OutlinedButton.icon(
        onPressed: entries.isEmpty ? null : () => export(context, false),
        icon: const Icon(Icons.download),
        label: const Text('Export CSV'),
      ),
      OutlinedButton.icon(
        onPressed: entries.isEmpty ? null : () => export(context, true),
        icon: const Icon(Icons.picture_as_pdf_outlined),
        label: const Text('Export PDF'),
      ),
    ],
  );
}

class InboxPage extends StatefulWidget {
  const InboxPage(this.repo, {super.key});
  final db.AttendxRepository repo;
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  late Future<List<db.Row>> data = fetch();
  late RealtimeChannel updates;
  bool announcements = false, unreadOnly = false;
  final reading = <String>{};

  @override
  void initState() {
    super.initState();
    updates = widget.repo.client
        .channel('inbox-${identityHashCode(this)}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'student_id',
            value: widget.repo.client.auth.currentUser!.id,
          ),
          callback: (_) {
            if (mounted && !announcements) unawaited(reload());
          },
        )
        .subscribe();
  }

  int inboxLimit = 250;
  Future<List<db.Row>> fetch() => widget.repo.list(
    announcements ? 'announcements' : 'notifications',
    order: 'created_at',
    descending: true,
    max: inboxLimit,
  );
  Future<void> reload() async {
    if (!mounted) return;
    final next = fetch();
    setState(() {
      data = next;
    });
    try {
      await next;
    } catch (_) {}
  }

  @override
  void dispose() {
    unawaited(widget.repo.client.removeChannel(updates));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AsyncContent(
    key: ValueKey(announcements),
    future: data,
    retry: reload,
    loadingScene: LoadingScene.inbox,
    builder: (items) {
      final unread = announcements
          ? const <db.Row>[]
          : items.where((row) => row['read_at'] == null).toList();
      final visible = !announcements && unreadOnly ? unread : items;
      return PageBody(
        onRefresh: reload,
        children: [
          const PageTitle('Inbox'),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Notifications')),
                ButtonSegment(value: true, label: Text('Announcements')),
              ],
              selected: {announcements},
              onSelectionChanged: (values) {
                announcements = values.first;
                unawaited(reload());
              },
            ),
          ),
          if (!announcements)
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                selected: unreadOnly,
                label: Text('Unread only (${unread.length})'),
                onSelected: (value) => setState(() => unreadOnly = value),
              ),
            ),
          if (items.length >= inboxLimit)
            OutlinedButton.icon(
              onPressed: () {
                inboxLimit += 250;
                unawaited(reload());
              },
              icon: const Icon(Icons.history),
              label: const Text('Load older messages'),
            ),
          if (visible.isEmpty)
            EmptyMessage(
              !announcements && unreadOnly
                  ? 'You have no unread notifications.'
                  : 'There are no messages here.',
            ),
          for (final row in visible)
            Panel(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  announcements || row['read_at'] != null
                      ? Icons.mail_outline
                      : Icons.mark_email_unread_outlined,
                ),
                title: Text(db.value(row, 'title')),
                subtitle: Text(db.value(row, 'body')),
                trailing: !announcements && row['read_at'] == null
                    ? IconButton(
                        tooltip: 'Mark as read',
                        icon: const Icon(Icons.done),
                        onPressed: reading.contains(db.value(row, 'id'))
                            ? null
                            : () => markRead(db.value(row, 'id')),
                      )
                    : null,
              ),
            ),
        ],
      );
    },
  );

  Future<void> markRead(String id) async {
    if (id.isEmpty || reading.contains(id)) return;
    setState(() => reading.add(id));
    try {
      await widget.repo.call('read_notification', {'notification_key': id});
      if (mounted && !announcements) await reload();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => reading.remove(id));
    }
  }
}

class _Profile extends StatefulWidget {
  const _Profile(this.repo, this.profile, this.push);
  final db.AttendxRepository repo;
  final db.Row profile;
  final PushRegistration push;
  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  late final name = TextEditingController(
    text: db.value(widget.profile, 'full_name'),
  );
  bool saving = false;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function() action, String success) async {
    setState(() => saving = true);
    try {
      await action();
      if (mounted) toast(context, success);
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  late final placements = Future.wait([
    widget.repo.list('branches', order: 'name'),
    widget.repo.list('lab_groups', order: 'name'),
  ]);

  Future<void> requestPlacement() async {
    try {
      final options = await placements;
      if (!mounted) return;
      final data = await editFields(
        context,
        'Request a placement change',
        [
          FieldSpec(
            'branch_key',
            'Branch',
            kind: FieldKind.choice,
            required: true,
            choices: {
              for (final row in options[0].where((r) => r['active'] == true))
                db.value(row, 'id'): db.value(row, 'name'),
            },
          ),
          FieldSpec(
            'group_key',
            'Lab group',
            kind: FieldKind.choice,
            required: true,
            choices: {
              for (final row in options[1].where((r) => r['active'] == true))
                db.value(row, 'id'): db.value(row, 'name'),
            },
          ),
        ],
        initial: {
          'branch_key': widget.profile['branch_id'],
          'group_key': widget.profile['lab_group_id'],
        },
        action: 'Send request',
      );
      if (mounted && data != null) {
        await run(
          () => widget.repo.call('student_request_placement', data),
          'Placement request sent to your administrator.',
        );
      }
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    }
  }

  Future<void> changePassword() async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change password'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: StudentPasswordForm(
            widget.repo,
            onChanged: () async {
              if (context.mounted) Navigator.pop(context, true);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (changed == true && mounted) {
      final messenger = ScaffoldMessenger.of(context);
      await widget.repo.client.auth.signOut(scope: SignOutScope.local);
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Password updated. Sign in again with the new password.',
          ),
        ),
      );
    }
  }

  Future<void> profileSignOut() async {
    try {
      await widget.push.detach();
    } catch (_) {}
    await widget.repo.client.auth.signOut(scope: SignOutScope.local);
  }

  @override
  Widget build(BuildContext context) => PageBody(
    children: [
      const PageTitle('Profile'),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: name,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Full name'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('College ID'),
              subtitle: Text(db.value(widget.profile, 'enrollment')),
            ),
            FutureBuilder<List<List<db.Row>>>(
              future: placements,
              builder: (context, snapshot) {
                final data = snapshot.data;
                if (data == null) {
                  return snapshot.hasError
                      ? const Text('Placement details are unavailable.')
                      : const AttendxLoading(
                          LoadingScene.people,
                          label: 'Loading placement details',
                          compact: true,
                        );
                }
                String label(int index, String key) => db.value(
                  data[index].firstWhere(
                    (row) => row['id'] == widget.profile[key],
                    orElse: () => {},
                  ),
                  'name',
                  '—',
                );
                return Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    StatusTag(label(0, 'branch_id')),
                    StatusTag(label(1, 'lab_group_id')),
                    StatusTag(db.value(widget.profile, 'status')),
                  ],
                );
              },
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: saving ? null : requestPlacement,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Request branch or lab group change'),
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: saving
                    ? null
                    : () {
                        if (name.text.trim().length < 2) {
                          toast(context, 'Enter your full name.');
                          return;
                        }
                        run(
                          () => widget.repo.call('update_my_name', {
                            'new_name': name.text.trim(),
                          }),
                          'Profile updated.',
                        );
                      },
                child: const Text('Save name'),
              ),
            ),
          ],
        ),
      ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Account security',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: saving ? null : changePassword,
                  icon: const Icon(Icons.lock_outline),
                  label: const Text('Change password'),
                ),
                TextButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          if (await confirm(
                            context,
                            'Sign out?',
                            'You can sign back in with your college ID and password.',
                            'Sign out',
                          )) {
                            try {
                              await profileSignOut();
                            } catch (error) {
                              if (context.mounted) {
                                toast(context, db.userError(error));
                              }
                            }
                          }
                        },
                  icon: const Icon(Icons.logout),
                  label: const Text('Sign out'),
                ),
              ],
            ),
          ],
        ),
      ),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Mobile push notifications',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: saving
                      ? null
                      : () async {
                          setState(() => saving = true);
                          try {
                            final enabled = await widget.push.enable();
                            if (context.mounted) {
                              toast(
                                context,
                                enabled
                                    ? 'Push notifications enabled.'
                                    : 'Push is unavailable or permission was declined.',
                              );
                            }
                          } catch (error) {
                            if (context.mounted) {
                              toast(context, db.userError(error));
                            }
                          } finally {
                            if (mounted) setState(() => saving = false);
                          }
                        },
                  child: const Text('Enable push'),
                ),
                OutlinedButton(
                  onPressed: saving
                      ? null
                      : () => run(
                          widget.push.detach,
                          'Push notifications disabled.',
                        ),
                  child: const Text('Disable push'),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}
