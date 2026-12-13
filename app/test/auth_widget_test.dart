import 'package:attendx/core/auth.dart';
import 'package:attendx/core/data.dart';
import 'package:attendx/core/design.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  late SupabaseClient client;
  setUp(
    () => client = SupabaseClient('https://attendx.example', 'widget-test-key'),
  );
  tearDown(() => client.dispose());

  testWidgets('sign-in validates incoming fields and opens recovery', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(Brightness.light),
        home: AuthPage(AttendxRepository(client)),
      ),
    );
    expect(find.text('Welcome back'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pump();
    expect(find.text('Enter a valid college ID'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(find.text('Admin email'), findsNothing);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Admin email'), findsOneWidget);
    await tester.tap(find.text('Forgot password?'));
    await tester.pump();
    expect(find.text('Reset admin password'), findsOneWidget);
    expect(find.text('Send reset link'), findsOneWidget);
    await tester.tap(find.text('Back to sign in'));
    await tester.pump();
    expect(find.text('Admin sign-in'), findsOneWidget);
  });

  testWidgets('new passwords require confirmation in a narrow dark layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(Brightness.dark),
        home: AuthPage(AttendxRepository(client), recovery: true),
      ),
    );
    await tester.enterText(find.byType(TextFormField).first, 'a-long-password');
    await tester.enterText(find.byType(TextFormField).last, 'mismatch');
    await tester.tap(find.text('Save password'));
    await tester.pump();
    expect(find.text('Passwords must match'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
