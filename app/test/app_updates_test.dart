import 'dart:async';

import 'package:attendx/core/app_updates.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.attendx.app/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const release = {
    'code': 13,
    'name': '2.2.0',
    'size': 64_000_000,
    'ready': false,
  };

  final android = TargetPlatformVariant({TargetPlatform.android});
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AppUpdateHost(child: Scaffold(body: Text('Dashboard'))),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('downloads in AttendX and asks Android to install', (
    tester,
  ) async {
    final download = Completer<void>();
    final actions = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      actions.add(call.method);
      switch (call.method) {
        case 'check':
          return release;
        case 'download':
          await download.future;
          return null;
        case 'install':
          return actions.where((action) => action == 'install').length == 1
              ? 'permission'
              : 'opened';
      }
      return null;
    });
    await open(tester);
    expect(find.text('AttendX update available'), findsOneWidget);
    expect(find.text('Version 2.2.0 · 64 MB'), findsOneWidget);
    await tester.tap(find.text('Download update'));
    await tester.pump();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('progress', 46)),
      (_) {},
    );
    await tester.pump();
    expect(find.text('Downloading… 46%'), findsOneWidget);
    download.complete();
    await tester.pumpAndSettle();
    expect(find.text('Update ready to install'), findsOneWidget);
    await tester.tap(find.text('Install update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Allow installs from AttendX'), findsOneWidget);
    await tester.tap(find.text('Install update'));
    await tester.pumpAndSettle();
    expect(find.text('Follow Android’s installation prompt.'), findsOneWidget);
    expect(actions, ['check', 'download', 'install', 'install']);
  }, variant: android);

  testWidgets('verification rejects the download and allows retry', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'check') return release;
      throw PlatformException(code: 'verification');
    });
    await open(tester);
    await tester.tap(find.text('Download update'));
    await tester.pumpAndSettle();
    expect(find.textContaining('couldn’t be verified'), findsOneWidget);
    expect(find.text('Download update'), findsOneWidget);
    expect(find.text('Install update'), findsNothing);
    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsOneWidget);
  }, variant: android);
}
