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
import '../core/offline_cache.dart';
import '../core/student_password.dart';
import '../admin/forms.dart';
import 'student_planner.dart';

class StudentPage extends StatefulWidget {
  const StudentPage({
    required this.repo,
    required this.index,
    required this.profile,
    required this.settings,
    required this.open,
    this.semesters = const [],
    this.semester,
    this.semesterNo = 1,
    this.bootOffline = false,
    this.showRecap = false,
    this.onSemester,
    this.onSemesterNo,
    super.key,
  });
  final db.AttendxRepository repo;
  final int index;
  final db.Row profile, settings;
  final ValueChanged<int> open;
  final List<db.Row> semesters;
  final db.Row? semester;
  final int semesterNo;
  final bool bootOffline;
  final bool showRecap;
  final ValueChanged<db.Row>? onSemester;
  final ValueChanged<int>? onSemesterNo;
  @override
  State<StudentPage> createState() => _StudentPageState();
}

class _StudentPageState extends State<StudentPage> with WidgetsBindingObserver {
  late final clock = db.CollegeClock(db.value(widget.settings, 'timezone'));
  late final planner = StudentPlanner(widget.repo);
  db.Row? _wsSemester;
  late DateTime start =
      termStart ?? clock.now().subtract(const Duration(days: 30));
  late DateTime end = boundTerm(clock.now());
  DateTime? get termStart => DateTime.tryParse(
    db.value(_wsSemester ?? widget.semester ?? const {}, 'starts_on'),
  );
  DateTime? get termEnd => DateTime.tryParse(
    db.value(
      _wsSemester ?? widget.semester ?? const {},
      _wsSemester != null ? 'effective_end_on' : 'ends_on',
    ),
  );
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

  int get target => db.number(widget.settings, 'threshold_bps');
  String? subject, component, status, kind;
  DateTime? calendarDay, timetableDay, historyMonth;
  void setPeriod(DateTime first, DateTime last, [String? preset]) {
    start = boundTerm(first);
    end = boundTerm(last);
    calendarDay = null;
    historyMonth = null;
    reportPreset = preset;
    if (mounted) setState(() {});
  }

  bool showCombined = false, checkInOnly = false;
  String? timetableKind;
  String? expandedSession, reportPreset;
  late Future<_StudentData> request = load();
  DateTime? _lastResumedRefresh;
  final marking = <String>{};
  final Set<String> _autoReadIds = {};
  final Set<String> _deletedNoticeIds = {};
  bool _noticesMarkedLocally = false;

  Future<void> _deleteNotice(String id) async {
    if (id.isEmpty) return;
    setState(() => _deletedNoticeIds.add(id));
    try {
      await widget.repo.call('delete_notification', {'notification_key': id});
    } catch (e) {
      if (mounted) toast(context, db.userError(e));
    }
  }

  void _markVisibleNoticesRead(List<db.Row> notices) {
    final ids = [
      for (final n in notices)
        if (n['announcement_id'] == null &&
            n['read_at'] == null &&
            db.value(n, 'id').isNotEmpty &&
            !_autoReadIds.contains(db.value(n, 'id')))
          db.value(n, 'id'),
    ];
    if (ids.isEmpty) return;
    _autoReadIds.addAll(ids);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      setState(() => _noticesMarkedLocally = true);
      for (final id in ids) {
        try {
          await widget.repo.call('read_notification', {'notification_key': id});
        } catch (_) {}
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (widget.index == 5 || widget.index == 6) return;
    final now = DateTime.now();
    if (_lastResumedRefresh != null &&
        now.difference(_lastResumedRefresh!) < const Duration(seconds: 30)) {
      return;
    }
    _lastResumedRefresh = now;
    unawaited(refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  _StudentData _buildFromWorkspace(
    db.Row ws,
    DateTime now, {
    required bool offline,
    String? cachedAt,
  }) {
    final semInfo = db.record(ws['semester']);
    _wsSemester = semInfo;
    final todayKey = db.dayKey(now);
    final rawSessions = db.rows(ws['sessions']);
    final normalizedSessions = [
      for (final s in rawSessions)
        <String, dynamic>{
          ...s,
          'session_id': db.value(s, 'id'),
          'attendance_status': db.value(
            s,
            'effective_status',
            db.value(s, 'attendance_status', 'pending'),
          ),
          'locked': s['locked'] == true || s['source'] == 'admin',
        },
    ];
    final officialHolidays = [
      for (final h in db.rows(ws['official_holidays']))
        <String, dynamic>{
          ...h,
          'event_date': db.value(h, 'holiday_date'),
          'title': db.value(h, 'title', 'Holiday'),
          'kind': 'festival',
          'source': 'official',
          'locked': true,
        },
    ];
    final collegeEvents = [
      for (final e in db.rows(ws['college_events']))
        <String, dynamic>{...e, 'source': 'admin', 'locked': true},
    ];
    final studentEvents = [
      for (final e in db.rows(ws['student_events']))
        <String, dynamic>{...e, 'source': 'student', 'locked': false},
    ];
    final combinedEvents = [
      ...officialHolidays,
      ...collegeEvents,
      ...studentEvents,
    ]..sort((a, b) => db.value(a, 'event_date').compareTo(db.value(b, 'event_date')));

    final adminExams = [
      for (final ep in db.rows(ws['admin_exams']))
        <String, dynamic>{...ep, 'source': 'admin', 'locked': true},
    ];
    final studentExams = [
      for (final ep in db.rows(ws['student_exams']))
        <String, dynamic>{
          ...ep,
          'source': 'student',
          'locked': false,
          'exam_papers': [
            for (final paper in db.rows(ep['papers']))
              <String, dynamic>{
                ...paper,
                'subjects': {
                  'name': db.value(paper, 'subject_name'),
                  'code': db.value(paper, 'subject_code'),
                },
              },
          ],
        },
    ];

    final recent = normalizedSessions
        .where(
          (row) =>
              db.value(row, 'local_date').compareTo(todayKey) <= 0 &&
              db.value(row, 'attendance_status') != 'pending',
        )
        .toList();

    final summary = db.record(ws['summary']);
    final weekBuckets = <String, ({int total, int attended})>{};
    for (final s in normalizedSessions.where((r) => r['counted'] == true)) {
      final d = DateTime.tryParse(db.value(s, 'local_date'));
      if (d == null) continue;
      final mon = d.subtract(Duration(days: d.weekday - 1));
      final wKey = db.dayKey(mon);
      final cur = weekBuckets[wKey] ?? (total: 0, attended: 0);
      weekBuckets[wKey] = (
        total: cur.total + 1,
        attended: cur.attended + (s['attendance_status'] == 'present' ? 1 : 0),
      );
    }
    final weeks = [
      for (final entry in weekBuckets.entries.toList()
        ..sort((a, b) => a.key.compareTo(b.key)))
        {'week': entry.key, 'total': entry.value.total, 'attended': entry.value.attended},
    ];
    final enrichedSummary = <String, dynamic>{...summary, 'weeks': weeks};

    return _StudentData(
      summary: enrichedSummary,
      history: normalizedSessions,
      events: combinedEvents,
      exams: [...adminExams, ...studentExams]
        ..sort((a, b) => db.value(a, 'starts_on').compareTo(db.value(b, 'starts_on'))),
      notifications: db.rows(ws['notifications']),
      recent: recent,
      unread: db.number(ws, 'unread'),
      semesterInfo: semInfo,
      semesters: db.rows(ws['semesters']),
      subjects: db.rows(ws['subjects']),
      weeklySlots: db.rows(ws['weekly_slots']),
      deletionRequest: ws['deletion_request'] is Map
          ? db.record(ws['deletion_request'])
          : null,
      offline: offline,
      cachedAt: cachedAt,
    );
  }

  Future<_StudentData> load() async {
    final now = clock.now();
    final repo = widget.repo;
    final uid = repo.client.auth.currentUser?.id ?? '';
    if (widget.index == 8) {
      try {
        final items = await repo.list(
          'semester_recaps',
          select: 'report,semesters(id,title,starts_on,ends_on,closed_at)',
        );
        items.sort(
          (a, b) => db
              .value(db.record(b['semesters']), 'ends_on')
              .compareTo(db.value(db.record(a['semesters']), 'ends_on')),
        );
        return _StudentData(recaps: items, offline: widget.bootOffline);
      } catch (error) {
        if (db.isOfflineError(error)) {
          return const _StudentData(recaps: [], offline: true);
        }
        rethrow;
      }
    }
    try {
      final ws = await planner.workspaceOverview(widget.semesterNo, now);
      await OfflineCache.saveWorkspace(uid, widget.semesterNo, ws);
      return _buildFromWorkspace(ws, now, offline: widget.bootOffline);
    } catch (error) {
      if (db.isOfflineError(error)) {
        final cached = await OfflineCache.loadWorkspace(uid, widget.semesterNo);
        if (cached != null) {
          return _buildFromWorkspace(
            cached.$1,
            now,
            offline: true,
            cachedAt: cached.$2,
          );
        }
      }
      rethrow;
    }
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
    final key = db.value(row, 'id', db.value(row, 'session_id'));
    final isPersonal = row['source'] == 'student' && row['locked'] != true;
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
      if (isPersonal) {
        await planner.markPersonalAttendance(key, choice);
      } else {
        await widget.repo.call('student_set_attendance', {
          'session_key': key,
          'new_status': choice,
        });
      }
      if (mounted) toast(context, 'Attendance updated.');
      await refresh();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => marking.remove(key));
    }
  }

  Future<void> togglePersonalCancel(db.Row row) async {
    final key = db.value(row, 'id');
    final cancelled = row['state'] == 'cancelled';
    if (marking.contains(key) || !mounted) return;
    final ok = await confirm(
      context,
      cancelled ? 'Restore class?' : 'Cancel this class?',
      cancelled
          ? 'Put ${db.value(row, 'subject_name')} back on your personal schedule.'
          : 'Cancelled classes are excluded from conducted totals and attendance percentages.',
      cancelled ? 'Restore' : 'Cancel class',
    );
    if (!ok || !mounted) return;
    setState(() => marking.add(key));
    try {
      await planner.cancelSession(
        key,
        cancel: !cancelled,
        reason: cancelled ? null : 'Class cancelled',
      );
      if (mounted) {
        toast(context, cancelled ? 'Class restored.' : 'Class cancelled.');
      }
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

  Future<void> classProjection(db.Row row, _StudentData data) async {
    final code = db.value(row, 'subject_code').toUpperCase();
    final subject = data.subjects
        .where((course) => db.value(course, 'code').toUpperCase() == code)
        .firstOrNull;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(db.value(row, 'subject_name')),
        scrollable: true,
        content: Builder(
          builder: (context) {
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
            ].contains(row['attendance_status']) || row['exam_excluded'] == true;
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
      : db.value(row, 'attendance_status', 'pending');

  Widget session(
    db.Row row, {
    required _StudentData data,
    bool compact = false,
  }) {
    final key = db.value(row, 'session_id', db.value(row, 'id'));
    final isLocked = row['locked'] == true || row['source'] == 'admin';
    final isPersonal = row['source'] == 'student' && !isLocked;
    final expanded = !compact || expandedSession == key;
    final paused = row['exam_excluded'] == true;
    final isToday = row['local_date'] == db.dayKey(clock.now());
    final startTime = row['start_time'] != null
        ? db.value(row, 'start_time')
        : clock.time(db.value(row, 'starts_at'));
    final endTime = row['end_time'] != null
        ? db.value(row, 'end_time')
        : clock.time(db.value(row, 'ends_at'));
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
            title: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  db.value(row, 'subject_name'),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                if (isLocked) const AdminFinalBadge(),
              ],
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
                onPressed: () => classProjection(row, data),
                icon: const Icon(Icons.insights_outlined),
                label: const Text('Class projection'),
              ),
            ),
          if (expanded && !data.offline)
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (row['can_mark'] == true) ...[
                  if (row['attendance_status'] != 'present')
                    FilledButton.tonalIcon(
                      onPressed: marking.contains(key)
                          ? null
                          : () => mark(row, 'present'),
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Mark present'),
                    ),
                  if (row['attendance_status'] != 'absent')
                    TextButton(
                      onPressed: marking.contains(key)
                          ? null
                          : () => mark(row, 'absent'),
                      child: const Text('Mark absent'),
                    ),
                ],
                if (isPersonal &&
                    !paused &&
                    !['holiday'].contains(row['attendance_status']))
                  TextButton.icon(
                    onPressed: marking.contains(key)
                        ? null
                        : () => togglePersonalCancel(row),
                    icon: Icon(
                      row['state'] == 'cancelled'
                          ? Icons.undo_rounded
                          : Icons.event_busy_outlined,
                    ),
                    label: Text(
                      row['state'] == 'cancelled' ? 'Restore class' : 'Cancel class',
                    ),
                  ),
                if (!isPersonal &&
                    row['can_mark'] != true &&
                    !paused &&
                    row['attendance_credited'] != true &&
                    widget.semester?['closed_at'] == null &&
                    db.value(row, 'local_date').compareTo(db.dayKey(clock.now())) < 0 &&
                    !['cancelled', 'holiday'].contains(row['attendance_status']))
                  TextButton.icon(
                    onPressed: marking.contains(key)
                        ? null
                        : () => requestCorrection(row),
                    icon: const Icon(Icons.edit_calendar_outlined),
                    label: const Text('Request correction'),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  List<Widget> dayList(
    _StudentData data,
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
        if (DateTime.tryParse(day)?.weekday == DateTime.sunday)
          const Panel(
            padding: 13,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.weekend_outlined),
              title: Text('Sunday'),
              subtitle: Text('Automatic weekly holiday · Non-class day'),
              trailing: StatusTag('holiday'),
            ),
          ),
        for (final event in events.where((event) => event['event_date'] == day))
          Panel(
            padding: 13,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_busy_outlined),
              title: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(db.value(event, 'title')),
                  if (event['locked'] == true) const AdminFinalBadge(),
                ],
              ),
              subtitle: Text(db.value(event, 'description')),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusTag(db.value(event, 'kind', 'holiday')),
                  if (event['locked'] != true && !data.offline)
                    IconButton(
                      tooltip: 'Remove event',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        try {
                          await planner.removeEvent(db.value(event, 'id'));
                          if (mounted) toast(context, 'Removed.');
                          await refresh();
                        } catch (e) {
                          if (mounted) toast(context, db.userError(e));
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
        for (final row in history.where((row) => row['local_date'] == day))
          if (compact)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TimelineMarker(
                  row['start_time'] != null
                      ? db.value(row, 'start_time')
                      : clock.time(db.value(row, 'starts_at')),
                ),
                const SizedBox(height: 6),
                session(row, data: data, compact: true),
              ],
            )
          else
            session(row, data: data),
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
    final date = DateFormat('EEEE, d MMMM yyyy').format(now);
    final upcomingLabel = now.weekday == DateTime.sunday
        ? 'Sunday · Holiday'
        : nextRow == null
        ? (activeToday ? 'No more classes today' : 'None scheduled')
        : next!.underway
        ? 'In progress'
        : nextDay == today
        ? 'Next class today · ${db.value(nextRow, 'start_time', clock.time(db.value(nextRow, 'starts_at')))}'
        : 'Next class · ${db.displayDay(nextDay!)} · ${db.value(nextRow, 'start_time', clock.time(db.value(nextRow, 'starts_at')))}';
    final personalSubjects = data.subjects
        .where((s) => s['locked'] != true)
        .toList();
    final visibleNotices = data.notifications
        .where(
          (item) =>
              item['announcement_id'] == null &&
              !_deletedNoticeIds.contains(db.value(item, 'id')),
        )
        .take(5)
        .toList();
    final unreadCount = _noticesMarkedLocally ? 0 : data.unread;
    if (!data.offline) {
      _markVisibleNoticesRead(visibleNotices);
    }

    return PageBody(
      onRefresh: refresh,
      children: [
        if (data.offline)
          ToneBanner(
            icon: Icons.wifi_off_rounded,
            tone: 3,
            title: 'Offline mode',
            message:
                'Showing saved Semester ${widget.semesterNo} schedule and attendance. Reconnect to sync changes.',
          ),
        if (data.deletionRequest != null)
          ToneBanner(
            icon: Icons.delete_forever_outlined,
            tone: 2,
            title: 'Account deletion scheduled (48h grace period)',
            message:
                'Scheduled for deletion on ${db.displayDay(db.value(data.deletionRequest!, 'scheduled_delete_at').split('T').first)}. Open Delete Account to cancel within 48 hours.',
          ),
        WorkspaceHero(
          title:
              'Hi, ${db.value(widget.profile, 'full_name').split(' ').first}',
          date: '$date · Sem ${widget.semesterNo}',
          actionLabel: 'Open timetable',
          actionIcon: Icons.calendar_month_outlined,
          onAction: () => widget.open(1),
        ),
        WorkspaceColumns(
          primary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Section(
                'Today’s timetable',
                action: TextButton.icon(
                  onPressed: () => widget.open(5),
                  icon: Badge(
                    isLabelVisible: unreadCount > 0,
                    label: Text('$unreadCount'),
                    child: const Icon(Icons.notifications_none),
                  ),
                  label: const Text('Notices'),
                ),
              ),
              ToneBanner(
                icon: Icons.schedule_rounded,
                title: nextRow == null
                    ? upcomingLabel
                    : db.value(nextRow, 'subject_name'),
                message: nextRow == null ? date : upcomingLabel,
                tone: 3,
              ),
              const SizedBox(height: 12),
              if (pendingCheckIns.isNotEmpty) ...[
                ToneBanner(
                  icon: Icons.fact_check_outlined,
                  tone: 0,
                  title:
                      'Mark attendance in all scheduled subjects (${pendingCheckIns.length})',
                  message: pendingCheckIns
                      .map((r) => db.value(r, 'subject_name'))
                      .toSet()
                      .join(' · '),
                ),
                const SizedBox(height: 10),
              ],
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
                  'No open check-ins remaining today.',
                  icon: Icons.task_alt_outlined,
                ),
              if (classes.isEmpty)
                EmptyMessage(
                  now.weekday == DateTime.sunday
                      ? 'Today is Sunday (holiday).'
                      : 'No classes scheduled today.',
                ),
              for (final row in visibleClasses)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TimelineMarker(
                        row['start_time'] != null
                            ? db.value(row, 'start_time')
                            : clock.time(db.value(row, 'starts_at')),
                      ),
                      const SizedBox(height: 6),
                      session(row, data: data),
                    ],
                  ),
                ),
            ],
          ),
          secondary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _AttendanceHero(tally, target, action: () => widget.open(2)),
              const SizedBox(height: 12),
              Panel(
                padding: 14,
                tone: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const PageTitle('Quick actions'),
                    if (totalCheckIns > 0) ...[
                      Text(
                        '$completedCheckIns of $totalCheckIns open check-ins recorded',
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: LinearProgressIndicator(
                          value: completedCheckIns / totalCheckIns,
                          minHeight: 6,
                          semanticsLabel: 'Open check-ins recorded',
                        ),
                      ),
                      const SizedBox(height: 9),
                    ],
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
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
                        if (!data.offline) ...[
                          FilledButton.tonalIcon(
                            onPressed: () async {
                              if (personalSubjects.isEmpty) {
                                toast(
                                  context,
                                  'Add a subject first on Subjects.',
                                );
                                widget.open(2);
                                return;
                              }
                              if (await showSingleClassDialog(
                                context,
                                planner,
                                widget.semesterNo,
                                personalSubjects,
                                now,
                              )) {
                                await refresh();
                              }
                            },
                            icon: const Icon(Icons.add_circle_outline),
                            label: const Text('Add class'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              if (personalSubjects.isEmpty) {
                                toast(
                                  context,
                                  'Add a subject first on Subjects.',
                                );
                                widget.open(2);
                                return;
                              }
                              if (await showWeeklySlotDialog(
                                context,
                                planner,
                                widget.semesterNo,
                                personalSubjects,
                                now,
                              )) {
                                await refresh();
                              }
                            },
                            icon: const Icon(Icons.repeat),
                            label: const Text('Weekly slot'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              if (await showStudentEventDialog(
                                context,
                                planner,
                                widget.semesterNo,
                                now,
                              )) {
                                await refresh();
                              }
                            },
                            icon: const Icon(Icons.celebration_outlined),
                            label: const Text('Mark holiday'),
                          ),
                        ],
                        OutlinedButton.icon(
                          onPressed: () => widget.open(7),
                          icon: const Icon(Icons.assignment_outlined),
                          label: const Text('Exams'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => widget.open(4),
                          icon: const Icon(Icons.query_stats_outlined),
                          label: const Text('Reports'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _Section(
          'Notices',
          action: TextButton(
            onPressed: () => widget.open(5),
            child: const Text('All notices'),
          ),
        ),
        if (visibleNotices.isEmpty) const EmptyMessage('No notices right now.'),
        for (final row in visibleNotices)
          Dismissible(
            key: ValueKey('home-notice-${db.value(row, 'id')}'),
            direction: DismissDirection.horizontal,
            background: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.centerLeft,
              child: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
            secondaryBackground: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.centerRight,
              child: Icon(
                Icons.delete_outline,
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
            onDismissed: (_) => _deleteNotice(db.value(row, 'id')),
            child: Panel(
              padding: 13,
              child: ListTile(
                dense: true,
                title: Text(db.value(row, 'title')),
                subtitle: Text(db.value(row, 'body')),
              ),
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
    final personalSubjects = data.subjects
        .where((s) => s['locked'] != true)
        .toList();
    bool canStep(int amount) {
      final next = monday.add(Duration(days: 7 * amount));
      return !(termStart != null &&
              next.add(const Duration(days: 6)).isBefore(termStart!)) &&
          !(termEnd != null && next.isAfter(termEnd!));
    }

    void step(int amount) {
      calendarDay = monday.add(Duration(days: 7 * amount));
      timetableDay = boundTerm(calendarDay!);
      if (mounted) setState(() {});
    }

    const weekdayNames = {
      1: 'Mon',
      2: 'Tue',
      3: 'Wed',
      4: 'Thu',
      5: 'Fri',
      6: 'Sat',
    };

    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Weekly timetable',
          subtitle: 'Semester ${widget.semesterNo} · Sundays & festivals excluded automatically',
          action: !data.offline
              ? FilledButton.tonalIcon(
                  onPressed: () async {
                    if (personalSubjects.isEmpty) {
                      toast(context, 'Add a subject first on Subjects.');
                      widget.open(2);
                      return;
                    }
                    if (await showSingleClassDialog(
                      context,
                      planner,
                      widget.semesterNo,
                      personalSubjects,
                      focused,
                    )) {
                      await refresh();
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add class'),
                )
              : null,
        ),
        if (!data.offline)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  if (personalSubjects.isEmpty) {
                    toast(context, 'Add a subject first on Subjects.');
                    widget.open(2);
                    return;
                  }
                  if (await showWeeklySlotDialog(
                    context,
                    planner,
                    widget.semesterNo,
                    personalSubjects,
                    now,
                  )) {
                    await refresh();
                  }
                },
                icon: const Icon(Icons.repeat),
                label: const Text('Add weekly class (Mon–Sat)'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  if (await showStudentEventDialog(
                    context,
                    planner,
                    widget.semesterNo,
                    focused,
                  )) {
                    await refresh();
                  }
                },
                icon: const Icon(Icons.event_available_outlined),
                label: const Text('Add event / holiday'),
              ),
            ],
          ),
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
                          final holiday =
                              day.weekday == DateTime.sunday ||
                              data.events.any((item) => item['event_date'] == dayKey);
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
        for (final period in dayExams) examPanel(period, data: data, date: key),
        if (daySessions.isEmpty &&
            dayEvents.isEmpty &&
            dayExams.isEmpty &&
            focused.weekday != DateTime.sunday)
          const EmptyMessage('No classes, holidays or exams on this day.'),
        if (daySessions.isNotEmpty ||
            dayEvents.isNotEmpty ||
            focused.weekday == DateTime.sunday)
          ...dayList(
            data,
            visibleSessions,
            dayEvents,
            showDate: false,
            compact: true,
          ),
        if (data.weeklySlots.isNotEmpty) ...[
          const _Section('My repeating weekly slots (Mon–Sat)'),
          for (final ws in data.weeklySlots)
            Panel(
              padding: 12,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.repeat),
                title: Text(
                  '${weekdayNames[ws['weekday']] ?? ''} · ${db.value(ws, 'subject_name')}',
                ),
                subtitle: Text(
                  '${db.value(ws, 'start_time').substring(0, 5)}–${db.value(ws, 'end_time').substring(0, 5)} · ${db.value(ws, 'location')}',
                ),
                trailing: data.offline
                    ? null
                    : IconButton(
                        tooltip: 'Stop weekly slot',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          try {
                            await planner.deleteWeeklySlot(db.value(ws, 'id'));
                            if (mounted) toast(context, 'Weekly slot stopped.');
                            await refresh();
                          } catch (e) {
                            if (mounted) toast(context, db.userError(e));
                          }
                        },
                      ),
              ),
            ),
        ],
      ],
    );
  }

  bool examContains(db.Row period, String day) =>
      db.value(period, 'starts_on').compareTo(day) <= 0 &&
      db.value(period, 'ends_on').compareTo(day) >= 0;

  Widget examPanel(db.Row period, {required _StudentData data, String? date}) {
    final isLocked = period['locked'] == true || period['source'] == 'admin';
    final first = db.value(period, 'starts_on'),
        last = db.value(period, 'ends_on');
    final range = first == last
        ? db.displayDay(first)
        : '${db.displayDay(first)} – ${db.displayDay(last)}';
    final notes = db.value(period, 'details');
    final examKind = db.value(period, 'exam_kind', 'other');
    final kindLabel = switch (examKind) {
      'end_sem' => 'End-Sem',
      'mid_sem' => 'Mid-Sem',
      _ => 'Exam',
    };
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
            title: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  db.value(period, 'title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                StatusTag(kindLabel),
                if (isLocked) const AdminFinalBadge(),
              ],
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
              trailing: !isLocked && !data.offline
                  ? IconButton(
                      tooltip: 'Remove paper',
                      icon: const Icon(Icons.close),
                      onPressed: () async {
                        try {
                          await planner.deleteExamPaper(db.value(paper, 'id'));
                          if (mounted) toast(context, 'Paper removed.');
                          await refresh();
                        } catch (e) {
                          if (mounted) toast(context, db.userError(e));
                        }
                      },
                    )
                  : null,
            ),
          if (!isLocked && !data.offline)
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    if (await showStudentExamPaperDialog(
                      context,
                      planner,
                      period,
                      data.subjects,
                    )) {
                      await refresh();
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add paper'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    if (await confirm(
                      context,
                      'Remove exam period?',
                      'Future class schedules will no longer treat these dates as exams.',
                      'Remove',
                    )) {
                      try {
                        await planner.deleteExamPeriod(db.value(period, 'id'));
                        if (mounted) toast(context, 'Exam removed.');
                        await refresh();
                      } catch (e) {
                        if (mounted) toast(context, db.userError(e));
                      }
                    }
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove'),
                ),
              ],
            ),
          const Text(
            'Exam days do not count toward conducted attendance totals.',
          ),
        ],
      ),
    );
  }

  Widget exams(_StudentData data) {
    final endSemFirst = db.value(data.semesterInfo, 'end_sem_first_exam');
    final effEnd = db.value(data.semesterInfo, 'effective_end_on');
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Exams · Sem ${widget.semesterNo}',
          subtitle: 'Manage Mid-Sem, End-Sem & other exam dates',
          action: !data.offline
              ? FilledButton.tonalIcon(
                  onPressed: () async {
                    if (await showStudentExamPeriodDialog(
                      context,
                      planner,
                      widget.semesterNo,
                      clock.now(),
                    )) {
                      await refresh();
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add exam'),
                )
              : null,
        ),
        if (endSemFirst.isNotEmpty && effEnd.isNotEmpty)
          ToneBanner(
            icon: Icons.event_available_outlined,
            tone: 1,
            title: 'End-Sem cutoff rule active',
            message:
                'End-Sem exam starts ${db.displayDay(endSemFirst)}. Your last class day for Semester ${widget.semesterNo} is automatically set to ${db.displayDay(effEnd)}.',
          ),
        if (data.exams.isEmpty)
          const EmptyMessage('No exams published yet for this semester. Add Mid-Sem or End-Sem dates above.'),
        for (final period in data.exams) examPanel(period, data: data),
      ],
    );
  }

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
    final summaries = data.subjects;
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Subjects · Sem ${widget.semesterNo}',
          subtitle:
              'Attendance by total classes attended (Admin subjects locked as final)',
          action: !data.offline
              ? FilledButton.tonalIcon(
                  onPressed: () async {
                    if (await showStudentSubjectDialog(
                      context,
                      planner,
                      widget.semesterNo,
                    )) {
                      await refresh();
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Add subject'),
                )
              : null,
        ),
        if (summaries.isEmpty)
          const EmptyMessage(
            'Add your Semester subjects above or view official Admin subjects.',
          ),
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
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => showSubject(
                        data,
                        db.value(row, 'code'),
                        db.value(row, 'name'),
                        summaryRow: row,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '${db.value(row, 'code')} · ${db.value(row, 'name')}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 17,
                                ),
                              ),
                              if (row['locked'] == true) const AdminFinalBadge(),
                            ],
                          ),
                          const SizedBox(height: 8),
                          _ProgressRow(
                            'Class attendance',
                            db.count(row),
                            flat: true,
                          ),
                          Text(db.count(row).standing(target)),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: () => showCalculator(row),
                                icon: const Icon(Icons.insights_outlined),
                                label: const Text('Projections'),
                              ),
                              TextButton(
                                onPressed: () => showSubject(
                                  data,
                                  db.value(row, 'code'),
                                  db.value(row, 'name'),
                                  summaryRow: row,
                                ),
                                child: const Text('View attendance'),
                              ),
                            if (row['locked'] != true && !data.offline) ...[
                              TextButton(
                                onPressed: () async {
                                  if (await showStudentSubjectDialog(
                                    context,
                                    planner,
                                    widget.semesterNo,
                                    existing: row,
                                  )) {
                                    await refresh();
                                  }
                                },
                                child: const Text('Edit'),
                              ),
                              TextButton(
                                onPressed: () async {
                                  if (await confirm(
                                    context,
                                    'Remove subject?',
                                    'Unused subjects are deleted; subjects with attendance are archived.',
                                    'Remove',
                                  )) {
                                    try {
                                      await planner.removeSubject(
                                        db.value(row, 'id'),
                                      );
                                      if (mounted) toast(context, 'Removed.');
                                      await refresh();
                                    } catch (e) {
                                      if (mounted) {
                                        toast(context, db.userError(e));
                                      }
                                    }
                                  }
                                },
                                child: const Text('Remove'),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
      ],
    );
  }

  void showSubject(
    _StudentData data,
    String code,
    String label, {
    db.Row? summaryRow,
  }) {
    final entries = data.history
        .where(
          (row) =>
              db.value(row, 'subject_code').toUpperCase() == code.toUpperCase(),
        )
        .toList()
        .reversed
        .toList();
    final counted = entries.where((r) => r['counted'] == true).toList();
    final count = summaryRow != null
        ? db.count(summaryRow)
        : AttendanceCount(
            counted.length,
            counted.where((r) => r['attendance_status'] == 'present').length,
          );
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: SizedBox(
          width: 580,
          height: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Panel(
                tone: 0,
                padding: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      count.total == 0
                          ? 'No conducted classes yet'
                          : '${db.percentage(count.percentage)} (${count.attended} / ${count.total} present)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(count.standing(target)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: entries.isEmpty
                    ? const Center(
                        child: Text('No sessions in this semester yet.'),
                      )
                    : ListView.builder(
                        itemCount: entries.length,
                        itemBuilder: (context, index) {
                          final row = entries[index];
                          return ListTile(
                            title: Text(
                              db.displayDay(db.value(row, 'local_date')),
                            ),
                            subtitle: Text(db.titleCase(db.value(row, 'kind'))),
                            trailing: StatusTag(sessionStatus(row)),
                          );
                        },
                      ),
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
        if (mounted) setState(() {});
      },
    ),
  );

  Widget history(_StudentData data) {
    final month = historyMonth ?? DateTime(clock.now().year, clock.now().month);
    void shiftMonth(int offset) => setState(() {
      historyMonth = DateTime(month.year, month.month + offset);
      calendarDay = null;
    });
    final rangedSessions = data.history.where((row) {
      final d = db.value(row, 'local_date');
      if (calendarDay == null &&
          (d.compareTo(db.dayKey(start)) < 0 ||
              d.compareTo(db.dayKey(end)) > 0)) {
        return false;
      }
      if (subject != null &&
          db.value(row, 'subject_code').toUpperCase() != subject) {
        return false;
      }
      if (kind != null && db.value(row, 'kind') != kind) return false;
      if (status != null && db.value(row, 'attendance_status') != status) {
        return false;
      }
      return true;
    }).toList();
    final events = data.events.where((event) {
      final day = db.value(event, 'event_date');
      return (status == null || status == 'holiday') &&
          subject == null &&
          kind == null &&
          (calendarDay != null ||
              (day.compareTo(db.dayKey(start)) >= 0 &&
                  day.compareTo(db.dayKey(end)) <= 0));
    }).toList();
    final shown = calendarDay == null
        ? rangedSessions
        : rangedSessions
              .where((row) => row['local_date'] == db.dayKey(calendarDay!))
              .toList();
    final shownEvents = calendarDay == null
        ? events
        : events
              .where((row) => row['event_date'] == db.dayKey(calendarDay!))
              .toList();
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final leadingBlanks = DateTime(month.year, month.month, 1).weekday % 7;
    final currentYear = clock.now().year;
    final years = [
      for (var y = currentYear - 3; y <= currentYear + 3; y++) y,
    ];
    final monthNames = [
      for (var m = 1; m <= 12; m++) DateFormat('MMM').format(DateTime(2026, m)),
    ];
    final palette = Theme.of(context).colorScheme;
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'History & calendar · Sem ${widget.semesterNo}',
          subtitle: 'Sundays, holidays, and events',
          action: !data.offline
              ? FilledButton.tonalIcon(
                  onPressed: () async {
                    if (await showStudentEventDialog(
                      context,
                      planner,
                      widget.semesterNo,
                      calendarDay ?? clock.now(),
                    )) {
                      await refresh();
                    }
                  },
                  icon: const Icon(Icons.add),
                  label: const Text('Mark holiday'),
                )
              : null,
        ),
        rangeControls(),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            filter('Subject', subject, {
              for (final row in data.subjects)
                db.value(row, 'code').toUpperCase(): db.value(row, 'name'),
            }, (v) => subject = v),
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
                    onPressed: () => shiftMonth(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DropdownButton<int>(
                          value: month.month,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (var m = 1; m <= 12; m++)
                              DropdownMenuItem(
                                value: m,
                                child: Text(monthNames[m - 1]),
                              ),
                          ],
                          onChanged: (m) {
                            if (m != null) {
                              setState(() {
                                historyMonth = DateTime(month.year, m);
                                calendarDay = null;
                              });
                            }
                          },
                        ),
                        DropdownButton<int>(
                          value: years.contains(month.year)
                              ? month.year
                              : currentYear,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final y in years)
                              DropdownMenuItem(value: y, child: Text('$y')),
                          ],
                          onChanged: (y) {
                            if (y != null) {
                              setState(() {
                                historyMonth = DateTime(y, month.month);
                                calendarDay = null;
                              });
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next month',
                    onPressed: () => shiftMonth(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final wd in const [
                    'Sun',
                    'Mon',
                    'Tue',
                    'Wed',
                    'Thu',
                    'Fri',
                    'Sat',
                  ])
                    Expanded(
                      child: Center(
                        child: Text(
                          wd,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                  childAspectRatio: 1.05,
                ),
                itemCount: leadingBlanks + daysInMonth,
                itemBuilder: (context, idx) {
                  if (idx < leadingBlanks) return const SizedBox.shrink();
                  final dayNum = idx - leadingBlanks + 1;
                  final day = DateTime(month.year, month.month, dayNum);
                  final dayStr = db.dayKey(day);
                  final flags = data.history
                      .where((row) => row['local_date'] == dayStr)
                      .map((row) => sessionStatus(row))
                      .toSet();
                  final isHoliday =
                      day.weekday == DateTime.sunday ||
                      data.events.any((event) => event['event_date'] == dayStr);
                  if (isHoliday) flags.add('holiday');
                  final selected =
                      calendarDay != null && db.dayKey(calendarDay!) == dayStr;
                  final isToday = dayStr == db.dayKey(clock.now());
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(
                      () => calendarDay = selected ? null : day,
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: selected
                            ? palette.primary
                            : isHoliday
                            ? palette.surfaceContainerHighest
                            : palette.surfaceContainerLow,
                        border: isToday
                            ? Border.all(color: palette.primary, width: 1.5)
                            : null,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '$dayNum',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? palette.onPrimary
                                  : isHoliday
                                  ? palette.error
                                  : palette.onSurface,
                            ),
                          ),
                          if (flags.isNotEmpty)
                            Container(
                              width: 5,
                              height: 5,
                              margin: const EdgeInsets.only(top: 2),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: selected
                                    ? palette.onPrimary
                                    : isHoliday
                                    ? palette.error
                                    : palette.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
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
          '${shown.where((row) => row['attendance_status'] == 'present').length} present · ${shown.where((row) => row['attendance_status'] == 'absent').length} absent · ${shown.length} classes',
        ),
        if (shown.isEmpty &&
            shownEvents.isEmpty &&
            calendarDay?.weekday != DateTime.sunday)
          const EmptyMessage('No records match these filters.'),
        ...dayList(data, shown, shownEvents),
      ],
    );
  }

  Widget reports(_StudentData data) {
    final days = Duration(days: clock.now().weekday - 1);
    final now = clock.now();
    final ranged = data.history.where((row) {
      final d = db.value(row, 'local_date');
      return d.compareTo(db.dayKey(start)) >= 0 &&
          d.compareTo(db.dayKey(end)) <= 0;
    }).toList();
    final counted = ranged.where((r) => r['counted'] == true).toList();
    final selected = AttendanceCount(
      counted.length,
      counted.where((r) => r['attendance_status'] == 'present').length,
    );
    final perSubject = <String, ({String name, int total, int attended})>{};
    for (final s in counted) {
      final code = db.value(s, 'subject_code').toUpperCase();
      final prev = perSubject[code] ??
          (name: db.value(s, 'subject_name'), total: 0, attended: 0);
      perSubject[code] = (
        name: prev.name,
        total: prev.total + 1,
        attended: prev.attended + (s['attendance_status'] == 'present' ? 1 : 0),
      );
    }
    final subjects = [
      for (final e in perSubject.entries)
        {
          'name': e.value.name,
          'total': e.value.total,
          'attended': e.value.attended,
        },
    ]..sort(
        (a, b) => db.count(a).percentage!.compareTo(db.count(b).percentage!),
      );
    void chooseRange(String preset, DateTime date) {
      setPeriod(date, now, preset);
    }

    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Attendance reports · Sem ${widget.semesterNo}',
          subtitle: 'Class-wise attendance in the selected date range',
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
        _AttendanceHero(
          selected,
          target,
          label: 'Class-wise attendance in this period',
        ),
        AdaptiveTiles(
          minimum: 145,
          children: [
            Metric(
              'Present',
              '${selected.attended}',
              Icons.check_circle_outline,
              tone: 1,
            ),
            Metric(
              'Absent',
              '${selected.total - selected.attended}',
              Icons.cancel_outlined,
              tone: 2,
            ),
            Metric(
              'Classes counted',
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
        const _Section('Subject breakdown'),
        if (subjects.isEmpty)
          const EmptyMessage(
            'No subject attendance has been recorded for this period.',
          ),
        AdaptiveTiles(
          children: [
            for (final row in subjects)
              _ProgressRow(db.value(row, 'name'), db.count(row)),
          ],
        ),
        const _Section('Export your report'),
        ExportActions(
          name: 'attendx-sem${widget.semesterNo}-attendance',
          heading:
              'My Semester ${widget.semesterNo} attendance · ${db.dayKey(start)} to ${db.dayKey(end)}',
          headers: const [
            'Date',
            'Subject',
            'Type',
            'Source',
            'Attendance',
            'Counted',
          ],
          entries: [
            for (final row in ranged)
              [
                db.value(row, 'local_date'),
                db.value(row, 'subject_name'),
                db.titleCase(db.value(row, 'kind')),
                row['locked'] == true ? 'Admin' : 'Student',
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
      return _Profile(
        widget.repo,
        widget.profile,
        widget.open,
        semesterNo: widget.semesterNo,
        onSemesterNo: widget.onSemesterNo,
      );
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
    this.notifications = const [],
    this.recent = const [],
    this.unread = 0,
    this.semesterInfo = const {},
    this.semesters = const [],
    this.subjects = const [],
    this.weeklySlots = const [],
    this.deletionRequest,
    this.offline = false,
    this.cachedAt,
  });
  final db.Row summary, semesterInfo;
  final db.Row? deletionRequest;
  final int unread;
  final bool offline;
  final String? cachedAt;
  final List<db.Row> history,
      events,
      exams,
      notifications,
      recent,
      recaps,
      semesters,
      subjects,
      weeklySlots;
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
    this.flat = false,
  });
  final String label;
  final AttendanceCount tally;
  final bool flat;
  @override
  Widget build(BuildContext context) {
    final progress = tally.percentage;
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
        ? ice
        : progress * 100 >= target
        ? mint
        : peach;
    return GradientPanel(
      colors: const [Color(0xff071f47), Color(0xff005ce6)],
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: ice,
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
                  '${tally.attended} / ${tally.total} present (${db.percentage(progress)}) · ${db.percentage(target / 100)} required',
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
  Timer? _debounce;
  bool unreadOnly = false;
  final reading = <String>{};
  final _autoRead = <String>{};
  final _deleted = <String>{};

  Future<void> _deleteInboxNotice(String id) async {
    if (id.isEmpty) return;
    setState(() => _deleted.add(id));
    try {
      await widget.repo.call('delete_notification', {'notification_key': id});
    } catch (e) {
      if (mounted) toast(context, db.userError(e));
    }
  }

  void _autoMarkInboxRead(List<db.Row> unread) {
    final ids = [
      for (final r in unread)
        if (db.value(r, 'id').isNotEmpty && !_autoRead.contains(db.value(r, 'id')))
          db.value(r, 'id'),
    ];
    if (ids.isEmpty) return;
    _autoRead.addAll(ids);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      for (final id in ids) {
        try {
          await widget.repo.call('read_notification', {'notification_key': id});
        } catch (_) {}
      }
    });
  }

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
            _debounce?.cancel();
            _debounce = Timer(const Duration(seconds: 2), () {
              if (mounted) unawaited(reload());
            });
          },
        )
        .subscribe();
  }

  int inboxLimit = 250;
  Future<List<db.Row>> fetch() => widget.repo.list(
    'notifications',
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
    _debounce?.cancel();
    unawaited(widget.repo.client.removeChannel(updates));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AsyncContent(
    future: data,
    retry: reload,
    loadingScene: LoadingScene.inbox,
    builder: (items) {
      final filtered = items
          .where(
            (row) =>
                row['category'] != 'announcement' &&
                !_deleted.contains(db.value(row, 'id')),
          )
          .toList();
      final unread = filtered.where((row) => row['read_at'] == null).toList();
      _autoMarkInboxRead(unread);
      final visible = unreadOnly ? unread : filtered;
      return PageBody(
        onRefresh: reload,
        children: [
          const PageTitle(
            'Notices',
            subtitle: 'Class cancellations, approvals, and account status updates',
          ),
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
              label: const Text('Load older notices'),
            ),
          if (visible.isEmpty)
            EmptyMessage(
              unreadOnly
                  ? 'You have no unread notices.'
                  : 'No class or account notices right now.',
            ),
          for (final row in visible)
            Dismissible(
              key: ValueKey('inbox-notice-${db.value(row, 'id')}'),
              direction: DismissDirection.horizontal,
              background: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.centerLeft,
                child: Icon(
                  Icons.delete_outline,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
              secondaryBackground: Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.centerRight,
                child: Icon(
                  Icons.delete_outline,
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
              ),
              onDismissed: (_) => _deleteInboxNotice(db.value(row, 'id')),
              child: Panel(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    row['read_at'] != null
                        ? Icons.mail_outline
                        : Icons.mark_email_unread_outlined,
                  ),
                  title: Text(db.value(row, 'title')),
                  subtitle: Text(db.value(row, 'body')),
                  trailing: row['read_at'] == null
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
      if (mounted) await reload();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => reading.remove(id));
    }
  }
}

class _Profile extends StatefulWidget {
  const _Profile(
    this.repo,
    this.profile,
    this.open, {
    this.semesterNo = 1,
    this.onSemesterNo,
  });
  final db.AttendxRepository repo;
  final db.Row profile;
  final ValueChanged<int> open;
  final int semesterNo;
  final ValueChanged<int>? onSemesterNo;
  @override
  State<_Profile> createState() => _ProfileState();
}

class _ProfileState extends State<_Profile> {
  late final name = TextEditingController(
    text: db.value(widget.profile, 'full_name'),
  );
  late int selectedSemester = widget.semesterNo.clamp(1, 8);
  late bool semesterLocked = widget.profile['semester_locked'] == true;
  bool saving = false;

  Future<void> requestSemesterChange() async {
    int requested = selectedSemester;
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Request semester change'),
          content: DropdownButtonFormField<int>(
            initialValue: requested,
            decoration: const InputDecoration(labelText: 'Target semester'),
            items: [
              for (var n = 1; n <= 8; n++)
                DropdownMenuItem(value: n, child: Text('Semester $n')),
            ],
            onChanged: (v) => setState(() => requested = v ?? requested),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: requested == widget.semesterNo
                  ? null
                  : () => Navigator.pop(ctx, requested),
              child: const Text('Send request'),
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      await run(
        () => widget.repo.call('student_request_semester', {
          'semester_key': picked,
        }),
        'Semester change request sent to Admin.',
      );
    }
  }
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
      await OfflineCache.clearUser(widget.repo.client.auth.currentUser?.id);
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
    await OfflineCache.clearUser(widget.repo.client.auth.currentUser?.id);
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
              'Semester',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              semesterLocked
                  ? 'Semester changes after the first update require Admin approval.'
                  : 'All courses have 8 semesters. You can change your semester once here.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              key: ValueKey('profile-sem-$selectedSemester-$semesterLocked'),
              initialValue: selectedSemester,
              decoration: const InputDecoration(labelText: 'Current semester'),
              items: [
                for (var n = 1; n <= 8; n++)
                  DropdownMenuItem(value: n, child: Text('Semester $n')),
              ],
              onChanged: saving || semesterLocked
                  ? null
                  : (v) => setState(() => selectedSemester = v ?? 1),
            ),
            const SizedBox(height: 10),
            if (!semesterLocked)
              FilledButton(
                onPressed: saving || selectedSemester == widget.semesterNo
                    ? null
                    : () => run(() async {
                        await widget.repo.call('student_set_semester', {
                          'data': {
                            'semester_no': selectedSemester,
                            'title': 'Semester $selectedSemester',
                          },
                        });
                        if (mounted) setState(() => semesterLocked = true);
                        widget.onSemesterNo?.call(selectedSemester);
                      }, 'Semester updated to Semester $selectedSemester.'),
                child: const Text('Save semester'),
              )
            else
              OutlinedButton.icon(
                onPressed: saving ? null : requestSemesterChange,
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Request semester change'),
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
              'Legal & account',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: saving ? null : () => widget.open(9),
                  icon: const Icon(Icons.privacy_tip_outlined),
                  label: const Text('Privacy Policy'),
                ),
                OutlinedButton.icon(
                  onPressed: saving ? null : () => widget.open(10),
                  icon: const Icon(Icons.gavel_outlined),
                  label: const Text('Terms & Conditions'),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  onPressed: saving ? null : () => widget.open(11),
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: const Text('Request Account Deletion'),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );
}
