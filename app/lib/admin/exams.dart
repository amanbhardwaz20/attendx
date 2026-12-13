part of 'admin.dart';

extension _ExamPlanning on _AdminPageState {
  Widget examCalendar(_AdminData data) {
    final periods = data.items;
    final today = db.dayKey(clock.now());
    final future = periods.where(
      (period) => db.value(period, 'ends_on').compareTo(today) >= 0,
    );
    final past = periods.where(
      (period) => db.value(period, 'ends_on').compareTo(today) < 0,
    );
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Exam calendar',
          subtitle: 'Publish college-wide exam days and weeks',
          action: FilledButton.icon(
            onPressed: saving ? null : () => editExamPeriod(data),
            icon: const Icon(Icons.add),
            label: const Text('Add exam period'),
          ),
        ),
        if (semester != null) semesterContext(),
        const ToneBanner(
          icon: Icons.event_busy_outlined,
          title: 'Attendance pauses during exams',
          message:
              'Publish subject papers within an exam period. Add a teaching class or copy a weekday when those lessons should count.',
          tone: 3,
        ),
        Text(
          'Current and upcoming',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        if (future.isEmpty) const EmptyMessage('No exam days are scheduled.'),
        for (final period in future) examCard(period, today, data),
        if (past.isNotEmpty)
          Text(
            'Past exam periods',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        for (final period in past.toList().reversed)
          examCard(period, today, data),
      ],
    );
  }

  Widget examCard(db.Row period, String today, _AdminData data) {
    final begin = db.value(period, 'starts_on');
    final end = db.value(period, 'ends_on');
    final label = begin == end
        ? db.displayDay(begin)
        : '${db.displayDay(begin)} – ${db.displayDay(end)}';
    final notes = db.value(period, 'details');
    final editable = end.compareTo(today) >= 0;
    final canWithdraw = begin.compareTo(today) >= 0;
    final papers = db.rows(period['exam_papers'])
      ..sort(
        (a, b) => db.value(a, 'exam_date').compareTo(db.value(b, 'exam_date')),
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
              style: Theme.of(context).textTheme.titleLarge,
            ),
            subtitle: Text(notes.isEmpty ? label : '$label · $notes'),
            trailing: PopupMenuButton<String>(
              tooltip: 'Exam period actions',
              enabled: editable && !saving,
              onSelected: (action) {
                switch (action) {
                  case 'edit':
                    unawaited(editExamPeriod(data, period));
                  case 'delete':
                    unawaited(deleteExam(period));
                  case 'toggle':
                    unawaited(toggleExamPeriod(period));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'edit',
                  child: Text('Edit exam period'),
                ),
                if (canWithdraw)
                  PopupMenuItem(
                    value: 'toggle',
                    child: Text(
                      period['active'] == true
                          ? 'Withdraw exam period'
                          : 'Restore exam period',
                    ),
                  ),
                if (canWithdraw)
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete exam period'),
                  ),
              ],
            ),
          ),
          if (period['active'] != true) const StatusTag('withdrawn'),
          for (final paper in papers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const AccentIcon(
                Icons.article_outlined,
                tone: 4,
                size: 33,
              ),
              title: Text(db.value(db.record(paper['subjects']), 'name')),
              subtitle: Text(
                [
                  db.displayDay(db.value(paper, 'exam_date')),
                  ?db.examTime(paper),
                  ?names(data.branches)[paper['branch_id']],
                  ?names(data.groups)[paper['lab_group_id']],
                ].join(' · '),
              ),
              trailing:
                  !saving && db.value(paper, 'exam_date').compareTo(today) >= 0
                  ? IconButton(
                      tooltip: 'Remove subject exam',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => removeExamPaper(paper),
                    )
                  : null,
            ),
          if (editable && period['active'] == true)
            Wrap(
              spacing: 7,
              runSpacing: 4,
              children: [
                FilledButton.tonalIcon(
                  onPressed: saving
                      ? null
                      : () => planExamDay(period, data, 'paper'),
                  icon: const Icon(Icons.assignment_add),
                  label: const Text('Add subject exam'),
                ),
                TextButton.icon(
                  onPressed: saving
                      ? null
                      : () => planExamDay(period, data, 'class'),
                  icon: const Icon(Icons.add_circle_outline),
                  label: const Text('Add attendance class'),
                ),
                TextButton.icon(
                  onPressed: saving
                      ? null
                      : () => planExamDay(period, data, 'copy'),
                  icon: const Icon(Icons.content_copy),
                  label: const Text('Copy weekday'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> planExamDay(
    db.Row period,
    _AdminData data,
    String action,
  ) async {
    final start = db.value(period, 'starts_on'),
        end = db.value(period, 'ends_on'),
        today = db.dayKey(clock.now());
    final first = start.compareTo(today) >= 0 ? start : today;
    if (action == 'paper') {
      final draft = await showDialog<db.Row>(
        context: context,
        builder: (_) => ExamPaperEditor(
          first: DateTime.parse(first),
          last: DateTime.parse(end),
          subjects: data.subjects,
          branches: names(data.branches, active: true),
          groups: names(data.groups, active: true),
        ),
      );
      if (draft != null && mounted) {
        await mutate('admin_exam_paper', {
          'data': {...draft, 'period_id': period['id']},
        }, 'Subject exam published.');
      }
      return;
    }
    final result = await editFields(
      context,
      action == 'copy'
          ? 'Copy classes to an exam date'
          : 'Choose the teaching date',
      [
        const FieldSpec(
          'day',
          'Exam date',
          kind: FieldKind.date,
          required: true,
        ),
        if (action == 'copy') ...[
          choice('weekday', 'Copy from weekday', {
            for (var i = 0; i < 7; i++) '${i + 1}': _PlanningPanels.weekdays[i],
          }),
          choice(
            'branch',
            'Branch',
            names(data.branches, active: true),
            required: false,
          ),
          choice(
            'group',
            'Lab group',
            names(data.groups, active: true),
            required: false,
          ),
        ],
      ],
      initial: {'day': first},
      action: action == 'class' ? 'Choose class subject' : 'Copy weekday',
    );
    if (result == null || !mounted) return;
    final chosen = result['day'] as String;
    if (chosen.compareTo(first) < 0 || chosen.compareTo(end) > 0) {
      toast(
        context,
        'Choose a current or upcoming date within this exam period.',
      );
      return;
    }
    if (action == 'class') {
      await sessionForm(data, null, chosen);
    } else {
      await mutate('admin_copy_exam_weekday', {
        'source_weekday': int.parse(result['weekday'] as String),
        'target_day': chosen,
        'branch_key': result['branch'],
        'group_key': result['group'],
      });
    }
  }

  Future<void> removeExamPaper(db.Row paper) async {
    if (await confirm(
      context,
      'Remove this subject exam?',
      'Students will no longer see it on that date.',
      'Remove exam',
    )) {
      await mutate('admin_exam_paper', {
        'data': {'id': paper['id']},
      }, 'Subject exam removed.');
    }
  }

  Future<void> deleteExam(db.Row period) async {
    if (await confirm(
      context,
      'Delete exam period?',
      'This removes its subject exams. Regular attendance rules will apply again. Teaching classes already scheduled stay on the timetable.',
      'Delete exam period',
    )) {
      await mutate('admin_delete_exam', {
        'period_key': period['id'],
      }, 'Exam period deleted.');
    }
  }

  Future<void> editExamPeriod(_AdminData options, [db.Row? period]) async {
    final today = db.dayKey(withinTerm(clock.now()));
    final data = await editFields(
      context,
      period == null ? 'Add exam period' : 'Edit exam period',
      [
        const FieldSpec(
          'title',
          'Exam title',
          required: true,
          hint: 'For example, Midterm exams',
        ),
        const FieldSpec(
          'starts_on',
          'First date',
          kind: FieldKind.date,
          required: true,
        ),
        const FieldSpec(
          'ends_on',
          'Last date',
          kind: FieldKind.date,
          hint:
              'Leave empty for a single day. For an exam underway, keep the original first date.',
        ),
        const FieldSpec('details', 'Student instructions', lines: 3),
        if (period == null)
          choice(
            'first_subject',
            'First subject exam (optional)',
            names(options.subjects, active: true),
            required: false,
          ),
        if (period == null)
          const FieldSpec(
            'first_paper_date',
            'Subject exam date',
            kind: FieldKind.date,
            hint:
                'Leave empty to schedule the first subject on the opening date.',
          ),
      ],
      initial: period == null
          ? {'starts_on': today}
          : {
              'id': period['id'],
              'title': period['title'],
              'starts_on': period['starts_on'],
              'ends_on': period['ends_on'],
              'details': period['details'],
              'active': period['active'],
            },
      action: period == null ? 'Publish exams' : 'Save exam period',
    );
    if (data == null || !mounted) return;
    if (semesterId != null) data['semester_id'] = semesterId;
    final last = data['ends_on']?.toString().trim();
    if (last == null || last.isEmpty) data['ends_on'] = data['starts_on'];
    final firstSubject = data.remove('first_subject');
    final paperDate = data.remove('first_paper_date');
    if (firstSubject == null) {
      await mutate('admin_exam_period', {'data': data}, 'Exam period saved.');
    } else {
      await mutate('admin_publish_exam_plan', {
        'period_data': data,
        'first_paper': {
          'subject_id': firstSubject,
          'exam_date': paperDate == null || paperDate == ''
              ? data['starts_on']
              : paperDate,
        },
      }, 'Exam period and first subject published.');
    }
  }

  Future<void> toggleExamPeriod(db.Row period) async {
    final enabled = period['active'] != true;
    if (await confirm(
      context,
      enabled ? 'Restore this exam period?' : 'Withdraw this exam period?',
      enabled
          ? 'Students will see the exam dates again.'
          : 'Normal attendance rules will apply to these dates.',
      enabled ? 'Restore exams' : 'Withdraw exams',
    )) {
      await mutate('admin_exam_period', {
        'data': {...period, 'active': enabled},
      }, 'Exam calendar updated.');
    }
  }
}
