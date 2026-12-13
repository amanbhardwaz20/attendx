import 'package:attendx/admin/exam_paper_editor.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('an admin can filter and publish a subject on a phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Map<String, dynamic>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('Add subject exam'),
              onPressed: () async {
                result = await showDialog<Map<String, dynamic>>(
                  context: context,
                  builder: (_) => ExamPaperEditor(
                    first: DateTime(2026, 12, 11),
                    last: DateTime(2026, 12, 13),
                    subjects: const [
                      {
                        'id': 'physics',
                        'name': 'Physics',
                        'active': true,
                        'subject_branches': [
                          {'branch_id': 'science'},
                        ],
                      },
                      {
                        'id': 'law',
                        'name': 'Law',
                        'active': true,
                        'subject_branches': [
                          {'branch_id': 'humanities'},
                        ],
                      },
                    ],
                    branches: const {
                      'science': 'Science',
                      'humanities': 'Humanities',
                    },
                    groups: const {},
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add subject exam'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Science').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    expect(find.text('Law · Humanities'), findsNothing);
    await tester.tap(find.text('Physics · Science').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publish subject exam'));
    await tester.pumpAndSettle();
    expect(result?['subject_id'], 'physics');
    expect(result?['branch_id'], 'science');
    expect(result?['exam_date'], '2026-12-11');
    expect(tester.takeException(), isNull);
  });
}
