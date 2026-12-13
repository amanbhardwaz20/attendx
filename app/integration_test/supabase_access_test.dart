import 'package:attendx/core/data.dart' as db;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  const anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  final key = publishableKey.isNotEmpty ? publishableKey : anonKey;
  const studentId = String.fromEnvironment('TEST_STUDENT_ID');
  const studentPassword = String.fromEnvironment('TEST_STUDENT_PASSWORD');
  const adminEmail = String.fromEnvironment('TEST_ADMIN_EMAIL');
  const adminPassword = String.fromEnvironment('TEST_ADMIN_PASSWORD');

  testWidgets(
    'anonymous catalog, student isolation, and admin summary over Supabase',
    (tester) async {
      expect(
        url,
        isNotEmpty,
        reason: 'Supply the test project URL and test accounts.',
      );
      final student = SupabaseClient(url, key);
      final admin = SupabaseClient(url, key);
      addTearDown(student.dispose);
      addTearDown(admin.dispose);
      final repo = db.AttendxRepository(student);
      final branches = await repo.list('branches', active: true);
      expect(branches, isNotEmpty);
      await expectLater(
        repo.list('profiles'),
        throwsA(isA<PostgrestException>()),
      );
      final response = await student.functions.invoke(
        'student-access',
        body: {
          'action': 'login',
          'college_id': studentId,
          'password': studentPassword,
        },
      );
      final session = db.record(response.data);
      await student.auth.setSession(
        session['refresh_token'] as String,
        accessToken: session['access_token'] as String,
      );
      final profiles = await repo.list('profiles');
      expect(profiles.map((row) => row['id']), [student.auth.currentUser!.id]);
      await expectLater(
        repo.call('admin_summary'),
        throwsA(isA<PostgrestException>()),
      );
      await repo.summary();
      await admin.auth.signInWithPassword(
        email: adminEmail,
        password: adminPassword,
      );
      final adminRepo = db.AttendxRepository(admin);
      final summary = db.record(await adminRepo.call('admin_summary'));
      expect(
        summary.keys,
        containsAll(['students', 'branches', 'pending', 'total']),
      );
    },
  );
}
