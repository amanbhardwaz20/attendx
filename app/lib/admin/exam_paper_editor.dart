// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../core/data.dart' as db;

class ExamPaperEditor extends StatefulWidget {
  const ExamPaperEditor({
    required this.first,
    required this.last,
    required this.subjects,
    required this.branches,
    required this.groups,
    super.key,
  });
  final DateTime first, last;
  final List<db.Row> subjects;
  final Map<String, String> branches, groups;
  @override
  State<ExamPaperEditor> createState() => _ExamPaperEditorState();
}

class _ExamPaperEditorState extends State<ExamPaperEditor> {
  late DateTime day = widget.first;
  String? branch, group, course, error;
  TimeOfDay? start, end;

  List<dynamic> scope(db.Row row, String relation, String key) =>
      db.rows(row[relation]).map((item) => item[key]).toList();

  List<db.Row> get choices => widget.subjects.where((row) {
    final branches = scope(row, 'subject_branches', 'branch_id');
    final groups = scope(row, 'subject_lab_groups', 'lab_group_id');
    return row['active'] == true &&
        (branch == null || branches.isEmpty || branches.contains(branch)) &&
        (group == null || groups.isEmpty || groups.contains(group));
  }).toList();

  String audience(db.Row row) {
    final labels = [
      ...scope(
        row,
        'subject_branches',
        'branch_id',
      ).map((id) => widget.branches[id]).whereType<String>(),
      ...scope(
        row,
        'subject_lab_groups',
        'lab_group_id',
      ).map((id) => widget.groups[id]).whereType<String>(),
    ];
    return labels.isEmpty ? 'All branches and lab groups' : labels.join(', ');
  }

  String? timeValue(TimeOfDay? time) => time == null
      ? null
      : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  void save() {
    final begins = timeValue(start), ends = timeValue(end);
    if (course == null ||
        ((begins == null) != (ends == null)) ||
        (begins != null && ends!.compareTo(begins) <= 0)) {
      setState(
        () => error = course == null
            ? 'Choose a subject to publish.'
            : 'Choose both times and make the end later than the start.',
      );
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      'exam_date': db.dayKey(day),
      'subject_id': course,
      'branch_id': branch,
      'lab_group_id': group,
      'starts_at': begins,
      'ends_at': ends,
    });
  }

  Widget scopeDropdown(
    String label,
    Map<String, String> items,
    String? value,
    ValueChanged<String?> changed,
  ) => DropdownButtonFormField<String>(
    initialValue: value ?? '',
    isExpanded: true,
    decoration: InputDecoration(labelText: label),
    items: [
      const DropdownMenuItem(value: '', child: Text('All eligible')),
      for (final item in items.entries)
        DropdownMenuItem(value: item.key, child: Text(item.value)),
    ],
    onChanged: (next) => changed(next == '' ? null : next),
  );

  Future<void> pickTime(bool begins) async {
    final value = await showTimePicker(
      context: context,
      initialTime:
          (begins ? start : end) ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (mounted && value != null) {
      setState(() {
        if (begins) {
          start = value;
        } else {
          end = value;
        }
        error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligible = choices;
    return AlertDialog(
      title: const Text('Schedule subject exam'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final value = await showDatePicker(
                  context: context,
                  firstDate: widget.first,
                  lastDate: widget.last,
                  initialDate: day,
                );
                if (mounted && value != null) setState(() => day = value);
              },
              icon: const Icon(Icons.event_outlined),
              label: Text(db.displayDay(db.dayKey(day))),
            ),
            const SizedBox(height: 10),
            scopeDropdown(
              'Branch',
              widget.branches,
              branch,
              (value) => setState(() {
                branch = value;
                course = null;
                error = null;
              }),
            ),
            const SizedBox(height: 10),
            scopeDropdown(
              'Lab group',
              widget.groups,
              group,
              (value) => setState(() {
                group = value;
                course = null;
                error = null;
              }),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              key: ValueKey((branch, group)),
              initialValue: course,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Exam subject'),
              menuMaxHeight: 330,
              items: [
                for (final row in eligible)
                  DropdownMenuItem(
                    value: db.value(row, 'id'),
                    child: Text(
                      "${db.value(row, 'name')} · ${audience(row)}",
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: eligible.isEmpty
                  ? null
                  : (value) => setState(() {
                      course = value;
                      error = null;
                    }),
            ),
            if (eligible.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'No active subjects match this audience. Change the filters or check the semester subject list.',
                ),
              ),
            const SizedBox(height: 10),
            const Text('Exam time is optional'),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: () => pickTime(true),
                  child: Text(start?.format(context) ?? 'Start time'),
                ),
                OutlinedButton(
                  onPressed: () => pickTime(false),
                  child: Text(end?.format(context) ?? 'End time'),
                ),
                if (start != null || end != null)
                  TextButton(
                    onPressed: () => setState(() {
                      start = null;
                      end = null;
                      error = null;
                    }),
                    child: const Text('Clear times'),
                  ),
              ],
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: eligible.isEmpty ? null : save,
          child: const Text('Publish subject exam'),
        ),
      ],
    );
  }
}
