import 'package:attendx/core/auth.dart';
import 'package:attendx/core/data.dart';
import 'package:attendx/core/design.dart';
import 'package:attendx/core/legal_support.dart';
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
        theme: attendxTheme(),
        home: AuthPage(AttendxRepository(client)),
      ),
    );
    expect(find.text('Welcome back'), findsOneWidget);
    final signInBtn = find.widgetWithText(FilledButton, 'Sign in');
    await tester.ensureVisible(signInBtn);
    await tester.tap(signInBtn);
    await tester.pump();
    expect(find.text('Enter a valid college ID'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(find.text('Admin email'), findsNothing);
    await tester.ensureVisible(find.text('Admin'));
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.text('Admin email'), findsOneWidget);
    await tester.ensureVisible(find.text('Forgot password?'));
    await tester.tap(find.text('Forgot password?'));
    await tester.pump();
    expect(find.text('Reset admin password'), findsOneWidget);
    expect(find.text('Send reset link'), findsOneWidget);
    await tester.tap(find.text('Back to sign in'));
    await tester.pump();
    expect(find.text('Admin sign-in'), findsOneWidget);
  });

  testWidgets('new passwords require confirmation in a narrow layout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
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

  testWidgets('student sign-in requires legal consent checkbox; admin login hides it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
        home: AuthPage(AttendxRepository(client)),
      ),
    );
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.text('Contact Admin'), findsNothing);

    final signInBtn = find.widgetWithText(FilledButton, 'Sign in');
    await tester.ensureVisible(signInBtn);
    await tester.tap(signInBtn);
    await tester.pump();
    expect(
      find.text(
        'Please accept the Terms & Conditions and Privacy Policy to continue.',
      ),
      findsOneWidget,
    );

    await tester.ensureVisible(find.byType(Checkbox));
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(
      find.text(
        'Please accept the Terms & Conditions and Privacy Policy to continue.',
      ),
      findsNothing,
    );

    // Hyperlinks inside checkbox open Terms & Privacy directly
    await tester.ensureVisible(find.text('Privacy Policy'));
    await tester.tap(find.text('Privacy Policy'));
    await tester.pumpAndSettle();
    expect(find.text('1. Information We Collect'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Terms & Conditions'));
    await tester.tap(find.text('Terms & Conditions'));
    await tester.pumpAndSettle();
    expect(find.text('1. Community & Personal Attendance Tracking'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    // Switching to Admin login hides the legal consent checkbox
    await tester.ensureVisible(find.text('Admin'));
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNothing);
  });

  testWidgets('delete account page guards admin and renders cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: attendxTheme(),
        home: DeleteAccountPage(
          repo: AttendxRepository(client),
          profile: const {
            'id': 'admin-1',
            'role': 'super_admin',
            'full_name': 'Sangam',
          },
        ),
      ),
    );
    expect(find.text('Delete Account'), findsWidgets);
    expect(find.text('Admin Account Protection'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
