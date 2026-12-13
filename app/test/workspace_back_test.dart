import 'package:attendx/core/workspace_back.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final android = TargetPlatformVariant({TargetPlatform.android});

  Future<void> open(
    WidgetTester tester, {
    required bool atHome,
    required bool hasHistory,
    required VoidCallback onBack,
    bool drawerOpen = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: WorkspaceBackScope(
          atHome: atHome,
          hasHistory: hasHistory,
          drawerOpen: () => drawerOpen,
          onBack: onBack,
          child: const Scaffold(body: Text('Workspace')),
        ),
      ),
    );
  }

  testWidgets('Android Overview confirms exit and Stay leaves the app open', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final messages = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      messages.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    var pageBack = 0;
    await open(
      tester,
      atHome: true,
      hasHistory: true,
      onBack: () => pageBack++,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit AttendX?'), findsOneWidget);
    await tester.tap(find.text('Stay'));
    await tester.pumpAndSettle();
    expect(find.text('Workspace'), findsOneWidget);
    expect(messages.where((m) => m.method == 'SystemNavigator.pop'), isEmpty);
    expect(pageBack, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit AttendX?'), findsNothing);
    expect(messages.where((m) => m.method == 'SystemNavigator.pop'), isEmpty);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exit app'));
    await tester.pumpAndSettle();
    expect(
      messages.where((m) => m.method == 'SystemNavigator.pop'),
      hasLength(1),
    );
  }, variant: android);

  testWidgets('Back from a section or open drawer does not prompt to exit', (
    tester,
  ) async {
    var pageBack = 0;
    await open(
      tester,
      atHome: false,
      hasHistory: true,
      onBack: () => pageBack++,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit AttendX?'), findsNothing);
    expect(pageBack, 1);

    await open(
      tester,
      atHome: true,
      hasHistory: false,
      drawerOpen: true,
      onBack: () => pageBack++,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Exit AttendX?'), findsNothing);
    expect(pageBack, 2);
  }, variant: android);
}
