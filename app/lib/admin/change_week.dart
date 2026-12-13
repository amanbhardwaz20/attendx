part of 'admin.dart';

class _DraftEdit {
  const _DraftEdit(this.days, this.branches, this.groups, this.save);
  final Map<String, String> days;
  final List branches, groups;
  final ValueChanged<db.Row> save;
}

extension _SemesterWeeks on _AdminPageState {
  Widget weekTools(_AdminData data) {
    final status = data.summary;
    return Panel(
      tone: 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageTitle(
            'Plan a new week',
            subtitle:
                'Keep earlier weeks intact. Copy your schedule and preview changes before students see them.',
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: saving ? null : () => beginChange(data),
            icon: const Icon(Icons.calendar_month_outlined),
            label: const Text('Change timetable from a week'),
          ),
          if (status['id'] != null) ...[
            const Divider(height: 24),
            Text(
              "From ${db.displayDay(status['effective'])} · ${status['ended']} ending · ${status['added']} starting",
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.undo),
              label: const Text('Undo last change'),
              onPressed: saving
                  ? null
                  : () async {
                      if (await confirm(
                        context,
                        'Restore the previous timetable?',
                        'Reverse the latest published changes starting ${db.displayDay(status['effective'])}. Earlier dates are preserved.',
                        'Restore timetable',
                      )) {
                        await mutate('admin_undo_week', {
                          'term': semesterId,
                          'change_id': status['id'],
                        }, 'Previous timetable restored.');
                      }
                    },
            ),
          ],
        ],
      ),
    );
  }

  Future<void> beginChange(_AdminData data) async {
    final weeks = changeWeeks(
      DateTime.parse(db.dayKey(clock.now())),
      termStart!,
      termEnd!,
    );
    if (weeks.isEmpty) {
      toast(
        context,
        'No future week remains in this semester. Use Dated timetable for individual classes.',
      );
      return;
    }
    final scope = await editFields(
      context,
      'When should it change?',
      [
        choice('week', 'Effective week', {
          for (final d in weeks)
            db.dayKey(d): DateFormat('EEE, d MMM yyyy').format(d),
        }),
        multiple(
          'branches',
          'Branches',
          names(data.branches, active: true),
          hint: 'Leave empty for all branches.',
        ),
        multiple(
          'groups',
          'Lab groups',
          names(data.groups, active: true),
          hint:
              'Leave empty for all groups. Shared classes show all participants.',
        ),
      ],
      initial: {
        'week': db.dayKey(weeks.first),
        'branches': [?branch],
        'groups': [?group],
      },
      action: 'Copy timetable',
    );
    if (!mounted || scope == null) return;
    final week = DateTime.parse(scope['week']);
    final bs = scope['branches'] as List, gs = scope['groups'] as List;
    final lines = copyPlan(data.items, week, termEnd!, bs, gs);
    final published = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _ChangeWeek(
          title: db.value(semester!, 'title'),
          week: week,
          end: termEnd!,
          lines: lines,
          subjects: names(data.subjects),
          branches: names(data.branches),
          groups: names(data.groups),
          components: names(data.components),
          bs: bs,
          gs: gs,
          edit: (row, opts) => weeklyEditor(data, row, false, opts),
          publish: (edits) async {
            await repo.call('admin_change_week', {
              'term': semesterId,
              'boundary': scope['week'],
              'edits': edits,
            });
          },
        ),
      ),
    );
    if (mounted && published == true) {
      toast(context, 'Weekly timetable published.');
      await refresh();
    }
  }
}

class _ChangeWeek extends StatefulWidget {
  const _ChangeWeek({
    required this.title,
    required this.week,
    required this.end,
    required this.lines,
    required this.subjects,
    required this.branches,
    required this.groups,
    required this.components,
    required this.bs,
    required this.gs,
    required this.edit,
    required this.publish,
  });
  final String title;
  final DateTime week, end;
  final List<PlanLine> lines;
  final Map<String, String> subjects, branches, groups, components;
  final List bs, gs;
  final Future<void> Function(db.Row?, _DraftEdit) edit;
  final Future<void> Function(List<db.Row>) publish;
  @override
  State<_ChangeWeek> createState() => _ChangeWeekState();
}

class _ChangeWeekState extends State<_ChangeWeek> {
  bool preview = false, busy = false;
  String? error;
  List<PlanLine> get changed => widget.lines.where((l) => l.changed).toList();
  String label(List? ids, Map<String, String> names, String all) =>
      ids == null || ids.isEmpty
      ? all
      : ids.map((i) => names[i] ?? 'Archived').join(', ');
  bool shared(PlanLine l) {
    final p = l.original?['payload'];
    if (p == null) return false;
    final b = p['branches'] as List, g = p['lab_groups'] as List? ?? [];
    return (widget.bs.isNotEmpty && b.any((i) => !widget.bs.contains(i))) ||
        (widget.gs.isNotEmpty &&
            (g.isEmpty || g.any((i) => !widget.gs.contains(i))));
  }

  void edit([PlanLine? line]) {
    final end =
        DateTime.tryParse(line?.original?['ends_on'] ?? '') ?? widget.end;
    final days = <String, String>{};
    for (var i = 0; i <= 7 - widget.week.weekday; i++) {
      final d = widget.week.add(Duration(days: i));
      if (!d.isAfter(end) && !d.isAfter(widget.end)) {
        days[db.dayKey(d)] = DateFormat('EEEE · d MMM').format(d);
      }
    }
    widget.edit(
      line == null ? null : {'payload': line.next},
      _DraftEdit(days, widget.bs, widget.gs, (result) {
        if (!mounted) return;
        setState(() {
          if (line == null) {
            widget.lines.add(PlanLine(null, result)..changed = true);
          } else {
            line.next = result;
            line.changed = true;
          }
        });
      }),
    );
  }

  Future<void> finish() async {
    if (busy) return;
    if (!await confirm(
          context,
          'Publish for ${db.displayDay(db.dayKey(widget.week))}?',
          'This changes the listed classes for every participant shown. Undo is available before the effective date if those plans remain unchanged.',
          'Publish timetable',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.publish(changed.map((l) => l.patch).toList());
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = db.userError(e);
        });
      }
    }
  }

  Widget details(db.Row p, String tag) {
    final day = tag == 'Remove' || tag == 'Before'
        ? DateFormat('EEEE').format(DateTime.parse(p['starts_on']))
        : db.displayDay(p['starts_on']);
    final time = "${p['start_time']}–${p['end_time']}";
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$tag · $day · $time',
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          "${widget.subjects[p['subject_id']] ?? 'Archived subject'} · ${db.titleCase(p['kind'])}",
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          [
            widget.components[p['component_id']],
            p['location'],
            p['teacher'],
          ].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
        ),
        Text(
          "${label(p['branches'], widget.branches, 'All branches')} · ${label(p['lab_groups'], widget.groups, 'All eligible labs')}",
        ),
        if (db.value(p, 'overlap_reason').trim().isNotEmpty)
          Text("Overlap authorized · ${p['overlap_reason']}"),
      ],
    );
  }

  Widget card(PlanLine l) {
    final old = l.original;
    return Panel(
      tone: l.changed ? 1 : 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (old != null && l.changed) ...[
            details(old['payload'], l.next == null ? 'Remove' : 'Before'),
            const Divider(height: 20),
          ],
          if (l.next != null)
            details(l.next!, l.changed ? 'New plan' : 'Repeats'),
          if (l.next == null)
            Text(
              'Stops before ${db.displayDay(db.dayKey(widget.week))}. No replacement.',
            ),
          if (old?['ends_on'] != null && l.next != null)
            Text("Through ${db.displayDay(old!['ends_on'])}"),
          if (shared(l))
            const Text(
              'Shared class · Changes affect participants outside your filters.',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          if (!preview)
            Wrap(
              spacing: 6,
              children: [
                if (l.next != null)
                  TextButton.icon(
                    onPressed: () => edit(l),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Edit'),
                  ),
                if (l.next != null)
                  TextButton(
                    onPressed: () => setState(() {
                      if (old == null) {
                        widget.lines.remove(l);
                      } else {
                        l.next = null;
                        l.changed = true;
                      }
                    }),
                    child: Text(old == null ? 'Remove' : 'End from week'),
                  ),
                if (old != null && l.changed)
                  TextButton(
                    onPressed: () => setState(l.reset),
                    child: const Text('Revert'),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> back() async {
    if (busy) return;
    if (preview) {
      setState(() {
        preview = false;
        error = null;
      });
      return;
    }
    if (changed.isEmpty ||
        await confirm(
          context,
          'Discard this draft?',
          'Your published timetable will stay the same.',
          'Discard',
        )) {
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = preview ? changed : widget.lines;
    final eligible = widget.lines
        .where((l) => l.original != null && !shared(l) && l.next != null)
        .toList();
    return PopScope(
      canPop: !busy && !preview && changed.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(preview ? 'Review changes' : 'Weekly draft'),
          leading: IconButton(
            onPressed: busy ? null : back,
            icon: const Icon(Icons.arrow_back),
            tooltip: 'Back',
          ),
        ),
        body: SafeArea(
          child: ListView(
            key: ValueKey(preview),
            padding: const EdgeInsets.all(16),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Panel(
                        tone: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(widget.title),
                            Text(
                              DateFormat(
                                "'From' d MMMM yyyy",
                              ).format(widget.week),
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            Text(
                              "${label(widget.bs, widget.branches, 'All branches')} · ${label(widget.gs, widget.groups, 'All labs')}",
                            ),
                            const SizedBox(height: 10),
                            Text(
                              preview
                                  ? '${changed.length} changes · Earlier dates stay intact.'
                                  : '${list.length} classes in this week. Later starts and one-time classes stay unchanged.',
                            ),
                          ],
                        ),
                      ),
                      if (!preview) ...[
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton.icon(
                              onPressed: () => edit(),
                              icon: const Icon(Icons.add),
                              label: const Text('Add weekly class'),
                            ),
                            if (eligible.isNotEmpty)
                              TextButton(
                                onPressed: () async {
                                  if (await confirm(
                                        context,
                                        'End ${eligible.length} weekly classes?',
                                        'This stages the change for review. Classes shared outside your filters are skipped.',
                                        'Stage endings',
                                      ) &&
                                      mounted) {
                                    setState(() {
                                      for (final l in eligible) {
                                        l.next = null;
                                        l.changed = true;
                                      }
                                    });
                                  }
                                },
                                child: Text(
                                  'End matching (${eligible.length})',
                                ),
                              ),
                          ],
                        ),
                        if (list.isEmpty)
                          const EmptyMessage(
                            'No matching weekly classes. Add a class or go back to change filters.',
                          ),
                      ],
                      for (final l in list)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: card(l),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: busy || changed.isEmpty
                        ? null
                        : preview
                        ? finish
                        : () => setState(() => preview = true),
                    child: Text(
                      busy
                          ? 'Publishing…'
                          : preview
                          ? 'Publish changes'
                          : 'Preview changes (${changed.length})',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
