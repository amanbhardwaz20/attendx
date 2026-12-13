// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/data.dart' as db;
import '../core/design.dart';

class ReviewQueue {
  const ReviewQueue([this.data = const {}]);

  final db.Row data;

  int get registrations => db.number(data, 'pending');
  int get corrections => db.number(data, 'corrections');
  int get password => db.number(data, 'password');
  int get placement => db.number(data, 'placement');
  int get deletions => db.number(data, 'deletions');
  int get support => corrections + db.number(data, 'support') + deletions;
  int get total => registrations + support;
}

enum ReviewSection {
  registrations,
  attendance,
  password,
  placement,
  deletions,
  support,
}

class ReviewLinks extends StatelessWidget {
  const ReviewLinks({
    required this.queue,
    required this.open,
    this.available = true,
    super.key,
  });

  final ReviewQueue queue;
  final ValueChanged<ReviewSection> open;
  final bool available;

  @override
  Widget build(BuildContext context) {
    final sections = [
      (
        ReviewSection.registrations,
        'Registrations',
        Icons.person_add_alt_outlined,
        queue.registrations,
      ),
      (
        ReviewSection.attendance,
        'Attendance corrections',
        Icons.edit_calendar_outlined,
        queue.corrections,
      ),
      (
        ReviewSection.password,
        'Password resets',
        Icons.key_outlined,
        queue.password,
      ),
      (
        ReviewSection.placement,
        'Branch or lab changes',
        Icons.swap_horiz_rounded,
        queue.placement,
      ),
      (
        ReviewSection.deletions,
        'Account deletions',
        Icons.delete_forever_outlined,
        queue.deletions,
      ),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (section, title, icon, count) in sections)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: AccentIcon(icon, tone: section.index % 5),
            title: Text(title),
            subtitle: available ? Text('$count pending') : null,
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => open(section),
          ),
      ],
    );
  }
}
