// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../core/data.dart' as db;
import '../core/design.dart';

class SemesterRecap extends StatefulWidget {
  const SemesterRecap({
    required this.entries,
    required this.onRefresh,
    super.key,
  });
  final List<db.Row> entries;
  final Future<void> Function() onRefresh;
  @override
  State<SemesterRecap> createState() => _SemesterRecapState();
}

class _SemesterRecapState extends State<SemesterRecap> {
  String? selected;
  int slide = 0;
  static const colors = [
    [Color(0xff071b42), Color(0xff0051d5)],
    [Color(0xff0c332d), Color(0xff147a5e)],
    [Color(0xff1a1f3d), Color(0xff3c42a3)],
    [Color(0xff132238), Color(0xff234b7a)],
  ];

  @override
  Widget build(BuildContext context) {
    final termRows = widget.entries;
    if (termRows.isEmpty) {
      return PageBody(
        onRefresh: widget.onRefresh,
        children: const [
          PageTitle('Semester recap'),
          EmptyMessage(
            'Your recap will appear here when your college finalizes a semester with recorded classes.',
          ),
        ],
      );
    }
    final entry =
        termRows
            .where((row) => db.record(row['semesters'])['id'] == selected)
            .firstOrNull ??
        termRows.first;
    final term = db.record(entry['semesters']);
    final report = db.record(entry['report']);
    final tally = db.count(report);
    final subjects = db.rows(report['subjects'])
      ..sort(
        (a, b) => db.count(b).percentage!.compareTo(db.count(a).percentage!),
      );
    final weeks = db.rows(report['weeks']);
    final weekly = weeks.map(db.count).toList();
    final bestWeek = weekly.isEmpty
        ? null
        : weekly.map((week) => week.attended).reduce((a, b) => a > b ? a : b);
    final subject = subjects.firstOrNull;
    final slides = [
      (
        'Your semester at a glance',
        db.percentage(tally.percentage),
        '${tally.attended} attended of ${tally.total} counted classes',
        Icons.auto_awesome,
      ),
      (
        'Showing up',
        '${db.number(report, 'days')}',
        'Different class dates recorded · ${tally.missed} missed classes',
        Icons.event_available,
      ),
      (
        'Your strongest subject',
        subject == null ? 'No subject results' : db.value(subject, 'name'),
        subject == null
            ? ''
            : '${db.percentage(db.count(subject).percentage)} attendance',
        Icons.workspace_premium,
      ),
      (
        'Your busiest attendance week',
        bestWeek == null ? '—' : '$bestWeek',
        '${weeks.length} weeks with records · classes attended in your strongest week',
        Icons.bolt,
      ),
    ];
    final current = slides[slide];
    return PageBody(
      onRefresh: widget.onRefresh,
      children: [
        const PageTitle(
          'Semester recap',
          subtitle: 'A seven-day highlight of your finalized term',
        ),
        if (termRows.length > 1)
          DropdownButtonFormField<String>(
            initialValue: db.value(term, 'id'),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Semester'),
            items: [
              for (final item in termRows)
                DropdownMenuItem(
                  value: db.value(db.record(item['semesters']), 'id'),
                  child: Text(db.value(db.record(item['semesters']), 'title')),
                ),
            ],
            onChanged: (value) => setState(() {
              selected = value;
              slide = 0;
            }),
          ),
        AnimatedSwitcher(
          duration: motion(context, 310),
          child: Container(
            key: ValueKey('${term['id']}-$slide'),
            width: double.infinity,
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: colors[slide],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(26),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  db.value(term, 'title'),
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 18),
                Icon(current.$4, color: peach, size: 46),
                const SizedBox(height: 16),
                Text(
                  current.$1,
                  style: const TextStyle(color: Colors.white, fontSize: 17),
                ),
                const SizedBox(height: 6),
                Text(
                  current.$2,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 36,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  current.$3,
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                ),
              ],
            ),
          ),
        ),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: slide == 0 ? null : () => setState(() => slide--),
              icon: const Icon(Icons.chevron_left),
              label: const Text('Back'),
            ),
            Expanded(
              child: Text(
                '${slide + 1} / ${slides.length}',
                textAlign: TextAlign.center,
              ),
            ),
            FilledButton(
              onPressed: () =>
                  setState(() => slide = (slide + 1) % slides.length),
              child: Text(slide == slides.length - 1 ? 'Replay' : 'Next'),
            ),
          ],
        ),
        Text(
          'Subject breakdown',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        for (final item in subjects)
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        db.value(item, 'name'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(db.percentage(db.count(item).percentage)),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (db.count(item).percentage ?? 0) / 100,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(6),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
