import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import '../core/backup_file.dart';
// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../core/data.dart' as db;
import '../core/design.dart';
import '../student/student.dart' show ExportActions;
import 'forms.dart';
import 'week_plan.dart';
import 'review_queue.dart';
import 'exam_paper_editor.dart';

part 'planning.dart';
part 'change_week.dart';
part 'maintenance.dart';
part 'exams.dart';
part 'semesters.dart';

const adminDestinations = [
  (label: 'Admin overview', icon: Icons.space_dashboard_outlined),
  (label: 'Students', icon: Icons.people_outline),
  (label: 'Branches', icon: Icons.account_tree_outlined),
  (label: 'Lab groups', icon: Icons.groups_outlined),
  (label: 'Branch–lab mappings', icon: Icons.hub_outlined),
  (label: 'Subjects', icon: Icons.menu_book_outlined),
  (label: 'Lab components', icon: Icons.biotech_outlined),
  (label: 'Timetable', icon: Icons.view_week_outlined),
  (label: 'Combined classes', icon: Icons.join_inner),
  (label: 'Attendance', icon: Icons.fact_check_outlined),
  (label: 'Holidays', icon: Icons.event_available_outlined),
  (label: 'Cancellations', icon: Icons.event_busy_outlined),
  (label: 'Holidays', icon: Icons.campaign_outlined),
  (label: 'Notices', icon: Icons.notifications_none),
  (label: 'Reports', icon: Icons.summarize_outlined),
  (label: 'Analytics', icon: Icons.query_stats_outlined),
  (label: 'Audit log', icon: Icons.history_outlined),
  (label: 'Settings', icon: Icons.settings_outlined),
  (label: 'Weekly timetable', icon: Icons.repeat),
  (label: 'Student support', icon: Icons.support_agent),
  (label: 'Backup and restore', icon: Icons.settings_backup_restore),
  (label: 'Weekly combined classes', icon: Icons.groups_outlined),
  (label: 'Exam calendar', icon: Icons.assignment_outlined),
  (label: 'Semesters', icon: Icons.school_outlined),
  (label: 'Admin profile', icon: Icons.person_outline),
];

class AdminPage extends StatefulWidget {
  const AdminPage({
    required this.repo,
    required this.index,
    required this.settings,
    required this.onSettings,
    required this.onQueueChanged,
    required this.openReview,
    required this.reviewQueue,
    required this.queueAvailable,
    this.supportSection,
    required this.openWeekly,
    required this.openProfile,
    required this.openWeeklyCombined,
    required this.openExams,
    required this.openSemesters,
    this.pendingOnly = false,
    this.semester,
    required this.openSemester,
    super.key,
  });
  final db.AttendxRepository repo;
  final int index;
  final db.Row settings;
  final VoidCallback onSettings,
      onQueueChanged,
      openWeekly,
      openProfile,
      openWeeklyCombined,
      openExams,
      openSemesters;
  final ValueChanged<ReviewSection> openReview;
  final ReviewQueue reviewQueue;
  final bool queueAvailable;
  final ReviewSection? supportSection;
  final bool pendingOnly;
  final db.Row? semester;
  final void Function(db.Row?, int) openSemester;
  @override
  State<AdminPage> createState() => _AdminPageState();
}

class _AdminPageState extends State<AdminPage> {
  db.AttendxRepository get repo => widget.repo;
  int get index => widget.index;
  db.Row? get semester => widget.semester;
  String? get semesterId => semester?['id'] as String?;
  DateTime? get termStart =>
      DateTime.tryParse(semester?['starts_on']?.toString() ?? '');
  DateTime? get termEnd =>
      DateTime.tryParse(semester?['ends_on']?.toString() ?? '');
  DateTime withinTerm(DateTime day) {
    final date = DateTime(day.year, day.month, day.day);
    if (termStart != null && date.isBefore(termStart!)) return termStart!;
    if (termEnd != null && date.isAfter(termEnd!)) return termEnd!;
    return date;
  }

  List<db.Row> termSubjects(List<db.Row> subjects) {
    final keys = db
        .rows(semester?['semester_subjects'])
        .map((item) => item['subject_id'])
        .toSet();
    return keys.isEmpty
        ? subjects
        : subjects.where((row) => keys.contains(row['id'])).toList();
  }

  Widget semesterContext() => Panel(
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.school_outlined),
      title: Text(
        db.value(semester!, 'title'),
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
      subtitle: const Text('Semester workspace'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => widget.openSemester(semester, 23),
    ),
  );
  late final clock = db.CollegeClock(db.value(widget.settings, 'timezone'));
  late DateTime from = termStart == null
      ? defaultRangeStart()
      : withinTerm(defaultRangeStart());
  DateTime defaultRangeStart() => [14, 15].contains(index)
      ? clock.now().subtract(const Duration(days: 30))
      : (() {
          final focus = withinTerm(clock.now());
          return focus.subtract(Duration(days: focus.weekday - 1));
        })();
  late DateTime to = withinTerm(
    [14, 15].contains(index) ? clock.now() : from.add(const Duration(days: 6)),
  );
  late DateTime holidayMonth = clock.now();
  String? holidayDay;
  late String dimension = index == 15 ? 'week' : 'branch';
  String? branch, group, weeklyDay;
  String search = '', supportSearch = '';
  String supportStatus = 'pending';
  late ReviewSection? supportCategory = widget.supportSection;
  void chooseSupportCategory(ReviewSection? section) =>
      setState(() => supportCategory = section);
  void filterSupportText(String value) => setState(() => supportSearch = value);
  void filterSupportStatus(String value) =>
      setState(() => supportStatus = value);
  late String approval = widget.pendingOnly ? 'pending' : '';
  bool below = false, saving = false;
  final selected = <String>{};
  Timer? backupExpiry;
  String recoverySection = 'attendance';
  void selectRecoverySection(String section) =>
      setState(() => recoverySection = section);
  int recordLimit = 500;
  Widget olderRecords() => OutlinedButton.icon(
    onPressed: () {
      recordLimit += 500;
      refresh();
    },
    icon: const Icon(Icons.history),
    label: const Text('Load more records'),
  );
  late Future<_AdminData> request = load();

  Future<_AdminData> load() async {
    switch (index) {
      case 0:
        return _AdminData(summary: db.record(await repo.call('admin_summary')));
      case 1:
        final result = await Future.wait([
          repo.list(
            'profiles',
            filters: const {'role': 'student', 'maintenance_archived': 'false'},
            order: 'full_name',
            select:
                'id,full_name,status,enrollment,branch_id,lab_group_id,registration_requests!registration_requests_student_id_fkey(status,reason,created_at,decided_at)',
          ),
          repo.list('branches', order: 'name'),
          repo.list('lab_groups', order: 'name'),
        ]);
        return _AdminData(
          items: db.rows(result[0]),
          branches: db.rows(result[1]),
          groups: db.rows(result[2]),
        );
      case 2:
      case 3:
        return _AdminData(
          items: await repo.list(
            index == 2 ? 'branches' : 'lab_groups',
            order: 'name',
          ),
        );
      case 4:
        final result = await Future.wait([
          repo.list('branches', order: 'name'),
          repo.list('lab_groups', order: 'name'),
          repo.list('branch_lab_groups', order: 'created_at'),
          repo.list('enrollment_placements', order: 'first_id'),
          repo.list('enrollment_branch_codes', order: 'digit_position'),
        ]);
        return _AdminData(
          branches: db.rows(result[0]),
          groups: db.rows(result[1]),
          items: db.rows(result[2]),
          rules: db.rows(result[3]),
          codes: db.rows(result[4]),
        );
      case 5:
      case 6:
        final result = await Future.wait([
          repo.list(
            'subjects',
            order: 'name',
            select:
                '*,subject_branches(branch_id),subject_lab_groups(lab_group_id),subject_links!subject_links_lecture_id_fkey(part_id),parents:subject_links!subject_links_part_id_fkey(lecture_id)',
          ),
          repo.list('branches', order: 'name'),
          repo.list('lab_components', order: 'name'),
          repo.list('lab_groups', order: 'name'),
        ]);
        return _AdminData(
          groups: db.rows(result[3]),
          subjects: termSubjects(db.rows(result[0])),
          branches: db.rows(result[1]),
          components: db.rows(result[2]),
        );
      case 7:
      case 8:
      case 9:
      case 11:
        final result = await Future.wait([
          repo.sessions(
            withinTerm(from),
            withinTerm(to),
            branch: branch,
            group: group,
            semester: semesterId,
          ),
          repo.list('branches', order: 'name'),
          repo.list('lab_groups', order: 'name'),
          repo.list('subjects', order: 'name'),
          repo.list('lab_components', order: 'name'),
        ]);
        return _AdminData(
          items: db.rows(result[0]),
          branches: db.rows(result[1]),
          groups: db.rows(result[2]),
          subjects: termSubjects(db.rows(result[3])),
          components: db.rows(result[4]),
        );
      case 10:
      case 12:
      case 13:
        final showHolidays = index == 10 || index == 12;
        final result = await Future.wait([
          repo.list(
            showHolidays ? 'college_events' : 'notifications',
            order: showHolidays ? 'event_date' : 'created_at',
            descending: true,
            max: recordLimit,
            select: showHolidays
                ? '*,event_branches(branch_id),event_lab_groups(lab_group_id)'
                : '*,profiles(full_name)',
          ),
          repo.list('branches', order: 'name'),
          repo.list('lab_groups', order: 'name'),
          if (showHolidays) repo.list('official_holidays', order: 'holiday_date'),
        ]);
        return _AdminData(
          items: db.rows(result[0]),
          branches: db.rows(result[1]),
          groups: db.rows(result[2]),
          rules: showHolidays ? db.rows(result[3]) : const [],
        );
      case 14:
      case 15:
        final result = <db.Row>[];
        for (var offset = 0; ; offset += 400) {
          final page = db.rows(
            await repo.client
                .rpc(
                  'admin_report',
                  params: {
                    'dimension': dimension,
                    'from_day': db.dayKey(from),
                    'to_day': db.dayKey(to),
                    'below_only': below,
                  },
                )
                .range(offset, offset + 399),
          );
          result.addAll(page);
          if (page.length < 400) break;
        }
        return _AdminData(items: result);
      case 16:
        return _AdminData(
          items: await repo.list(
            'admin_audit_logs',
            order: 'id',
            descending: true,
            max: recordLimit,
          ),
        );
      case 18:
      case 21:
        final result = await Future.wait([
          repo.list(
            'weekly_slots',
            order: 'starts_on',
            filters: {'semester_id': ?semesterId},
          ),
          repo.list('branches', order: 'name'),
          repo.list('lab_groups', order: 'name'),
          repo.list('subjects', order: 'name'),
          repo.list('lab_components', order: 'name'),
          repo.list('weekly_holidays', order: 'weekday'),
          if (index == 18 && semesterId != null)
            repo.call('admin_week_change_status', {'term': semesterId}),
        ]);
        return _AdminData(
          items: db.rows(result[0]),
          branches: db.rows(result[1]),
          groups: db.rows(result[2]),
          subjects: termSubjects(db.rows(result[3])),
          components: db.rows(result[4]),
          rules: db.rows(result[5]),
          summary: result.length > 6 ? db.record(result[6]) : const {},
        );
      case 19:
        final dashboard = db.record(await repo.call('admin_support_dashboard'));
        return _AdminData(
          items: db.rows(dashboard['support']),
          rules: db.rows(dashboard['attendance']),
          deletionRequests: db.rows(dashboard['deletions']),
        );
      case 20:
        final status = db.record(await repo.call('admin_recovery_dashboard'));
        if (mounted) watchBackupExpiry(db.record(status['sections']));
        return _AdminData(summary: status);
      case 22:
        final examData = await Future.wait([
          repo.list(
            'exam_periods',
            order: 'starts_on',
            filters: {'semester_id': ?semesterId},
            select: '*,exam_papers(*,subjects(name,code))',
          ),
          repo.list(
            'subjects',
            order: 'name',
            select:
                '*,subject_branches(branch_id),subject_lab_groups(lab_group_id)',
          ),
          repo.list('branches', order: 'name'),
          repo.list('lab_groups', order: 'name'),
          repo.list('lab_components', order: 'name'),
        ]);
        return _AdminData(
          items: db.rows(examData[0]),
          subjects: termSubjects(db.rows(examData[1])),
          branches: db.rows(examData[2]),
          groups: db.rows(examData[3]),
          components: db.rows(examData[4]),
        );
      case 23:
        final terms = await Future.wait([
          repo.list(
            'semesters',
            order: 'starts_on',
            descending: true,
            select: '*,semester_subjects(subject_id)',
          ),
          repo.list('subjects', order: 'name'),
        ]);
        return _AdminData(
          items: db.rows(terms[0]),
          subjects: db.rows(terms[1]),
        );
      default:
        return _AdminData(summary: await repo.settings());
    }
  }

  @override
  void dispose() {
    backupExpiry?.cancel();
    super.dispose();
  }

  void watchBackupExpiry(db.Row status) {
    backupExpiry?.cancel();
    final now = DateTime.now();
    final deadlines =
        status.values
            .whereType<Map>()
            .map(
              (row) => DateTime.tryParse(row['expires_at']?.toString() ?? ''),
            )
            .whereType<DateTime>()
            .where((time) => time.isAfter(now))
            .toList()
          ..sort();
    if (deadlines.isNotEmpty) {
      backupExpiry = Timer(
        deadlines.first.difference(now) + const Duration(milliseconds: 300),
        () {
          if (mounted) unawaited(refresh());
        },
      );
    }
  }

  void setSaving(bool value) => setState(() => saving = value);

  Future<void> refresh() async {
    if (!mounted) return;
    final next = load();
    setState(() {
      request = next;
    });
    try {
      await next;
    } catch (_) {}
  }

  Future<void> mutate(
    String rpc,
    db.Row payload, [
    String success = 'Saved.',
  ]) async {
    if (!mounted || saving) return;
    setState(() => saving = true);
    try {
      final result = await repo.call(rpc, payload);
      if (!mounted) return;
      toast(context, switch (rpc) {
        'admin_cancel_sessions' => '$result sessions updated.',
        'admin_cancel_with_credit' =>
          '$result classes cancelled with attendance credit.',
        'admin_end_weekly_schedule' =>
          '$result weekly plans given an end date.',
        'admin_copy_weekday' ||
        'admin_copy_exam_weekday' => '$result classes copied.',
        'admin_close_semester' =>
          'Semester finalized. $result sessions closed and student recaps are ready.',
        'admin_remove_subject' =>
          result == 'archived'
              ? 'Subject archived. Linked sessions and records were preserved.'
              : 'Subject deleted.',
        _ => success,
      });
      selected.clear();
      if (const {
        'admin_decide',
        'admin_review_support',
        'admin_review_attendance',
        'admin_review_deletion',
      }.contains(rpc)) {
        widget.onQueueChanged();
      }
      await refresh();
      if (rpc == 'admin_settings' && mounted) widget.onSettings();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Map<String, String> names(List<db.Row> records, {bool active = false}) => {
    for (final row in records)
      if (!active || row['active'] == true)
        db.value(row, 'id'): db.value(row, 'name'),
  };

  FieldSpec multiple(
    String key,
    String label,
    Map<String, String> values, {
    bool required = false,
    String? hint,
  }) => FieldSpec(
    key,
    label,
    kind: FieldKind.multiple,
    choices: values,
    required: required,
    hint: hint,
  );
  FieldSpec choice(
    String key,
    String label,
    Map<String, String> values, {
    bool required = true,
  }) => FieldSpec(
    key,
    label,
    kind: FieldKind.choice,
    choices: values,
    required: required,
  );

  Widget overview(db.Row data) {
    final tally = db.count(data);
    return PageBody(
      onRefresh: refresh,
      children: [
        WorkspaceHero(
          title: 'Admin overview',
          date: DateFormat('EEEE, d MMMM yyyy').format(clock.now()),
          actionLabel: 'Weekly timetable',
          actionIcon: Icons.view_week_outlined,
          onAction: widget.openWeekly,
          admin: true,
        ),
        WorkspaceColumns(
          primary: Panel(
            padding: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                  child: Text(
                    'Academic planning',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                ListTile(
                  leading: const AccentIcon(Icons.assignment_outlined, tone: 4),
                  title: const Text('Exam calendar'),
                  trailing: const Icon(Icons.arrow_forward_rounded),
                  onTap: widget.openExams,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const AccentIcon(Icons.school_outlined, tone: 3),
                  title: const Text('Semesters'),
                  trailing: const Icon(Icons.arrow_forward_rounded),
                  onTap: widget.openSemesters,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const AccentIcon(Icons.person_outline, tone: 1),
                  title: const Text('Admin profile'),
                  subtitle: const Text('Name, password and sign-in security'),
                  trailing: const Icon(Icons.arrow_forward_rounded),
                  onTap: widget.openProfile,
                ),
              ],
            ),
          ),
          secondary: Panel(
            tone: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Review queue',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 5),
                ReviewLinks(
                  queue: widget.reviewQueue,
                  available: widget.queueAvailable,
                  open: widget.openReview,
                ),
              ],
            ),
          ),
        ),
        const PageTitle('Campus at a glance'),
        AdaptiveTiles(
          minimum: 158,
          children: [
            Metric(
              'Students',
              db.value(data, 'students'),
              Icons.people_outline,
            ),
            Metric(
              'Active branches',
              db.value(data, 'branches'),
              Icons.account_tree_outlined,
              tone: 1,
            ),
            Metric(
              'Active lab groups',
              db.value(data, 'groups'),
              Icons.groups_outlined,
              tone: 3,
            ),
            Metric(
              'Today’s sessions',
              db.value(data, 'sessions'),
              Icons.today_outlined,
              tone: 4,
            ),
            Metric(
              'Below minimum',
              db.value(data, 'below'),
              Icons.warning_amber_outlined,
              tone: 2,
            ),
            Metric(
              'Overall attendance',
              db.percentage(tally.percentage),
              Icons.query_stats_outlined,
              tone: 1,
            ),
            Metric(
              'Conducted student sessions',
              '${tally.total}',
              Icons.fact_check_outlined,
              tone: 3,
            ),
          ],
        ),
        const PageTitle('Recent activity'),
        if (db.rows(data['audit']).isEmpty)
          const EmptyMessage('There are no administrative changes yet.'),
        for (final row in db.rows(data['audit'])) auditItem(row),
      ],
    );
  }

  Widget students(_AdminData data) {
    final branches = names(data.branches);
    final groups = names(data.groups);
    final visible = data.items.where(
      (row) =>
          (approval.isEmpty || row['status'] == approval) &&
          ['full_name', 'enrollment'].any(
            (key) =>
                db.value(row, key).toLowerCase().contains(search.toLowerCase()),
          ),
    );
    return PageBody(
      onRefresh: refresh,
      children: [
        const PageTitle(
          'Students',
          subtitle: 'Review registrations and manage academic assignments',
        ),
        TextFormField(
          initialValue: search,
          decoration: const InputDecoration(
            labelText: 'Search name or college ID',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (value) => setState(() => search = value),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final state in ['', 'pending', 'approved', 'rejected'])
              ChoiceChip(
                label: Text(
                  state.isEmpty ? 'All students' : db.titleCase(state),
                ),
                selected: approval == state,
                onSelected: (_) => setState(() => approval = state),
              ),
          ],
        ),
        if (visible.isEmpty) const EmptyMessage('No students match this view.'),
        for (final row in visible)
          Panel(
            padding: 13,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(db.value(row, 'full_name')),
              subtitle: Text(
                [
                  db.value(row, 'enrollment'),
                  branches[row['branch_id']],
                  groups[row['lab_group_id']],
                ].whereType<String>().join(' · '),
              ),
              trailing: row['status'] == 'pending'
                  ? FilledButton.tonal(
                      onPressed: saving
                          ? null
                          : () => reviewApplication(row, data),
                      child: const Text('Review'),
                    )
                  : PopupMenuButton<String>(
                      tooltip: 'Manage student',
                      enabled: !saving,
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                          value: 'details',
                          child: Text('Registration details'),
                        ),
                        if (row['status'] == 'approved') ...[
                          const PopupMenuItem(
                            value: 'rejected',
                            child: Text('Revoke access'),
                          ),
                          const PopupMenuItem(
                            value: 'password',
                            child: Text('Issue temporary password'),
                          ),
                        ] else if (row['status'] == 'rejected')
                          const PopupMenuItem(
                            value: 'approved',
                            child: Text('Approve access'),
                          ),
                        const PopupMenuItem(
                          value: 'assign',
                          child: Text('Change branch or lab group'),
                        ),
                      ],
                      onSelected: (action) => manageStudent(action, row, data),
                      child: StatusTag(db.value(row, 'status')),
                    ),
            ),
          ),
      ],
    );
  }

  String applicationDetails(db.Row row, _AdminData data) => [
    'College ID  ${db.value(row, 'enrollment')}',
    'Branch  ${names(data.branches)[row['branch_id']] ?? '—'}',
    'Lab group  ${names(data.groups)[row['lab_group_id']] ?? '—'}',
    'Status  ${db.titleCase(db.value(row, 'status'))}',
  ].join('\n');

  Future<void> reviewApplication(db.Row row, _AdminData data) async {
    final decision = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(db.value(row, 'full_name')),
        content: Text(applicationDetails(row, data)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, 'rejected'),
            child: const Text('Reject'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'approved'),
            child: const Text('Approve'),
          ),
        ],
      ),
    );
    if (!mounted || decision == null) return;
    if (decision == 'rejected') {
      await manageStudent(decision, row, data);
    } else {
      await mutate('admin_decide', {
        'student_key': row['id'],
        'decision': decision,
      }, 'Student approved.');
    }
  }

  Future<void> manageStudent(String action, db.Row row, _AdminData data) async {
    final id = row['id'];
    if (action == 'details') {
      final registration = db
          .rows(
            row['registration_requests'] is Map
                ? [row['registration_requests']]
                : row['registration_requests'],
          )
          .firstOrNull;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(db.value(row, 'full_name')),
          content: Text(
            [
              applicationDetails(row, data),
              if (registration?['reason'] != null)
                db.value(registration!, 'reason'),
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }
    if (action == 'password') {
      await issueTemporary(id as String, db.value(row, 'full_name'));
      return;
    }
    if (action == 'assign') {
      final payload = await editFields(
        context,
        'Academic assignment',
        [
          choice('branch_key', 'Branch', names(data.branches, active: true)),
          choice('group_key', 'Lab group', names(data.groups, active: true)),
        ],
        initial: {
          'branch_key': row['branch_id'],
          'group_key': row['lab_group_id'],
        },
      );
      if (payload != null) {
        await mutate('admin_assign_student', {...payload, 'student_key': id});
      }
      return;
    }
    final payload = await editFields(
      context,
      action == 'approved' ? 'Approve registration' : 'Reject registration',
      [
        FieldSpec(
          'explanation',
          'Reason',
          required: action == 'rejected',
          lines: 3,
        ),
      ],
      action: action == 'approved' ? 'Approve' : 'Reject',
    );
    if (payload != null) {
      await mutate('admin_decide', {
        ...payload,
        'student_key': id,
        'decision': action,
      });
    }
  }

  Future<void> issueTemporary(String studentId, String name) async {
    if (saving ||
        !await confirm(
          context,
          'Issue a temporary password?',
          'Verify the student’s identity first. The new password expires after 24 hours and must be changed after sign-in.',
          'Issue password',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => saving = true);
    try {
      final result = await repo.client.functions.invoke(
        'student-access',
        body: {'action': 'reset_student', 'student_id': studentId},
      );
      if (!mounted) return;
      final data = db.record(result.data),
          password = db.value(db.record(result.data), 'temporary_password');
      if (password.isEmpty) throw StateError('Missing temporary password');
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Temporary password for $name'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Share it privately. It expires in 24 hours.'),
              const SizedBox(height: 10),
              SelectableText(
                password,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (data['closed'] == false)
                const Text(
                  'The password was issued. The request still appears in the queue.',
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: password));
                if (context.mounted) {
                  toast(context, 'Temporary password copied.');
                }
              },
              child: const Text('Copy'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      );
      if (mounted) {
        widget.onQueueChanged();
        await refresh();
      }
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget catalog(_AdminData data) {
    final table = switch (index) {
      2 => 'branches',
      3 => 'lab_groups',
      5 => 'subjects',
      _ => 'lab_components',
    };
    final items = index == 5
        ? data.subjects
        : index == 6
        ? data.components
        : data.items;
    return PageBody(
      onRefresh: refresh,
      children: [
        if (semester != null) semesterContext(),
        PageTitle(
          adminDestinations[index].label,
          action: FilledButton.icon(
            onPressed: saving ? null : () => editCatalog(table, data),
            icon: const Icon(Icons.add),
            label: const Text('Add record'),
          ),
        ),
        if (items.isEmpty) const EmptyMessage('There are no records yet.'),
        for (final row in items)
          Panel(
            padding: 13,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: saving ? null : () => editCatalog(table, data, row),
              title: Text(db.value(row, 'name')),
              subtitle: index == 5
                  ? Text(
                      '${db.value(row, 'code')} · ${db.titleCase(db.value(row, 'teaching_kind', 'lecture'))}${row['active'] == true ? '' : ' · Archived'}',
                    )
                  : index == 6
                  ? Text(
                      '${names(data.subjects)[row['subject_id']] ?? ''} · weight ${db.value(row, 'weight')}',
                    )
                  : row['active'] != true
                  ? const Text('Archived')
                  : null,
              trailing: PopupMenuButton<String>(
                tooltip: index == 5 ? 'Subject actions' : 'Record actions',
                enabled: !saving,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'edit',
                    child: Text(index == 5 ? 'Edit subject' : 'Edit record'),
                  ),
                  PopupMenuItem(
                    value: row['active'] == true ? 'archive' : 'restore',
                    child: Text(
                      row['active'] == true
                          ? 'Archive record'
                          : 'Restore record',
                    ),
                  ),
                ],
                onSelected: (action) => catalogAction(action, table, data, row),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> editCatalog(String table, _AdminData data, [db.Row? row]) async {
    final fields = <FieldSpec>[
      const FieldSpec('name', 'Name', required: true),
      if (table == 'subjects') ...[
        const FieldSpec('code', 'Subject code', required: true),
        choice('teaching_kind', 'Teaching format', const {
          'lecture': 'Lecture subject',
          'tutorial': 'Tutorial subject',
          'lab': 'Lab subject',
        }),
        choice('policy', 'Lab calculation', const {
          'by_session': 'By session count',
          'equal_components': 'Equal component percentages',
          'weighted_components': 'Configured component weights',
        }),
        multiple(
          'branches',
          'Assigned branches',
          names(data.branches),
          hint: 'Leave empty to allow all branches.',
        ),
        multiple(
          'lab_groups',
          'Assigned lab groups',
          names(data.groups),
          hint: 'Leave empty to allow every lab group.',
        ),
        multiple(
          'parent_lectures',
          'Link to lecture',
          names(
            data.subjects
                .where(
                  (s) =>
                      s['teaching_kind'] == 'lecture' &&
                      s['id'] != row?['id'] &&
                      s['active'] == true,
                )
                .toList(),
          ),
          hint:
              'Optional. Leave empty for a standalone subject. Each session counts once.',
        ),
        multiple(
          'linked_subjects',
          'Linked tutorials and labs',
          names(
            data.subjects
                .where(
                  (item) =>
                      ['tutorial', 'lab'].contains(item['teaching_kind']) &&
                      item['id'] != row?['id'],
                )
                .toList(),
          ),
          hint:
              'A lecture can include these parts in a combined attendance report.',
        ),
      ],
      if (table == 'lab_components') ...[
        choice(
          'subject_id',
          'Lab subject',
          names(data.subjects.where((row) => row['is_lab'] == true).toList()),
        ),
        const FieldSpec(
          'weight',
          'Component weight',
          kind: FieldKind.number,
          required: true,
        ),
      ],
      const FieldSpec('active', 'Active', kind: FieldKind.toggle),
    ];
    final initial = <String, dynamic>{
      'active': true,
      if (table == 'subjects') ...{
        'teaching_kind': 'lecture',
        'policy': 'by_session',
      },
      if (table == 'lab_components') 'weight': '1',
      ...?row,
      if (row != null && table == 'subjects')
        'branches': db
            .rows(row['subject_branches'])
            .map((item) => item['branch_id'])
            .toList(),
      if (row != null && table == 'subjects') ...{
        'lab_groups': db
            .rows(row['subject_lab_groups'])
            .map((item) => item['lab_group_id'])
            .toList(),
        'parent_lectures': db
            .rows(row['parents'])
            .map((e) => e['lecture_id'])
            .toList(),
        'linked_subjects': db
            .rows(row['subject_links'])
            .map((item) => item['part_id'])
            .toList(),
      },
    };
    final payload = await editFields(
      context,
      row == null ? 'Add record' : 'Edit ${db.value(row, 'name')}',
      fields,
      initial: initial,
    );
    if (payload != null) {
      if (table == 'subjects') {
        if (payload['teaching_kind'] == 'lecture') {
          payload.remove('parent_lectures');
        } else if (payload.containsKey('parent_lectures')) {
          final selected = (payload['parent_lectures'] as List?) ?? [];
          final visible = data.subjects
              .where((s) => s['active'] == true)
              .map((s) => s['id'])
              .toSet();
          payload['parent_lectures'] = {
            ...selected,
            ...(initial['parent_lectures'] as List? ?? []).where(
              (id) => !visible.contains(id),
            ),
          }.toList();
        }
      }
      await mutate('admin_catalog', {'resource': table, 'data': payload});
    }
  }

  Widget mapping(_AdminData data) {
    final groups = names(data.groups);
    List<String> mapped(String id) => data.items
        .where((row) => row['branch_id'] == id)
        .map((row) => db.value(row, 'lab_group_id'))
        .toList();
    return PageBody(
      onRefresh: refresh,
      children: [
        const PageTitle(
          'Branch–lab mappings',
          subtitle: 'Manage the lab groups associated with each branch',
        ),
        ...enrollmentPanels(data),
        const PageTitle('Default branch groups'),
        for (final row in data.branches)
          Panel(
            padding: 13,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(db.value(row, 'name')),
              subtitle: Text(
                mapped(db.value(row, 'id'))
                    .map((key) => groups[key])
                    .whereType<String>()
                    .join(', ')
                    .ifEmpty('No groups mapped'),
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: saving
                  ? null
                  : () async {
                      final key = db.value(row, 'id');
                      final payload = await editFields(
                        context,
                        'Lab groups for ${db.value(row, 'name')}',
                        [multiple('groups', 'Lab groups', groups)],
                        initial: {'groups': mapped(key)},
                      );
                      if (payload != null) {
                        await mutate('admin_mapping', {
                          ...payload,
                          'branch_key': key,
                        });
                      }
                    },
            ),
          ),
      ],
    );
  }

  Future<void> pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      initialDateRange: DateTimeRange(start: from, end: to),
    );
    if (picked != null && mounted) {
      from = picked.start;
      to = picked.end;
      selected.clear();
      await refresh();
    }
  }

  Widget dateButton() => OutlinedButton.icon(
    onPressed: pickRange,
    icon: const Icon(Icons.date_range_outlined),
    label: Text('${db.dayKey(from)} – ${db.dayKey(to)}'),
  );

  Widget selectFilter(
    String label,
    String? current,
    Map<String, String> options,
    ValueChanged<String?> onChanged,
  ) => SizedBox(
    width: 180,
    child: DropdownButtonFormField<String>(
      initialValue: current ?? '',
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem(value: '', child: Text('All')),
        for (final pair in options.entries)
          DropdownMenuItem(
            value: pair.key,
            child: Text(pair.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        onChanged(value == '' ? null : value);
        selected.clear();
        unawaited(refresh());
      },
    ),
  );

  String sessionName(db.Row row) =>
      (row['subjects'] as Map?)?['name']?.toString() ?? 'Class';
  List<db.Row> branchRows(db.Row row) => db.rows(row['session_branches']);
  List<db.Row> groupRows(db.Row row) => db.rows(row['session_lab_groups']);
  String sessionDetails(db.Row row) => [
    db.displayDay(db.value(row, 'local_date')),
    '${clock.time(db.value(row, 'starts_at'))}–${clock.time(db.value(row, 'ends_at'))}',
    db.titleCase(db.value(row, 'kind')),
    db.value(row, 'location'),
    db.value(row, 'teacher'),
    branchRows(row)
        .map((b) => (b['branches'] as Map?)?['name'])
        .whereType<String>()
        .join(' + '),
    groupRows(row)
        .map((g) => (g['lab_groups'] as Map?)?['name'])
        .whereType<String>()
        .join(', '),
  ].where((value) => value.isNotEmpty).join(' · ');

  Widget schedule(_AdminData data) {
    final combined = index == 8;
    final attendance = index == 9;
    final cancellation = index == 11;
    final entries = data.items.where(
      (row) =>
          (cancellation || row['removed_at'] == null) &&
          (!combined || branchRows(row).length > 1),
    );
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          adminDestinations[index].label,
          subtitle: attendance
              ? 'Review student rosters and apply audited corrections'
              : cancellation
              ? 'Cancel selected sessions or a dated audience'
              : 'Manage scheduled classes and their participating groups',
          action: attendance
              ? null
              : cancellation
              ? FilledButton.icon(
                  onPressed: saving
                      ? null
                      : () => cancelForm(data, selected.toList()),
                  icon: const Icon(Icons.event_busy),
                  label: const Text('Cancel classes'),
                )
              : FilledButton.icon(
                  onPressed: saving ? null : () => sessionForm(data),
                  icon: const Icon(Icons.add),
                  label: Text(combined ? 'Add combined class' : 'Add session'),
                ),
        ),
        if (index == 7 || combined)
          OutlinedButton.icon(
            onPressed: combined ? widget.openWeeklyCombined : widget.openWeekly,
            icon: const Icon(Icons.repeat),
            label: Text(
              combined
                  ? 'Manage weekly combined classes'
                  : 'Manage weekly timetable',
            ),
          ),
        if (semester != null) semesterContext(),
        if (cancellation)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: saving || selected.isEmpty
                  ? null
                  : () => creditCancellation(selected.toList()),
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Cancel and mark present'),
            ),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            dateButton(),
            selectFilter(
              'Branch',
              branch,
              names(data.branches),
              (value) => branch = value,
            ),
            selectFilter(
              'Lab group',
              group,
              names(data.groups),
              (value) => group = value,
            ),
          ],
        ),
        if (entries.isEmpty)
          const EmptyMessage('No sessions match these filters.'),
        for (final row in entries)
          Panel(
            padding: 12,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: cancellation
                  ? Checkbox(
                      value: selected.contains(row['id']),
                      onChanged: row['state'] != 'scheduled'
                          ? null
                          : (checked) {
                              setState(() {
                                if (checked == true) {
                                  selected.add(db.value(row, 'id'));
                                } else {
                                  selected.remove(row['id']);
                                }
                              });
                            },
                    )
                  : null,
              title: Text(sessionName(row)),
              subtitle: Text(sessionDetails(row)),
              trailing:
                  attendance ||
                      !cancellation ||
                      restorable(row) ||
                      row['state'] == 'scheduled'
                  ? PopupMenuButton<String>(
                      tooltip: 'Session actions',
                      enabled: !saving,
                      itemBuilder: (context) => [
                        if (!cancellation &&
                            row['state'] == 'scheduled' &&
                            db
                                    .value(row, 'local_date')
                                    .compareTo(db.dayKey(clock.now())) >=
                                0)
                          PopupMenuItem(
                            value: 'exam_attendance',
                            child: Text(
                              row['count_during_exam'] == true
                                  ? 'Pause attendance during exams'
                                  : 'Count attendance during exams',
                            ),
                          ),
                        if (row['state'] == 'scheduled' &&
                            (cancellation || !attendance))
                          const PopupMenuItem(
                            value: 'credit',
                            child: Text('Cancel and mark present'),
                          ),
                        if (restorable(row))
                          const PopupMenuItem(
                            value: 'restore',
                            child: Text('Restore class'),
                          ),
                        if (!attendance &&
                            !cancellation &&
                            row['state'] == 'scheduled')
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit session'),
                          ),
                        if (!attendance &&
                            !cancellation &&
                            row['state'] == 'scheduled' &&
                            DateTime.parse(
                              db.value(row, 'opens_at'),
                            ).isAfter(clock.now()))
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete session'),
                          ),
                        if (!cancellation && row['state'] == 'scheduled') ...[
                          if (db
                                  .value(row, 'local_date')
                                  .compareTo(db.dayKey(clock.now())) <
                              0)
                            const PopupMenuItem(
                              value: 'finalize',
                              child: Text('Finalize attendance'),
                            ),
                          const PopupMenuItem(
                            value: 'cancel',
                            child: Text('Cancel entire session'),
                          ),
                        ],
                        const PopupMenuItem(
                          value: 'roster',
                          child: Text('View roster and attendance'),
                        ),
                      ],
                      onSelected: (action) => sessionAction(action, row, data),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StatusTag(
                            row['attendance_credit_at'] != null
                                ? 'attendance credit'
                                : row['removed_at'] != null
                                ? 'removed'
                                : db.value(row, 'state'),
                          ),
                          const Icon(Icons.more_vert, size: 19),
                        ],
                      ),
                    )
                  : StatusTag(db.value(row, 'state')),
            ),
          ),
      ],
    );
  }

  bool restorable(db.Row row) =>
      row['state'] == 'cancelled' ||
      (row['state'] == 'scheduled' &&
          (db.rows(row['session_cancellation_branches']).isNotEmpty ||
              db.rows(row['session_cancellation_groups']).isNotEmpty));

  Future<void> sessionAction(String action, db.Row row, _AdminData data) async {
    switch (action) {
      case 'edit':
        await sessionForm(data, row);
      case 'exam_attendance':
        final enabled = row['count_during_exam'] != true;
        if (await confirm(
          context,
          enabled
              ? 'Count this class during exams?'
              : 'Pause this class during exams?',
          enabled
              ? 'Eligible students can mark their attendance on this date.'
              : 'On exam dates, this class will be excluded from attendance totals.',
          'Save setting',
        )) {
          await mutate('admin_exam_class_attendance', {
            'session_key': row['id'],
            'enabled': enabled,
          }, 'Exam attendance setting saved.');
        }
      case 'restore':
        if (await confirm(
          context,
          'Restore class?',
          row['state'] == 'scheduled'
              ? 'Remove the branch and lab group cancellations on this class.'
              : 'Return this class to the timetable. Any separate audience cancellations still apply.',
          'Restore class',
        )) {
          await mutate('admin_restore_session', {
            'session_key': row['id'],
          }, 'Class restored.');
        }
      case 'delete':
        if (await confirm(
          context,
          'Remove this session?',
          'You can restore this class from Cancellations.',
          'Remove session',
        )) {
          await mutate('admin_archive_session', {
            'session_key': row['id'],
          }, 'Class removed. Restore it from Cancellations.');
        }
      case 'credit':
        await creditCancellation([db.value(row, 'id')]);
      case 'cancel':
        await cancelForm(data, [db.value(row, 'id')]);
      case 'roster':
        await roster(row);
      case 'finalize':
        if (await confirm(
          context,
          'Finalize attendance?',
          'Eligible students with missing marks will be recorded absent. Holidays and cancellations are excluded.',
          'Finalize',
        )) {
          await mutate('admin_finalize', {
            'session_key': row['id'],
          }, 'Attendance finalized.');
        }
    }
  }

  Future<void> sessionForm(
    _AdminData data, [
    db.Row? row,
    String? examDay,
  ]) async {
    final choices = names(data.subjects, active: true);
    final first = await editFields(
      context,
      row == null ? 'Choose subject' : 'Edit session subject',
      [choice('subject_id', 'Subject', choices)],
      initial: {if (row != null) 'subject_id': row['subject_id']},
      action: 'Continue',
    );
    if (first == null || !mounted) return;
    final chosen = data.subjects.firstWhere(
      (subject) => subject['id'] == first['subject_id'],
    );
    final lab = chosen['is_lab'] == true;
    final tutorial = chosen['teaching_kind'] == 'tutorial';
    final components = data.components
        .where((item) => item['subject_id'] == chosen['id'])
        .toList();
    final now = clock.now();
    final initial = <String, dynamic>{
      'subject_id': chosen['id'],
      'local_date':
          examDay ?? db.dayKey(withinTerm(now.add(const Duration(days: 1)))),
      'start_time': '09:00',
      'end_time': '10:00',
      'kind': lab
          ? 'lab'
          : tutorial
          ? 'tutorial'
          : 'lecture',
      if (lab && components.where((c) => c['active'] == true).length == 1)
        'component_id': components.firstWhere((c) => c['active'] == true)['id'],
      if (row == null && examDay == null) 'repeats': '1',
      if (row != null) ...{
        'id': row['id'],
        'local_date': row['local_date'],
        'start_time': clock.time(db.value(row, 'starts_at')),
        'end_time': clock.time(db.value(row, 'ends_at')),
        'location': row['location'],
        'teacher': row['teacher'],
        'count_during_exam': row['count_during_exam'] == true,
        'kind': lab
            ? 'lab'
            : tutorial || row['kind'] == 'tutorial'
            ? 'tutorial'
            : 'lecture',
        'component_id': lab && chosen['id'] == row['subject_id']
            ? row['component_id']
            : lab && components.where((c) => c['active'] == true).length == 1
            ? components.firstWhere((c) => c['active'] == true)['id']
            : null,
        'branches': branchRows(row).map((row) => row['branch_id']).toList(),
        'lab_groups': groupRows(row).map((row) => row['lab_group_id']).toList(),
      },
    };
    final payload = await editFields(
      context,
      row == null ? 'Schedule ${db.value(chosen, 'name')}' : 'Edit session',
      [
        if (examDay == null)
          const FieldSpec(
            'local_date',
            'Date',
            kind: FieldKind.date,
            required: true,
          ),
        const FieldSpec(
          'start_time',
          'Start time',
          kind: FieldKind.time,
          required: true,
        ),
        const FieldSpec(
          'end_time',
          'End time',
          kind: FieldKind.time,
          required: true,
        ),
        if (lab)
          choice(
            'component_id',
            'Lab component',
            names(components, active: true),
          )
        else if (!tutorial)
          choice('kind', 'Session type', const {
            'lecture': 'Lecture',
            'tutorial': 'Tutorial',
          }),
        const FieldSpec('location', 'Room or lab', required: true),
        const FieldSpec('teacher', 'Teacher'),
        multiple(
          'branches',
          'Participating branches',
          names(data.branches, active: true),
          required: true,
        ),
        multiple(
          'lab_groups',
          'Eligible lab groups',
          names(data.groups, active: true),
          required: lab,
          hint: lab
              ? null
              : 'Leave empty to include every lab group in the selected branches.',
        ),
        if (row == null && examDay == null)
          const FieldSpec(
            'repeats',
            'Number of weekly occurrences',
            kind: FieldKind.number,
            required: true,
            hint: '1–30, including the selected date.',
          ),
        if (examDay == null)
          const FieldSpec(
            'count_during_exam',
            'Count attendance during exams',
            kind: FieldKind.toggle,
            hint:
                'Turn this on for a teaching session that should count on an exam date.',
          ),
        const FieldSpec(
          'overlap_reason',
          'Overlap authorization reason',
          hint: 'Fill in only when you intend to allow an overlap.',
        ),
      ],
      initial: initial,
    );
    if (payload == null || !mounted) return;
    if (semesterId != null) payload['semester_id'] = semesterId;
    if (index == 8 && (payload['branches'] as List? ?? []).length < 2) {
      toast(context, 'Select at least two participating branches.');
      return;
    }
    if (examDay != null) {
      await mutate('admin_exam_class', {
        'data': payload,
      }, 'Attendance class scheduled for the exam date.');
    } else if (row == null) {
      final repeats = int.tryParse(payload.remove('repeats').toString());
      if (repeats == null || repeats < 1 || repeats > 30) {
        toast(context, 'Enter a whole number from 1 to 30.');
        return;
      }
      await mutate('admin_repeat_session', {
        'data': payload,
        'repeats': repeats,
      }, 'Class sessions scheduled.');
    } else {
      await mutate('admin_save_session', {'data': payload}, 'Session updated.');
    }
  }

  Future<void> creditCancellation(List<String> ids) async {
    final result = await editFields(context, 'Cancel and mark present', [
      const FieldSpec(
        'explanation',
        'Reason for credit',
        required: true,
        lines: 2,
        hint:
            'Every eligible student on each selected class roster will receive a Present mark. This session counts in attendance totals.',
      ),
    ], action: 'Cancel and credit ${ids.length} classes');
    if (result != null) {
      await mutate('admin_cancel_with_credit', {
        'session_keys': ids,
        'explanation': result['explanation'],
      });
    }
  }

  Future<void> cancelForm(_AdminData data, List<String> sessionIds) async {
    final payload = await editFields(
      context,
      'Cancel classes',
      [
        if (sessionIds.isEmpty)
          const FieldSpec('day', 'Date', kind: FieldKind.date, required: true),
        multiple(
          'branches',
          'Affected branches',
          names(data.branches),
          hint:
              'Leave both filters empty to cancel selected sessions for everyone.',
        ),
        multiple('groups', 'Affected lab groups', names(data.groups)),
        const FieldSpec(
          'explanation',
          'Cancellation reason',
          required: true,
          lines: 3,
        ),
      ],
      initial: {
        'session_keys': sessionIds,
        'day': null,
        'branches': <String>[],
        'groups': <String>[],
      },
      action: 'Cancel classes',
    );
    if (payload != null) await mutate('admin_cancel_sessions', payload);
  }

  Future<void> roster(db.Row session) async {
    final result = repo.list(
      'session_roster',
      filters: {'session_id': session['id'] as String},
      order: 'student_id',
      select:
          'student_id,exclusion,profiles(full_name,enrollment),attendance(status,recorded_at,correction_reason)',
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${sessionName(session)} roster'),
        content: SizedBox(
          width: 680,
          height: 480,
          child: FutureBuilder<List<db.Row>>(
            future: result,
            builder: (context, snapshot) {
              if (snapshot.hasError) return Text(db.userError(snapshot.error!));
              if (!snapshot.hasData) {
                return const AttendxLoading(
                  LoadingScene.people,
                  label: 'Loading the class roster',
                  compact: true,
                );
              }
              final people = snapshot.data!;
              if (people.isEmpty) {
                return const Center(
                  child: Text('No students are on this roster.'),
                );
              }
              return ListView.builder(
                itemCount: people.length,
                itemBuilder: (context, index) {
                  final row = people[index];
                  final profile = db.record(row['profiles']);
                  final raw = row['attendance'];
                  final record = raw is Map
                      ? db.record(raw)
                      : db.rows(raw).firstOrNull ?? {};
                  final status = session['state'] == 'cancelled'
                      ? 'cancelled'
                      : db.value(
                          row,
                          'exclusion',
                          db.value(record, 'status', 'pending'),
                        );
                  return ListTile(
                    title: Text(db.value(profile, 'full_name')),
                    subtitle: Text(db.value(profile, 'enrollment')),
                    trailing: StatusTag(status),
                    onTap:
                        session['state'] != 'cancelled' &&
                            db
                                    .value(session, 'local_date')
                                    .compareTo(db.dayKey(clock.now())) <=
                                0 &&
                            row['exclusion'] == null
                        ? () {
                            Navigator.pop(dialogContext);
                            correction(session, row, profile, status);
                          }
                        : null,
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> correction(
    db.Row session,
    db.Row row,
    db.Row profile,
    String status,
  ) async {
    final payload = await editFields(
      context,
      'Correct ${db.value(profile, 'full_name')}’s attendance',
      [
        choice('new_status', 'Status', const {
          'present': 'Present',
          'absent': 'Absent',
        }),
        const FieldSpec(
          'explanation',
          'Correction reason',
          required: true,
          lines: 3,
        ),
      ],
      initial: {
        'new_status': status,
        'session_key': session['id'],
        'student_key': row['student_id'],
      },
    );
    if (payload != null) {
      await mutate('admin_correct', payload, 'Attendance correction recorded.');
    }
  }

  Widget communications(_AdminData data) {
    final holiday = index == 10 || index == 12;
    final visible = holiday && holidayDay != null
        ? data.items.where((event) => event['event_date'] == holidayDay)
        : data.items;
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          adminDestinations[index].label,
          action: FilledButton.icon(
            onPressed: saving ? null : () => publish(data),
            icon: const Icon(Icons.add),
            label: Text(holiday ? 'Add holiday' : 'Publish message'),
          ),
        ),
        if (data.items.length >= recordLimit) olderRecords(),
        if (holiday) ...[
          holidayCalendar(data),
          if (holidayDay != null)
            Panel(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        saving ||
                            holidayDay!.compareTo(db.dayKey(clock.now())) <= 0
                        ? null
                        : () => copyWeekday(holidayDay!),
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Copy a weekday to this date'),
                  ),
                  if (!data.items.any(
                    (r) =>
                        r['event_date'] == holidayDay &&
                        r['active'] == true &&
                        r['weekly'] == true,
                  ))
                    TextButton(
                      onPressed:
                          saving ||
                              holidayDay!.compareTo(db.dayKey(clock.now())) < 0
                          ? null
                          : () => mutate('admin_set_holiday_exception', {
                              'target_day': holidayDay,
                              'working_day': false,
                            }, 'Recurring rule restored for this date.'),
                      child: const Text('Reapply weekly holiday rule'),
                    ),
                ],
              ),
            ),
        ],
        if (holiday && data.rules.isNotEmpty) ...[
          const PageTitle(
            'Upcoming Holidays',
            subtitle: 'Sundays and scheduled holidays are excluded automatically',
          ),
          Panel(
            padding: 13,
            child: Column(
              children: [
                for (final row in data.rules.take(10))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.celebration_outlined),
                    title: Text(db.value(row, 'title')),
                    subtitle: Text(db.displayDay(db.value(row, 'holiday_date'))),
                    trailing: StatusTag(row['active'] == true ? 'active' : 'inactive'),
                  ),
              ],
            ),
          ),
        ],
        if (visible.isEmpty) const EmptyMessage('No records match this view.'),
        for (final row in visible)
          Panel(
            padding: 13,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(db.value(row, 'title')),
              subtitle: Text(
                holiday
                    ? '${db.displayDay(db.value(row, 'event_date'))} · ${audience(row, data)}\n${db.value(row, 'description')}'
                    : '${db.value(row, 'body')}\n${(row['profiles'] as Map?)?['full_name'] ?? ''}',
              ),
              trailing:
                  holiday && row['weekly'] == true && row['active'] == true
                  ? IconButton(
                      tooltip: 'Make this date a working day',
                      icon: const Icon(Icons.event_available_outlined),
                      onPressed:
                          saving ||
                              db
                                      .value(row, 'event_date')
                                      .compareTo(db.dayKey(clock.now())) <
                                  0
                          ? null
                          : () async {
                              if (await confirm(
                                context,
                                'Make this a working day?',
                                'Skip the recurring holiday on ${db.displayDay(db.value(row, 'event_date'))}.',
                                'Make working day',
                              )) {
                                await mutate('admin_set_holiday_exception', {
                                  'target_day': row['event_date'],
                                  'working_day': true,
                                }, 'This date is now a working day.');
                              }
                            },
                    )
                  : holiday && row['active'] == true
                  ? IconButton(
                      tooltip: 'Withdraw holiday',
                      icon: const Icon(Icons.event_busy_outlined),
                      onPressed: saving
                          ? null
                          : () async {
                              if (await confirm(
                                context,
                                'Withdraw holiday?',
                                'Eligible future classes will be restored.',
                                'Withdraw',
                              )) {
                                await mutate('admin_remove_holiday', {
                                  'holiday_key': row['id'],
                                });
                              }
                            },
                    )
                  : holiday &&
                        row['weekly'] != true &&
                        db
                                .value(row, 'event_date')
                                .compareTo(db.dayKey(clock.now())) >=
                            0
                  ? IconButton(
                      tooltip: 'Restore withdrawn holiday',
                      icon: const Icon(Icons.undo_rounded),
                      onPressed: saving
                          ? null
                          : () async {
                              if (await confirm(
                                context,
                                'Restore holiday?',
                                'Put this date back on the holiday calendar.',
                                'Restore holiday',
                              )) {
                                await mutate('admin_restore_holiday', {
                                  'holiday_key': row['id'],
                                }, 'Holiday restored.');
                              }
                            },
                    )
                  : holiday
                  ? const StatusTag('withdrawn')
                  : null,
            ),
          ),
      ],
    );
  }

  Widget holidayCalendar(_AdminData data) {
    final dates = data.items
        .where((event) => event['active'] == true)
        .map((event) => db.value(event, 'event_date'))
        .toSet();
    void shift(int amount) => setState(() {
      holidayMonth = DateTime(holidayMonth.year, holidayMonth.month + amount);
      holidayDay = null;
    });
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 7,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => shift(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Text(
                DateFormat('MMMM yyyy').format(holidayMonth),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => shift(1),
                icon: const Icon(Icons.chevron_right),
              ),
              if (holidayDay != null)
                TextButton(
                  onPressed: () => setState(() => holidayDay = null),
                  child: const Text('Show all dates'),
                ),
            ],
          ),
          Wrap(
            spacing: 5,
            runSpacing: 2,
            children: [
              for (
                var day = 1;
                day <=
                    DateTime(holidayMonth.year, holidayMonth.month + 1, 0).day;
                day++
              )
                Builder(
                  builder: (context) {
                    final key = db.dayKey(
                      DateTime(holidayMonth.year, holidayMonth.month, day),
                    );
                    final hasHoliday = dates.contains(key);
                    return FilterChip(
                      label: Text('$day${hasHoliday ? ' •' : ''}'),
                      selected: holidayDay == key,
                      tooltip:
                          '${db.displayDay(key)}${hasHoliday ? ' · Active holiday' : ''}',
                      onSelected: (checked) =>
                          setState(() => holidayDay = checked ? key : null),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  String audience(db.Row row, _AdminData data) {
    if (row['college_wide'] == true) {
      return 'All students';
    }
    final branches = names(data.branches);
    final groups = names(data.groups);
    return [
      for (final target in db.rows(row['event_branches']))
        if (branches[target['branch_id']] != null)
          branches[target['branch_id']]!,
      for (final target in db.rows(row['event_lab_groups']))
        if (groups[target['lab_group_id']] != null)
          groups[target['lab_group_id']]!,
    ].join(', ');
  }

  Future<void> publish(_AdminData data) async {
    final holiday = index == 10 || index == 12;
    final allKey = holiday ? 'college_wide' : 'everyone';
    final payload = await editFields(
      context,
      holiday ? 'Mark holiday' : 'Publish message',
      [
        if (!holiday) const FieldSpec('title', 'Title', required: true),
        if (holiday)
          const FieldSpec(
            'event_date',
            'Holiday date',
            kind: FieldKind.date,
            required: true,
          ),
        if (!holiday)
          const FieldSpec(
            'body',
            'Message',
            required: true,
            lines: 3,
          ),
        FieldSpec(
          allKey,
          'All students',
          kind: FieldKind.toggle,
          hint:
              'Choose specific branches or lab groups below when this is off.',
        ),
        multiple(
          'branches',
          'Selected branches',
          names(data.branches, active: true),
        ),
        multiple(
          'lab_groups',
          'Selected lab groups',
          names(data.groups, active: true),
        ),
      ],
      initial: {
        allKey: false,
        if (holiday) 'title': 'Holiday',
        if (holiday) 'event_date': holidayDay,
        if (holiday) 'event_kind': 'holiday',
        if (index == 13) 'inbox_only': true,
      },
      action: holiday ? 'Mark holiday' : 'Publish',
    );
    if (payload != null) {
      await mutate(holiday ? 'admin_holiday' : 'admin_publish', {
        'data': payload,
      });
    }
  }

  Widget report(_AdminData data) {
    final entries = data.items;
    final labels = {
      'branch': 'By branch',
      'lab_group': 'By lab group',
      'subject': 'By subject',
      'student': 'By student',
      'combined': 'Combined classes',
      'week': 'Weekly trends',
    };
    final headline = adminDestinations[index].label;
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          headline,
          subtitle: 'Conducted student sessions within the selected dates',
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            dateButton(),
            SizedBox(
              width: 190,
              child: DropdownButtonFormField<String>(
                initialValue: dimension,
                decoration: const InputDecoration(labelText: 'Group by'),
                items: [
                  for (final item in labels.entries)
                    DropdownMenuItem(value: item.key, child: Text(item.value)),
                ],
                onChanged: (value) {
                  dimension = value ?? dimension;
                  unawaited(refresh());
                },
              ),
            ),
            FilterChip(
              label: const Text('Below minimum only'),
              selected: below,
              onSelected: (value) {
                below = value;
                unawaited(refresh());
              },
            ),
          ],
        ),
        if (entries.isEmpty)
          const EmptyMessage('No conducted attendance matches this report.'),
        if (entries.isNotEmpty) ...[
          AdaptiveTiles(
            minimum: 220,
            children: [
              Metric(
                'Report rows',
                '${entries.length}',
                Icons.table_chart_outlined,
              ),
              Metric(
                'Conducted student sessions',
                '${entries.fold(0, (sum, row) => sum + db.number(row, 'total'))}',
                Icons.fact_check_outlined,
              ),
              Metric(
                'Present marks',
                '${entries.fold(0, (sum, row) => sum + db.number(row, 'attended'))}',
                Icons.check_circle_outline,
              ),
            ],
          ),
          ExportActions(
            name: 'attendx-admin-$dimension',
            heading:
                '$headline · ${labels[dimension]} · ${db.dayKey(from)} to ${db.dayKey(to)}',
            headers: const [
              'Group',
              'Conducted',
              'Present',
              'Absent',
              'Attendance',
            ],
            entries: [
              for (final row in entries)
                [
                  db.value(row, 'label'),
                  db.value(row, 'total'),
                  db.value(row, 'attended'),
                  db.value(row, 'missed'),
                  '${db.value(row, 'percentage')}%',
                ],
            ],
          ),
        ],
        for (final row in entries)
          Panel(
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        db.value(row, 'label'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    Text('${db.value(row, 'percentage')}%'),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (num.tryParse(db.value(row, 'percentage')) ?? 0) / 100,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 6),
                Text(
                  '${db.value(row, 'total')} conducted · ${db.value(row, 'attended')} present · ${db.value(row, 'missed')} absent',
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget auditItem(db.Row row) => Panel(
    padding: 12,
    child: ExpansionTile(
      shape: const Border(),
      collapsedShape: const Border(),
      title: Text(
        '${db.titleCase(db.value(row, 'action'))} · ${db.titleCase(db.value(row, 'entity'))}',
      ),
      subtitle: Text(
        '${DateFormat('d MMM y, HH:mm').format(clock.date(db.value(row, 'created_at')))} · ${db.value(row, 'actor')}',
      ),
      children: [
        if (row['entity'] == 'attendance' &&
            row['action'] == 'UPDATE' &&
            (row['after_data'] as Map?)?['correction_reason'] != null)
          TextButton.icon(
            icon: const Icon(Icons.undo_rounded),
            label: const Text('Undo correction'),
            onPressed: saving
                ? null
                : () async {
                    if (await confirm(
                      context,
                      'Undo this correction?',
                      'Restore the previous attendance mark if it has not changed since this correction.',
                      'Undo correction',
                    )) {
                      await mutate('admin_undo_attendance_change', {
                        'audit_key': row['id'],
                      }, 'Previous mark restored.');
                    }
                  },
          ),
        if (row['record_key'] != null)
          ListTile(
            dense: true,
            title: const Text('Record ID'),
            subtitle: SelectableText(db.value(row, 'record_key')),
          ),
        if (row['before_data'] != null)
          ListTile(
            dense: true,
            title: const Text('Before'),
            subtitle: SelectableText(db.value(row, 'before_data')),
          ),
        if (row['after_data'] != null)
          ListTile(
            dense: true,
            title: const Text('After'),
            subtitle: SelectableText(db.value(row, 'after_data')),
          ),
      ],
    ),
  );

  Widget settings(db.Row config) => PageBody(
    onRefresh: refresh,
    children: [
      PageTitle(
        'Application settings',
        action: FilledButton.icon(
          onPressed: saving ? null : () => editSettings(config),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Edit settings'),
        ),
      ),
      AdaptiveTiles(
        children: [
          Metric(
            'Attendance minimum',
            db.percentage(db.number(config, 'threshold_bps') / 100),
            Icons.percent,
          ),
          Metric(
            'College time zone',
            db.value(config, 'timezone'),
            Icons.public,
          ),
          const Metric(
            'Student access',
            'Admin approval',
            Icons.how_to_reg_outlined,
          ),
          const Metric(
            'Student attendance',
            'All day',
            Icons.edit_calendar_outlined,
          ),
        ],
      ),
    ],
  );

  Future<void> editSettings(db.Row config) async {
    final payload = await editFields(
      context,
      'Edit application settings',
      const [
        FieldSpec(
          'threshold',
          'Attendance minimum (%)',
          kind: FieldKind.number,
          required: true,
        ),
        FieldSpec(
          'timezone',
          'IANA time zone',
          required: true,
          hint: 'Example: Asia/Kolkata',
        ),
      ],
      initial: {
        ...config,
        'threshold': db.number(config, 'threshold_bps') / 100,
      },
    );
    if (payload == null || !mounted) return;
    final threshold = double.tryParse(payload.remove('threshold').toString());
    if (threshold == null || threshold <= 0 || threshold > 100) {
      toast(context, 'Enter a threshold above 0% and at most 100%.');
      return;
    }
    payload['threshold_bps'] = (threshold * 100).round();
    payload['mark_before'] = config['mark_before'];
    payload['mark_after'] = config['mark_after'];
    await mutate('admin_settings', {'data': payload});
  }

  @override
  Widget build(BuildContext context) => AsyncContent(
    future: request,
    retry: refresh,
    loadingScene: switch (index) {
      1 || 4 || 19 => LoadingScene.people,
      2 || 3 || 5 || 6 => LoadingScene.subjects,
      7 || 8 || 18 || 21 || 23 => LoadingScene.timetable,
      9 || 11 || 16 => LoadingScene.records,
      10 || 22 => LoadingScene.exams,
      12 || 13 => LoadingScene.inbox,
      14 || 15 => LoadingScene.reports,
      17 => LoadingScene.settings,
      20 => LoadingScene.backup,
      _ => LoadingScene.overview,
    },
    builder: (data) => switch (index) {
      0 => overview(data.summary),
      1 => students(data),
      2 || 3 || 5 || 6 => catalog(data),
      4 => mapping(data),
      7 || 8 || 9 || 11 => schedule(data),
      10 || 12 || 13 => communications(data),
      14 || 15 => report(data),
      16 => PageBody(
        onRefresh: refresh,
        children: [
          const PageTitle('Audit log'),
          if (data.items.length >= recordLimit) olderRecords(),
          if (data.items.isEmpty)
            const EmptyMessage('No administrative changes have been recorded.'),
          for (final row in data.items) auditItem(row),
        ],
      ),
      18 || 21 => weeklySchedule(data),
      19 => supportDesk(data),
      20 => maintenance(data.summary),
      22 => examCalendar(data),
      23 => semesterBoard(data),
      _ => settings(data.summary),
    },
  );
}

class _AdminData {
  const _AdminData({
    this.items = const [],
    this.branches = const [],
    this.groups = const [],
    this.subjects = const [],
    this.components = const [],
    this.summary = const {},
    this.rules = const [],
    this.codes = const [],
    this.deletionRequests = const [],
  });
  final List<db.Row> items,
      branches,
      groups,
      subjects,
      components,
      rules,
      codes,
      deletionRequests;
  final db.Row summary;
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
