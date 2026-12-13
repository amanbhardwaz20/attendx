import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const canChooseBackupFile = true;

Future<String?> chooseBackupFile() {
  final result = Completer<String?>();
  // Android file providers may mark .json files as generic binary. Let the
  // user choose the file and validate its content inside the app.
  final input = web.HTMLInputElement()..type = 'file';
  input.style.display = 'none';
  web.document.body!.append(input);
  input.addEventListener('cancel', (() => result.complete(null)).toJS);
  input.addEventListener(
    'change',
    (() {
      final file = input.files?.item(0);
      if (file == null) {
        result.complete(null);
        return;
      }
      if (file.size > 8000000) {
        result.completeError(const FormatException('The backup exceeds 8 MB.'));
        return;
      }
      unawaited(
        file
            .arrayBuffer()
            .toDart
            .then((bytes) {
              return utf8.decode(bytes.toDart.asUint8List());
            })
            .then(result.complete, onError: result.completeError),
      );
    }).toJS,
  );
  input.click();
  return result.future.whenComplete(() => input.remove());
}

void downloadBackupFile(String text, String name) {
  final blob = web.Blob(
    [text.toJS].toJS,
    web.BlobPropertyBag(type: 'application/json'),
  );
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body!.append(link);
  try {
    link.click();
  } finally {
    link.remove();
    Timer(const Duration(seconds: 10), () => web.URL.revokeObjectURL(url));
  }
}
