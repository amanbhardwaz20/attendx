import 'dart:convert';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pdf;
import 'package:printing/printing.dart';

String _cell(String value) {
  final safe = RegExp(r'^\s*[=+@\-]|^[\t\r\n]').hasMatch(value)
      ? "'$value"
      : value;
  return '"${safe.replaceAll('"', '""')}"';
}

String makeCsv(List<String> headers, List<List<String>> data) =>
    [headers, ...data].map((line) => line.map(_cell).join(',')).join('\r\n');

Future<void> exportCsv(
  String name,
  List<String> headers,
  List<List<String>> data,
) async {
  final bytes = Uint8List.fromList(
    utf8.encode('\uFEFF${makeCsv(headers, data)}'),
  );
  final nativePicker =
      !kIsWeb &&
      [
        TargetPlatform.android,
        TargetPlatform.iOS,
      ].contains(defaultTargetPlatform);
  if (nativePicker) {
    await FileSaver.instance.saveAs(
      name: name,
      bytes: bytes,
      fileExtension: 'csv',
      mimeType: MimeType.csv,
    );
  } else {
    await FileSaver.instance.saveFile(
      name: name,
      bytes: bytes,
      fileExtension: 'csv',
      mimeType: MimeType.csv,
    );
  }
}

Future<Uint8List> buildPdf(
  String heading,
  List<String> headers,
  List<List<String>> data,
) async {
  final font = pdf.Font.ttf(
    await rootBundle.load('assets/fonts/NotoSans-400.ttf'),
  );
  final bold = pdf.Font.ttf(
    await rootBundle.load('assets/fonts/NotoSans-700.ttf'),
  );
  final document = pdf.Document();
  document.addPage(
    pdf.MultiPage(
      maxPages: 500,
      pageFormat: PdfPageFormat.a4.landscape,
      theme: pdf.ThemeData.withFont(base: font, bold: bold),
      header: (context) => pdf.Padding(
        padding: const pdf.EdgeInsets.only(bottom: 12),
        child: pdf.Text(
          'AttendX  |  $heading',
          style: pdf.TextStyle(fontWeight: pdf.FontWeight.bold, fontSize: 18),
        ),
      ),
      footer: (context) => pdf.Align(
        alignment: pdf.Alignment.centerRight,
        child: pdf.Text('${context.pageNumber} / ${context.pagesCount}'),
      ),
      build: (context) => [
        pdf.TableHelper.fromTextArray(
          headers: headers,
          data: data,
          cellStyle: const pdf.TextStyle(fontSize: 9),
        ),
      ],
    ),
  );
  return document.save();
}

Future<void> exportPdf(
  String name,
  String heading,
  List<String> headers,
  List<List<String>> data,
) async {
  final bytes = await buildPdf(heading, headers, data);
  await Printing.sharePdf(bytes: bytes, filename: '$name.pdf');
}
