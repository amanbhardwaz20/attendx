part of 'admin.dart';

extension _PlanningPanels on _AdminPageState {
  Future<void> catalogAction(
    String action,
    String resource,
    _AdminData data,
    db.Row row,
  ) async {
    if (action == 'edit') {
      await editCatalog(resource, data, row);
      return;
    }
    final restore = action == 'restore';
    final name = db.value(row, 'name');
    if (await confirm(
      context,
      restore ? 'Restore $name?' : 'Archive $name?',
      restore
          ? 'Return this record to the active catalog.'
          : 'Existing classes and attendance are kept. You can restore this record from its action menu.',
      restore ? 'Restore record' : 'Archive record',
    )) {
      await mutate('admin_set_catalog_active', {
        'resource': resource,
        'item_key': row['id'],
        'enabled': restore,
      }, restore ? 'Record restored.' : 'Record archived.');
    }
  }

  List<Widget> enrollmentPanels(_AdminData data) {
    final branches = names(data.branches);
    final groups = names(data.groups);
    return [
      PageTitle(
        'Enrollment ranges',
        action: FilledButton.tonalIcon(
          onPressed: saving ? null : () => enrollmentEditor(data, 'placement'),
          icon: const Icon(Icons.add),
          label: const Text('Add range or exact ID'),
        ),
      ),
      const Text(
        'An exact ID wins first. For overlapping ranges, higher priority wins. Narrower ranges break ties.',
      ),
      if (data.rules.isEmpty)
        const EmptyMessage('No enrollment ranges configured.'),
      for (final row in data.rules)
        ruleTile(
          data,
          row,
          'placement',
          row['first_id'] == row['last_id']
              ? db.value(row, 'first_id')
              : '${db.value(row, 'first_id')} – ${db.value(row, 'last_id')}',
          '${branches[row['branch_id']] ?? '—'} · ${groups[row['lab_group_id']] ?? '—'} · priority ${db.value(row, 'priority')}',
        ),
      PageTitle(
        'Branch digits',
        action: FilledButton.tonalIcon(
          onPressed: saving ? null : () => enrollmentEditor(data, 'code'),
          icon: const Icon(Icons.add),
          label: const Text('Add digit rule'),
        ),
      ),
      const Text(
        'Positions start at 1 from the left. A longer matching prefix takes precedence.',
      ),
      if (data.codes.isEmpty)
        const EmptyMessage('No branch digit rules configured.'),
      for (final row in data.codes)
        ruleTile(
          data,
          row,
          'code',
          'Position ${db.value(row, 'digit_position')}, digit ${db.value(row, 'digit')}',
          '${branches[row['branch_id']] ?? '—'} · ${db.value(row, 'prefix').ifEmpty('any prefix')}',
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: previewPlacement,
          icon: const Icon(Icons.manage_search),
          label: const Text('Test a college ID'),
        ),
      ),
    ];
  }

  Widget ruleTile(
    _AdminData data,
    db.Row row,
    String kind,
    String title,
    String caption,
  ) => Panel(
    padding: 12,
    child: ListTile(
      title: Text(title),
      subtitle: Text(caption),
      contentPadding: EdgeInsets.zero,
      trailing: PopupMenuButton<String>(
        tooltip: 'Enrollment rule actions',
        enabled: !saving,
        itemBuilder: (_) => const [
          PopupMenuItem(value: 'edit', child: Text('Edit rule')),
          PopupMenuItem(value: 'delete', child: Text('Delete rule')),
        ],
        onSelected: (value) async {
          if (value == 'edit') {
            await enrollmentEditor(data, kind, row);
          } else if (await confirm(
            context,
            'Delete this rule?',
            'This stops using the rule for new suggestions. Existing student placements are kept.',
            'Delete rule',
          )) {
            await mutate('admin_enrollment_rule', {
              'rule_type': kind,
              'data': {'id': row['id'], 'delete': true},
            }, 'Rule deleted.');
          }
        },
      ),
    ),
  );

  Future<void> enrollmentEditor(
    _AdminData data,
    String kind, [
    db.Row? row,
  ]) async {
    final code = kind == 'code';
    final result = await editFields(
      context,
      code ? 'Branch digit rule' : 'Enrollment placement rule',
      [
        if (code) ...[
          const FieldSpec(
            'prefix',
            'Optional ID prefix',
            hint: 'Example 2026150. Leave blank for any prefix.',
          ),
          const FieldSpec(
            'digit_position',
            'Digit position from the left',
            kind: FieldKind.number,
            required: true,
            hint: 'Example 8 for 20261504063.',
          ),
          choice('digit', 'Digit', {for (var n = 0; n < 10; n++) '$n': '$n'}),
        ] else ...[
          const FieldSpec(
            'first_id',
            'First or only college ID',
            required: true,
          ),
          const FieldSpec(
            'last_id',
            'Last college ID',
            hint:
                'Leave blank for one exact ID. Ranges need equal-length numeric IDs.',
          ),
          const FieldSpec(
            'priority',
            'Priority',
            kind: FieldKind.number,
            hint: 'Higher wins when numeric ranges overlap.',
          ),
        ],
        choice('branch_id', 'Branch', names(data.branches, active: true)),
        if (!code)
          choice('lab_group_id', 'Lab group', names(data.groups, active: true)),
      ],
      initial: row ?? {},
    );
    if (result != null) {
      await mutate('admin_enrollment_rule', {
        'rule_type': kind,
        'data': result,
      }, 'Enrollment rule saved.');
    }
  }

  Future<void> previewPlacement() async {
    final result = await editFields(context, 'Test a college ID', [
      const FieldSpec('id', 'College ID', required: true),
    ], action: 'Check');
    if (!mounted || result == null) return;
    try {
      final suggestion = db.record(
        await repo.call('suggest_enrollment', {'college_id': result['id']}),
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(result['id'] as String),
          content: Text(
            'Branch  ${db.value(suggestion, 'branch', 'No match')}\nLab group  ${db.value(suggestion, 'lab_group', 'No match')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    }
  }

  static const weekdays = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  Widget weeklySchedule(_AdminData data) {
    final combined = index == 21;
    final subjects = names(data.subjects);
    final branches = names(data.branches);
    final groups = names(data.groups);
    final visible =
        data.items.where((row) {
          final plan = db.record(row['payload']);
          final labGroups = plan['lab_groups'] as List? ?? const [];
          return (!combined ||
                  (plan['branches'] as List? ?? const []).length > 1) &&
              (branch == null ||
                  (plan['branches'] as List? ?? const []).contains(branch)) &&
              (group == null ||
                  labGroups.isEmpty ||
                  labGroups.contains(group)) &&
              (weeklyDay == null ||
                  DateTime.parse(
                        db.value(row, 'starts_on'),
                      ).weekday.toString() ==
                      weeklyDay);
        }).toList()..sort((left, right) {
          final day = DateTime.parse(db.value(left, 'starts_on')).weekday
              .compareTo(DateTime.parse(db.value(right, 'starts_on')).weekday);
          return day != 0
              ? day
              : db
                    .value(db.record(left['payload']), 'start_time')
                    .compareTo(
                      db.value(db.record(right['payload']), 'start_time'),
                    );
        });
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          combined ? 'Weekly combined classes' : 'Weekly timetable',
          subtitle: combined
              ? 'Schedule one repeating class for multiple branches.'
              : 'Choose a branch, lab group and weekday to plan their classes.',
          action: FilledButton.icon(
            onPressed: saving ? null : () => weeklyEditor(data),
            icon: const Icon(Icons.add),
            label: Text(
              combined ? 'Add weekly combined class' : 'Add weekly class',
            ),
          ),
        ),
        Panel(
          padding: 14,
          child: Wrap(
            spacing: 7,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('All days'),
                selected: weeklyDay == null,
                onSelected: (_) {
                  weeklyDay = null;
                  unawaited(refresh());
                },
              ),
              for (var i = 0; i < 7; i++)
                ChoiceChip(
                  label: Text(weekdays[i].substring(0, 3)),
                  selected: weeklyDay == '${i + 1}',
                  onSelected: (_) {
                    weeklyDay = '${i + 1}';
                    unawaited(refresh());
                  },
                ),
            ],
          ),
        ),
        if (semester != null) semesterContext(),
        if (!combined && semester != null && semester!['closed_at'] == null)
          weekTools(data),
        if (!combined)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Weekly college holidays',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                Text(
                  data.rules.isEmpty
                      ? 'No recurring holidays.'
                      : data.rules
                            .map(
                              (row) => weekdays[db.number(row, 'weekday') - 1],
                            )
                            .join(', '),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: saving
                          ? null
                          : () => editWeeklyHolidays(data, weekdays),
                      child: const Text('Edit weekly holidays'),
                    ),
                    TextButton(
                      onPressed: saving
                          ? null
                          : () => mutate(
                              'admin_refresh_weekly',
                              {},
                              'Upcoming calendar refreshed.',
                            ),
                      child: const Text('Refresh upcoming dates'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            selectFilter('Branch', branch, branches, (value) => branch = value),
            selectFilter('Lab group', group, groups, (value) => group = value),
            if (!combined &&
                semester == null &&
                data.items.any((row) => row['active'] == true))
              TextButton.icon(
                onPressed: saving ? null : endWeeklySchedule,
                icon: const Icon(Icons.event_busy_outlined),
                label: const Text('End weekly timetable'),
              ),
          ],
        ),
        if (visible.isEmpty)
          const EmptyMessage('No weekly classes match these filters.'),
        for (var dayIndex = 1; dayIndex <= 7; dayIndex++)
          if (visible.any(
            (row) =>
                DateTime.parse(db.value(row, 'starts_on')).weekday == dayIndex,
          )) ...[
            Text(
              weekdays[dayIndex - 1],
              style: Theme.of(context).textTheme.titleLarge,
            ),
            for (final row in visible.where(
              (row) =>
                  DateTime.parse(db.value(row, 'starts_on')).weekday ==
                  dayIndex,
            ))
              Builder(
                builder: (context) {
                  final payload = db.record(row['payload']);
                  final scope = [
                    for (final id in payload['branches'] as List? ?? const [])
                      if (branches[id] != null) branches[id]!,
                    for (final id in payload['lab_groups'] as List? ?? const [])
                      if (groups[id] != null) groups[id]!,
                  ].join(' · ');
                  return Panel(
                    padding: 12,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: Theme.of(
                          context,
                        ).colorScheme.primaryContainer,
                        child: Icon(
                          payload['kind'] == 'lab'
                              ? Icons.biotech_outlined
                              : Icons.schedule_outlined,
                        ),
                      ),
                      title: Text(
                        subjects[payload['subject_id']] ?? 'Archived subject',
                      ),
                      subtitle: Text(
                        '${db.value(payload, 'start_time')}–${db.value(payload, 'end_time')} · ${db.value(payload, 'location')}\n$scope\nFrom ${db.displayDay(db.value(row, 'starts_on'))}${row['active'] == true ? '' : ' · Paused'}${row['ends_on'] == null ? '' : ' · Ends ${db.displayDay(db.value(row, 'ends_on'))}'}${row['last_error'] == null ? '' : '\n${db.value(row, 'last_error')}'}',
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: 'Weekly class actions',
                        enabled: !saving,
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit weekly class'),
                          ),
                          const PopupMenuItem(
                            value: 'duplicate',
                            child: Text('Copy for another group'),
                          ),
                          if (row['active'] != true)
                            const PopupMenuItem(
                              value: 'resume',
                              child: Text('Resume weekly class'),
                            ),
                          if (row['active'] == true)
                            const PopupMenuItem(
                              value: 'end_week',
                              child: Text('Set last week'),
                            ),
                          if (row['active'] == true)
                            const PopupMenuItem(
                              value: 'pause',
                              child: Text('Stop repeating'),
                            ),
                        ],
                        onSelected: (action) async {
                          if (action == 'edit') {
                            await weeklyEditor(data, row);
                          } else if (action == 'duplicate') {
                            await weeklyEditor(data, row, true);
                          } else if (action == 'end_week') {
                            await endWeeklyAt(row);
                          } else if (action == 'resume') {
                            await weeklyEditor(data, row);
                          } else if (await confirm(
                            context,
                            'Stop this weekly class?',
                            'Upcoming generated classes that are still unopened will be removed. Past classes and individual exceptions are kept.',
                            'Stop repeating',
                          )) {
                            await mutate('admin_weekly_slot', {
                              'data': {'id': row['id'], 'active': false},
                            }, 'Weekly class paused.');
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
          ],
      ],
    );
  }

  Future<void> endWeeklySchedule() async {
    final today = clock.now();
    final suggested = today.add(Duration(days: 7 - today.weekday));
    final form = await editFields(
      context,
      'End weekly timetable',
      [
        const FieldSpec(
          'last',
          'Keep classes through',
          kind: FieldKind.date,
          required: true,
          hint:
              'This applies to repeating plans that have started by the chosen date.',
        ),
      ],
      initial: {'last': db.dayKey(suggested)},
      action: 'Continue',
    );
    if (form == null || !mounted) return;
    if (await confirm(
      context,
      'End these weekly plans?',
      branch == null && group == null
          ? 'Repeating plans across all branches, lab groups and weekdays will end after the selected date.'
          : 'Repeating plans matching the branch and lab group filters will end after this date, including shared classes and all weekdays.',
      'End weekly timetable',
    )) {
      await mutate('admin_end_weekly_schedule', {
        'last_day': form['last'],
        'branch_key': branch,
        'group_key': group,
      });
    }
  }

  Future<void> endWeeklyAt(db.Row row) async {
    final today = clock.now();
    final sunday = today.add(Duration(days: 7 - today.weekday));
    final result = await editFields(
      context,
      'Set the last week',
      [
        const FieldSpec(
          'last',
          'Last date to run',
          kind: FieldKind.date,
          required: true,
          hint: 'Sessions after this date are removed from the repeating plan.',
        ),
      ],
      initial: {'last': row['ends_on'] ?? db.dayKey(sunday)},
      action: 'Save end date',
    );
    if (result != null) {
      await mutate('admin_set_weekly_end', {
        'slot_key': row['id'],
        'last_day': result['last'],
      }, 'Weekly end date saved.');
    }
  }

  Future<void> copyWeekday(String day) async {
    final form = await editFields(context, 'Copy weekly classes', [
      choice('weekday', 'Source weekday', {
        for (var i = 0; i < 7; i++) '${i + 1}': weekdays[i],
      }),
    ], action: 'Copy to ${db.displayDay(day)}');
    if (form != null) {
      await mutate('admin_copy_weekday', {
        'source_weekday': int.parse(form['weekday'] as String),
        'target_day': day,
      });
    }
  }

  Future<void> editWeeklyHolidays(
    _AdminData data,
    List<String> weekdays,
  ) async {
    final result = await editFields(
      context,
      'Weekly college holidays',
      [
        multiple('days', 'Days off', {
          for (var i = 0; i < 7; i++) '${i + 1}': weekdays[i],
        }),
      ],
      initial: {'days': data.rules.map((r) => db.value(r, 'weekday')).toList()},
    );
    if (result != null) {
      await mutate('admin_weekly_holidays', {
        'days': (result['days'] as List)
            .map((d) => int.parse(d as String))
            .toList(),
      }, 'Weekly holidays updated.');
    }
  }

  Future<void> weeklyEditor(
    _AdminData data, [
    db.Row? slot,
    bool duplicate = false,
    _DraftEdit? draft,
  ]) async {
    final old = slot == null ? <String, dynamic>{} : db.record(slot['payload']);
    final first = await editFields(
      context,
      'Weekly class subject',
      [choice('subject_id', 'Subject', names(data.subjects, active: true))],
      initial: {'subject_id': old['subject_id']},
      action: 'Continue',
    );
    if (!mounted || first == null) return;
    final chosen = data.subjects.firstWhere(
      (s) => s['id'] == first['subject_id'],
    );
    final format = db.value(chosen, 'teaching_kind', 'lecture');
    final kind = format == 'lecture' && old['kind'] == 'tutorial'
        ? 'tutorial'
        : format;
    final lab = format == 'lab';
    final components = data.components
        .where((c) => c['subject_id'] == chosen['id'] && c['active'] == true)
        .toList();
    final tomorrow = clock.now().add(const Duration(days: 1));
    final day = int.tryParse(weeklyDay ?? '');
    final initialDay = day == null
        ? tomorrow
        : tomorrow.add(Duration(days: (7 + day - tomorrow.weekday) % 7));
    final result = await editFields(
      context,
      draft != null
          ? 'Class in the new week'
          : duplicate
          ? 'Copy weekly class'
          : slot == null
          ? (index == 21 ? 'Add weekly combined class' : 'Add weekly class')
          : 'Edit weekly class',
      [
        if (draft != null)
          choice('starts_on', 'Repeat every', draft.days)
        else
          const FieldSpec(
            'starts_on',
            'First date',
            kind: FieldKind.date,
            required: true,
            hint: 'The class repeats on this weekday.',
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
        if (lab) choice('component_id', 'Lab component', names(components)),
        if (format == 'lecture')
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
          hint: index == 21 ? 'Choose at least two branches.' : null,
        ),
        multiple(
          'lab_groups',
          'Eligible lab groups',
          names(data.groups, active: true),
          required: lab,
          hint: lab ? null : 'Leave empty for all eligible groups.',
        ),
        const FieldSpec(
          'overlap_reason',
          'Overlap authorization reason',
          hint: 'Fill in only for an intentional overlap.',
        ),
      ],
      initial: {
        'start_time': '09:00',
        'end_time': '10:00',
        ...old,
        'subject_id': chosen['id'],
        'kind': kind,
        'component_id':
            lab &&
                old['subject_id'] == chosen['id'] &&
                old['component_id'] != null
            ? old['component_id']
            : lab && components.length == 1
            ? components.single['id']
            : null,
        if (slot == null && branch != null) 'branches': [branch!],
        if (slot == null && group != null) 'lab_groups': [group!],
        if (draft != null) ...{
          if (slot == null) 'branches': draft.branches,
          if (slot == null) 'lab_groups': draft.groups,
          'starts_on': draft.days.containsKey(old['starts_on'])
              ? old['starts_on']
              : draft.days.keys.first,
          'overlap_reason': '',
        } else
          'starts_on': duplicate
              ? db.dayKey(withinTerm(initialDay))
              : (slot?['starts_on'] ?? db.dayKey(withinTerm(initialDay))),
        'active': true,
        if (draft == null && slot != null && !duplicate) 'id': slot['id'],
      },
    );
    if (result != null && mounted) {
      if (index == 21 && (result['branches'] as List? ?? const []).length < 2) {
        toast(context, 'Choose at least two branches for a combined class.');
        return;
      }
      if (draft != null) {
        if (db
                .value(result, 'end_time')
                .compareTo(db.value(result, 'start_time')) <=
            0) {
          toast(
            context,
            'End time must be later than start time. Draft unchanged.',
          );
          return;
        }
        draft.save(result);
        return;
      }
      if (semesterId != null) result['semester_id'] = semesterId;
      await mutate('admin_weekly_slot', {
        'data': result,
      }, 'Weekly timetable saved.');
    }
  }

  String supportTimestamp(db.Row row, String key) {
    final raw = db.value(row, key);
    if (DateTime.tryParse(raw) == null) return '—';
    return DateFormat('d MMM yyyy · HH:mm').format(clock.date(raw));
  }

  String supportPlacement(db.Row row, String branch, String group) {
    final values = [
      db.value(row, branch),
      db.value(row, group),
    ].where((value) => value.isNotEmpty);
    return values.isEmpty ? '—' : values.join(' · ');
  }

  Widget supportDetail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Text(value.isEmpty ? '—' : value),
      ],
    ),
  );

  Widget attendanceApplication(db.Row row) {
    final previous = db.value(row, 'recorded_status');
    final current = db.value(row, 'current_status');
    final desired = db.value(row, 'desired_status');
    final alreadyMatches = current == desired;
    final locked =
        row['semester_closed_at'] != null ||
        ['cancelled', 'holiday'].contains(current) ||
        row['exam_paused'] == true;
    final requested = db.titleCase(desired);
    final isPending = row['status'] == 'pending';
    final classTime = [
      if (db.value(row, 'starts_at').isNotEmpty)
        clock.time(db.value(row, 'starts_at')),
      if (db.value(row, 'ends_at').isNotEmpty)
        clock.time(db.value(row, 'ends_at')),
    ].join('–');
    String mark(String value) =>
        value == 'pending' ? 'No mark recorded' : db.titleCase(value);

    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const AccentIcon(Icons.edit_calendar_outlined, tone: 4),
            title: Text(db.value(row, 'student_name', 'Student')),
            subtitle: Text(db.value(row, 'college_id')),
            trailing: StatusTag(db.value(row, 'status')),
          ),
          const SizedBox(height: 8),
          ToneBanner(
            icon: Icons.fact_check_outlined,
            title: '${mark(current)} → $requested',
            message: previous.isEmpty
                ? 'Current mark and requested change'
                : 'Mark at submission · ${mark(previous)}',
            tone: 4,
          ),
          const SizedBox(height: 12),
          AdaptiveTiles(
            minimum: 185,
            children: [
              supportDetail(
                'Class',
                [
                  db.value(row, 'subject_name'),
                  db.value(row, 'subject_code'),
                  db.titleCase(db.value(row, 'kind')),
                  db.value(row, 'component_name'),
                ].where((value) => value.isNotEmpty).join(' · '),
              ),
              supportDetail(
                'Class date and time',
                [
                  db.displayDay(db.value(row, 'local_date')),
                  classTime,
                ].where((value) => value.isNotEmpty).join(' · '),
              ),
              supportDetail(
                'Class branch and group',
                supportPlacement(row, 'class_branch', 'class_group'),
              ),
              if (db.value(row, 'location').isNotEmpty)
                supportDetail('Room', db.value(row, 'location')),
              if (db.value(row, 'teacher').isNotEmpty)
                supportDetail('Teacher', db.value(row, 'teacher')),
              if (db.value(row, 'semester_title').isNotEmpty)
                supportDetail('Semester', db.value(row, 'semester_title')),
              supportDetail('Submitted', supportTimestamp(row, 'created_at')),
              if (row['reviewed_at'] != null)
                supportDetail('Reviewed', supportTimestamp(row, 'reviewed_at')),
            ],
          ),
          supportDetail('Student’s reason', db.value(row, 'reason')),
          if (isPending) ...[
            if (locked && !alreadyMatches)
              const Text(
                'Attendance is locked for this class. You can decline the request.',
              ),
            if (alreadyMatches)
              const Text(
                'This mark already matches the request. You can close it without changing attendance.',
              ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonal(
                  onPressed: saving || (locked && !alreadyMatches)
                      ? null
                      : () => reviewAttendance(row, true, alreadyMatches),
                  child: Text(alreadyMatches ? 'Resolve request' : 'Approve'),
                ),
                TextButton(
                  onPressed: saving
                      ? null
                      : () => reviewAttendance(row, false, false),
                  child: const Text('Decline'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> reviewAttendance(
    db.Row row,
    bool accepted,
    bool alreadyMatches,
  ) async {
    final action = !accepted
        ? 'Decline correction'
        : alreadyMatches
        ? 'Resolve request'
        : 'Approve correction';
    final student = db.value(row, 'student_name', 'this student');
    final desired = db.titleCase(db.value(row, 'desired_status'));
    final description = !accepted
        ? 'Decline the request from $student. Their attendance stays as recorded.'
        : alreadyMatches
        ? 'Close the request from $student. Their attendance is already marked $desired.'
        : 'Change the attendance mark for $student to $desired.';
    if (!await confirm(context, '$action?', description, action) || !mounted) {
      return;
    }
    await mutate(
      'admin_review_attendance',
      {'request_key': row['id'], 'accepted': accepted},
      !accepted
          ? 'Application declined.'
          : alreadyMatches
          ? 'Request resolved.'
          : 'Attendance corrected.',
    );
  }

  Widget supportDesk(_AdminData data) {
    final query = supportSearch.trim().toLowerCase();
    bool matches(db.Row row) {
      final pending = row['status'] == 'pending';
      return (supportStatus == 'all' ||
              pending == (supportStatus == 'pending')) &&
          [
            'student_name',
            'reason',
            'college_id',
            'subject_name',
            'kind',
          ].any((key) => db.value(row, key).toLowerCase().contains(query));
    }

    final corrections = switch (supportCategory) {
      ReviewSection.password ||
      ReviewSection.placement ||
      ReviewSection.deletions => const <db.Row>[],
      _ => data.rules.where(matches).toList(),
    };
    final other = data.items
        .where(matches)
        .where(
          (row) => switch (supportCategory) {
            ReviewSection.attendance ||
            ReviewSection.deletions => false,
            ReviewSection.password => row['kind'] == 'password',
            ReviewSection.placement =>
              row['kind'] == 'placement' || row['kind'] == 'semester',
            _ => true,
          },
        )
        .toList();
    final deletions = switch (supportCategory) {
      ReviewSection.attendance ||
      ReviewSection.password ||
      ReviewSection.placement => const <db.Row>[],
      _ => data.deletionRequests.where(matches).toList(),
    };
    final pending = [
      ...data.rules,
      ...data.items,
      ...data.deletionRequests,
    ].where((row) => row['status'] == 'pending').length;
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Student support',
          subtitle:
              '${widget.queueAvailable ? widget.reviewQueue.support : pending} awaiting review',
        ),
        Panel(
          padding: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                decoration: const InputDecoration(
                  labelText: 'Search student, college ID or subject',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: filterSupportText,
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final (section, label) in const [
                    (null, 'All types'),
                    (ReviewSection.attendance, 'Attendance'),
                    (ReviewSection.password, 'Password'),
                    (ReviewSection.placement, 'Branch or lab'),
                    (ReviewSection.deletions, 'Deletions'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected:
                          section ==
                          (supportCategory == ReviewSection.support
                              ? null
                              : supportCategory),
                      onSelected: (_) => chooseSupportCategory(section),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final (key, label) in const [
                    ('pending', 'Pending'),
                    ('reviewed', 'Reviewed'),
                    ('all', 'All requests'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: key == supportStatus,
                      onSelected: (_) => filterSupportStatus(key),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (corrections.isEmpty && other.isEmpty && deletions.isEmpty)
          EmptyMessage(
            supportStatus == 'pending' && query.isEmpty
                ? 'No requests awaiting review.'
                : 'No requests match these filters.',
          ),
        if (deletions.isNotEmpty)
          const PageTitle('Account deletion requests'),
        for (final row in deletions) deletionApplication(row),
        if (corrections.isNotEmpty) const PageTitle('Attendance corrections'),
        for (final row in corrections) attendanceApplication(row),
        if (other.isNotEmpty) const PageTitle('Password and placement'),
        for (final row in other) supportApplication(row),
      ],
    );
  }

  Widget supportApplication(db.Row row) {
    final name = db.value(row, 'student_name', 'Student');
    final kind = db.value(row, 'kind');
    final placement = kind == 'placement';
    final semesterChange = kind == 'semester';
    final type = placement
        ? 'Placement change'
        : semesterChange
        ? 'Semester change'
        : 'Password reset';
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: AccentIcon(
              placement
                  ? Icons.swap_horiz_outlined
                  : semesterChange
                  ? Icons.school_outlined
                  : Icons.lock_reset_outlined,
              tone: 3,
            ),
            title: Text(name),
            subtitle: Text('${db.value(row, 'college_id')} · $type'),
            trailing: StatusTag(db.value(row, 'status')),
          ),
          AdaptiveTiles(
            minimum: 185,
            children: [
              supportDetail(
                'Account status',
                db.titleCase(db.value(row, 'account_status')),
              ),
              if (!semesterChange)
                supportDetail(
                  'Current placement',
                  supportPlacement(row, 'current_branch', 'current_group'),
                ),
              if (placement)
                supportDetail(
                  'Requested placement',
                  supportPlacement(row, 'requested_branch', 'requested_group'),
                ),
              if (semesterChange) ...[
                supportDetail(
                  'Current semester',
                  'Semester ${row['current_semester'] ?? 1}',
                ),
                supportDetail(
                  'Requested semester',
                  'Semester ${row['requested_semester'] ?? 1}',
                ),
              ],
              supportDetail('Submitted', supportTimestamp(row, 'created_at')),
              if (row['resolved_at'] != null)
                supportDetail('Reviewed', supportTimestamp(row, 'resolved_at')),
            ],
          ),
          if (row['status'] == 'pending')
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.tonal(
                  onPressed: saving
                      ? null
                      : () async {
                          if (placement || semesterChange) {
                            await reviewSupport(row, true);
                          } else {
                            await issueTemporary(
                              db.value(row, 'student_id'),
                              name,
                            );
                          }
                        },
                  child: Text(
                    placement
                        ? 'Approve placement'
                        : semesterChange
                        ? 'Approve semester'
                        : 'Issue temporary password',
                  ),
                ),
                TextButton(
                  onPressed: saving ? null : () => reviewSupport(row, false),
                  child: const Text('Decline'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> reviewSupport(db.Row row, bool accepted) async {
    final isSemester = row['kind'] == 'semester';
    final action = accepted
        ? (isSemester ? 'Approve semester' : 'Approve placement')
        : 'Decline request';
    final description = accepted
        ? (isSemester
              ? 'Update ${db.value(row, 'student_name', 'this student')} to Semester ${row['requested_semester']}.'
              : 'The new branch and lab group will apply to unopened sessions. Attendance history is preserved.')
        : 'Decline the open request from ${db.value(row, 'student_name', 'this student')}.';
    if (!await confirm(context, '$action?', description, action) || !mounted) {
      return;
    }
    await mutate('admin_review_support', {
      'request_key': row['id'],
      'accepted': accepted,
    }, accepted ? (isSemester ? 'Semester updated.' : 'Placement updated.') : 'Request declined.');
  }

  Widget deletionApplication(db.Row row) {
    final name = db.value(row, 'student_name', 'Student');
    final id = db.value(row, 'college_id');
    final pending = row['status'] == 'pending';
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const AccentIcon(Icons.delete_forever_outlined, tone: 2),
            title: Text(name),
            subtitle: Text('$id · Account deletion request'),
            trailing: StatusTag(db.value(row, 'status')),
          ),
          AdaptiveTiles(
            minimum: 185,
            children: [
              supportDetail(
                'Placement',
                supportPlacement(row, 'branch_name', 'group_name'),
              ),
              supportDetail('Requested', supportTimestamp(row, 'created_at')),
              if (pending && row['scheduled_delete_at'] != null)
                supportDetail(
                  'Auto-approves',
                  supportTimestamp(row, 'scheduled_delete_at'),
                ),
              if (row['reviewed_at'] != null)
                supportDetail('Reviewed', supportTimestamp(row, 'reviewed_at')),
            ],
          ),
          if (row['reason'] != null && db.value(row, 'reason').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Reason: ${db.value(row, 'reason')}'),
          ],
          if (row['admin_note'] != null &&
              db.value(row, 'admin_note').isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Admin note: ${db.value(row, 'admin_note')}'),
          ],
          if (pending) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: saving ? null : () => reviewDeletion(row, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  icon: const Icon(Icons.delete_forever_outlined),
                  label: const Text('Approve & remove user'),
                ),
                OutlinedButton(
                  onPressed: saving ? null : () => reviewDeletion(row, false),
                  child: const Text('Decline'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> reviewDeletion(db.Row row, bool approved) async {
    final name = db.value(row, 'student_name', 'this student');
    final payload = await editFields(
      context,
      approved ? 'Approve account deletion' : 'Decline deletion request',
      [
        FieldSpec(
          'note_text',
          approved ? 'Audit note (optional)' : 'Reason for declining',
          required: !approved,
          lines: 3,
        ),
      ],
      action: approved ? 'Approve & remove' : 'Decline',
    );
    if (payload == null || !mounted) return;
    if (approved &&
        !await confirm(
          context,
          'Permanently remove $name?',
          'This anonymizes the student profile, deletes push tokens, closes open requests, and permanently disables sign-in.',
          'Approve & remove',
        )) {
      return;
    }
    await mutate('admin_review_deletion', {
      'request_key': row['id'],
      'approved_flag': approved,
      'note_text': payload['note_text'],
    }, approved ? 'Account deleted and anonymized.' : 'Deletion request declined.');
  }
}
