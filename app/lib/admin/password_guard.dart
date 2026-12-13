import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

// A second GoTrueClient shares browser auth events with the primary client.
// Use a short-lived HTTP client so the check never replaces the MFA session.
Future<void> changeAdminPassword(
  GoTrueClient auth,
  String current,
  String next, {
  http.Client? verificationClient,
}) async {
  final user = auth.currentUser;
  final session = auth.currentSession;
  final email = user?.email;
  const invalid = AuthException(
    'Verification failed.',
    code: 'invalid_credentials',
  );
  if (user == null ||
      session == null ||
      email == null ||
      email.isEmpty ||
      current.isEmpty ||
      current == next ||
      user.id != session.user.id) {
    throw invalid;
  }
  const base = '${String.fromEnvironment("SUPABASE_URL")}/auth/v1';
  const publishableKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
  const anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  final apiKey = publishableKey.isNotEmpty ? publishableKey : anonKey;
  final headers = {
    'apikey': apiKey,
    'Content-Type': 'application/json',
  };
  final client = verificationClient ?? http.Client();
  try {
    final res = await client
        .post(
          Uri.parse('$base/token?grant_type=password'),
          headers: headers,
          body: jsonEncode({'email': email, 'password': current}),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode == 429) {
      throw const AuthException('Slow down', code: 'over_request_rate_limit');
    }
    if (res.statusCode >= 500) throw const AuthException('Service unavailable');
    if (res.statusCode != 200) throw invalid;
    final result = jsonDecode(res.body) as Map<String, dynamic>;
    final token = result['access_token'];
    if (token is! String || token.isEmpty || token == session.accessToken) {
      throw invalid;
    }
    final ended = await client
        .post(
          Uri.parse('$base/logout?scope=local'),
          headers: {...headers, 'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 10));
    if (ended.statusCode != 204 && ended.statusCode != 200) {
      throw const AuthException('Could not close verification session');
    }
    if (result['user']?['id'] != user.id) throw invalid;
  } finally {
    client.close();
  }
  if (auth.currentSession?.accessToken != session.accessToken ||
      auth.currentUser?.id != user.id) {
    throw const AuthException(
      'Session changed.',
      code: 'reauthentication_needed',
    );
  }
  await auth.updateUser(
    UserAttributes(password: next, currentPassword: current),
  );
}
