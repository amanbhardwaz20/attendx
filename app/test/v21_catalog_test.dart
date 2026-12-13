// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:attendx/admin/forms.dart';

void main() {
  testWidgets('Lecture and lab forms only show relevant links', (tester) async {
    Map<String, dynamic>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await editFields(
                  context,
                  'Subject',
                  const [
                    FieldSpec(
                      'teaching_kind',
                      'Format',
                      kind: FieldKind.choice,
                      choices: {'lecture': 'Lecture', 'lab': 'Lab'},
                      required: true,
                    ),
                    FieldSpec(
                      'policy',
                      'Lab calculation',
                      kind: FieldKind.choice,
                      choices: {'by_session': 'Session count'},
                    ),
                    FieldSpec(
                      'linked_subjects',
                      'Linked tutorials',
                      kind: FieldKind.multiple,
                      choices: {'tutorial': 'Tutorial A'},
                    ),
                    FieldSpec(
                      'parent_lectures',
                      'Link to lecture',
                      kind: FieldKind.multiple,
                      choices: {'physics': 'Physics'},
                    ),
                  ],
                  initial: {'teaching_kind': 'lecture', 'policy': 'by_session'},
                );
              },
              child: const Text('Create'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('Tutorial A'), findsOneWidget);
    expect(find.text('Physics'), findsNothing);
    expect(find.text('Lab calculation'), findsNothing);
    await tester.tap(find.text('Lecture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lab').last);
    await tester.pumpAndSettle();
    expect(find.text('Tutorial A'), findsNothing);
    expect(find.text('Lab calculation'), findsNothing);
    await tester.tap(find.text('Physics'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result?['parent_lectures'], ['physics']);
    expect(result?['teaching_kind'], 'lab');
  });
}
