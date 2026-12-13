part of 'admin.dart';

extension _SemesterManagement on _AdminPageState {
  Widget semesterBoard(_AdminData data) {
    final focused = data.items
        .where((row) => row['id'] == semesterId)
        .firstOrNull;
    if (focused != null) return semesterWorkspace(data, focused);
    final today = db.dayKey(clock.now());
    return PageBody(
      onRefresh: refresh,
      children: [
        PageTitle(
          'Semesters',
          subtitle: 'Plan dates, subjects and attendance by term',
          action: FilledButton.icon(
            onPressed: saving ? null : () => semesterEditor(data),
            icon: const Icon(Icons.add),
            label: const Text('Start a semester'),
          ),
        ),
        const GradientPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.school_outlined, color: mint, size: 32),
              SizedBox(height: 10),
              Text(
                'Academic terms',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'Give the new term its own dates and subject list. Finalize attendance when the term ends.',
                style: TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
        if (data.items.isEmpty)
          const EmptyMessage(
            'Create your first semester to start tracking terms separately.',
          ),
        for (final term in data.items)
          Builder(
            builder: (context) {
              final closed = term['closed_at'] != null;
              final last = db.value(term, 'ends_on');
              final first = db.value(term, 'starts_on');
              final termSubjects = names(data.subjects);
              final subjectNames = db
                  .rows(term['semester_subjects'])
                  .map((link) => termSubjects[link['subject_id']])
                  .whereType<String>()
                  .toList();
              return Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ListTile(
                      onTap: () => widget.openSemester(term, 23),
                      contentPadding: EdgeInsets.zero,
                      leading: const CircleAvatar(
                        child: Icon(Icons.calendar_today_outlined),
                      ),
                      title: Text(
                        db.value(term, 'title'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      subtitle: Text(
                        '${db.displayDay(first)} – ${db.displayDay(last)}',
                      ),
                      trailing: StatusTag(
                        closed
                            ? 'finalized'
                            : first.compareTo(today) > 0
                            ? 'upcoming'
                            : 'active',
                      ),
                    ),
                    if (subjectNames.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 5,
                        children: [
                          for (final name in subjectNames)
                            Chip(label: Text(name)),
                        ],
                      )
                    else
                      const Text(
                        'All active subjects are available for this term.',
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => widget.openSemester(term, 23),
                        icon: const Icon(Icons.arrow_forward),
                        label: const Text('Open workspace'),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget semesterWorkspace(_AdminData data, db.Row term) {
    final closed = term['closed_at'] != null;
    final today = db.dayKey(clock.now());
    final area = [
      (
        5,
        'Subjects',
        'Select courses and open the catalog',
        Icons.menu_book_outlined,
      ),
      (
        7,
        'Dated timetable',
        'Manage individual sessions',
        Icons.view_week_outlined,
      ),
      (18, 'Weekly timetable', 'Manage recurring classes', Icons.repeat),
      (
        22,
        'Exams',
        'Plan papers and exam-day classes',
        Icons.assignment_outlined,
      ),
      (
        9,
        'Attendance',
        'Review marks and class rosters',
        Icons.fact_check_outlined,
      ),
      (
        11,
        'Cancellations',
        'Cancel classes or give attendance credit',
        Icons.event_busy_outlined,
      ),
    ];
    return PageBody(
      onRefresh: refresh,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => widget.openSemester(null, 23),
            icon: const Icon(Icons.arrow_back),
            label: const Text('All semesters'),
          ),
        ),
        GradientPanel(
          colors: const [Color(0xff502345), Color(0xff813153)],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.school_outlined, color: peach, size: 32),
              const SizedBox(height: 10),
              Text(
                db.value(term, 'title'),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                ),
              ),
              Text(
                "${db.displayDay(db.value(term, 'starts_on'))} – ${db.displayDay(db.value(term, 'ends_on'))}",
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 8),
              StatusTag(closed ? 'finalized' : 'open term'),
            ],
          ),
        ),
        AdaptiveTiles(
          minimum: 235,
          children: [
            for (final item in area)
              Panel(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: AccentIcon(item.$4, tone: item.$1 % 5),
                  title: Text(
                    item.$2,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: Text(item.$3),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => widget.openSemester(term, item.$1),
                ),
              ),
          ],
        ),
        if (!closed)
          Panel(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: saving ? null : () => semesterEditor(data, term),
                  icon: const Icon(Icons.edit_outlined),
                  label: const Text('Edit dates and subjects'),
                ),
                if (db.value(term, 'ends_on').compareTo(today) < 0)
                  FilledButton.tonal(
                    onPressed: saving ? null : () => closeSemester(term),
                    child: const Text('Finalize semester'),
                  ),
                TextButton.icon(
                  onPressed: saving ? null : () => deleteSemester(term),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete unused semester'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> deleteSemester(db.Row term) async {
    if (await confirm(
      context,
      'Delete this semester?',
      'A semester can be deleted only while it has no linked classes, weekly plans or exams.',
      'Delete semester',
    )) {
      await mutate('admin_delete_semester', {
        'semester_key': term['id'],
      }, 'Unused semester deleted.');
    }
  }

  Future<void> semesterEditor(_AdminData data, [db.Row? term]) async {
    final now = clock.now();
    final latest = data.items.firstOrNull;
    final next = latest == null
        ? now
        : DateTime.parse(
            db.value(latest, 'ends_on'),
          ).add(const Duration(days: 1));
    final begin = next.isBefore(DateTime(now.year, now.month, now.day))
        ? now
        : next;
    final payload = await editFields(
      context,
      term == null ? 'Start a semester' : 'Edit semester',
      [
        const FieldSpec(
          'title',
          'Semester title',
          required: true,
          hint: 'For example, Semester 2 · 2026–27',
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
          required: true,
        ),
        multiple(
          'subjects',
          'Subjects for this semester',
          names(data.subjects, active: true),
          hint:
              'Leave empty to allow all active subjects. Create new courses in Subjects first.',
        ),
      ],
      initial: term == null
          ? {
              'starts_on': db.dayKey(begin),
              'ends_on': db.dayKey(begin.add(const Duration(days: 119))),
            }
          : {
              'id': term['id'],
              'title': term['title'],
              'starts_on': term['starts_on'],
              'ends_on': term['ends_on'],
              'subjects': db
                  .rows(term['semester_subjects'])
                  .map((item) => item['subject_id'])
                  .toList(),
            },
      action: 'Save semester',
    );
    if (payload != null) {
      await mutate('admin_save_semester', {'data': payload}, 'Semester saved.');
    }
  }

  Future<void> closeSemester(db.Row term) async {
    if (await confirm(
      context,
      'Finalize ${db.value(term, 'title')}?',
      'Unmarked, eligible past classes will be recorded as absent. Attendance is then locked and student recaps become available.',
      'Finalize semester',
    )) {
      await mutate('admin_close_semester', {'semester_key': term['id']});
    }
  }
}
