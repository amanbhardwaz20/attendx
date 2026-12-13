import 'package:attendx/core/export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('report PDF builds with offline font assets', () async {
    final bytes = await buildPdf(
      'Attendance report',
      ['Subject', 'Attendance'],
      [
        ['Introduction', '75%'],
      ],
    );
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(2000));
  });

  test(
    'CSV quotes cells, preserves local text and neutralizes spreadsheet formulas',
    () {
      expect(
        makeCsv(
          ['Name', 'Value'],
          [
            ['Asha, Patel', 'She said "yes"'],
            ['રિયા', '=1+2'],
            ['A', '   +2'],
          ],
        ),
        '"Name","Value"\r\n"Asha, Patel","She said ""yes"""\r\n"રિયા","\'=1+2"\r\n"A","\'   +2"',
      );
    },
  );
}
