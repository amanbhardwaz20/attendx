import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool get canChooseBackupFile => defaultTargetPlatform == TargetPlatform.android;

Future<String?> chooseBackupFile() async {
  try {
    final bytes = await const MethodChannel(
      'com.attendx.app/files',
    ).invokeMethod<Uint8List>('chooseBackup');
    return bytes == null ? null : utf8.decode(bytes);
  } on PlatformException catch (error) {
    if (error.code == 'size') {
      throw const FormatException('The backup exceeds 8 MB.');
    }
    rethrow;
  }
}

void downloadBackupFile(String text, String name) {
  throw UnsupportedError('Browser downloads are unavailable on this platform.');
}
