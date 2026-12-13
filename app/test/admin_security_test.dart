import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:attendx/admin/password_guard.dart';
import 'package:attendx/admin/admin_mfa.dart';
import 'package:attendx/core/auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class Fixture extends GoTrueClient {
  Fixture(this.id) : super(autoRefreshToken: false);
  String id;
  String token = 'active';

  int writes = 0;

  List<Factor> factors = [];
  @override
  User get currentUser => User(
    id: id,
    email: 'admin@example.test',
    appMetadata: const {},
    userMetadata: const {},
    aud: 'authenticated',
    createdAt: '',
    factors: factors,
  );
  @override
  Session get currentSession =>
      Session(accessToken: token, tokenType: 'bearer', user: currentUser);
  @override
  Future<UserResponse> updateUser(
    UserAttributes attributes, {
    String? emailRedirectTo,
  }) async {
    writes++;
    expect(attributes.toJson()['current_password'], 'correct');
    expect(attributes.password, 'replacement');
    return UserResponse.fromJson(currentUser.toJson());
  }
}

void main() {
  for (final scenario in [
    'wrong',
    'offline',
    'different user',
    'changed session',
    'correct',
  ]) {
    test('Password guard • $scenario', () async {
      final active = Fixture('admin');
      var closed = false;
      final verifier = MockClient((req) async {
        if (req.url.path.endsWith('/logout')) {
          expect(req.url.queryParameters['scope'], 'local');
          expect(req.headers['Authorization'], 'Bearer temporary');
          closed = true;
          return http.Response('', 204);
        }
        expect(req.url.queryParameters['grant_type'], 'password');
        final input = jsonDecode(req.body);
        expect(input['email'], 'admin@example.test');
        if (scenario == 'offline') throw StateError('offline');
        if (input['password'] != 'correct') return http.Response('{}', 400);
        if (scenario == 'changed session') active.token = 'changed';
        return http.Response(
          jsonEncode({
            'access_token': 'temporary',
            'user': {'id': scenario == 'different user' ? 'someone' : 'admin'},
          }),
          200,
        );
      });
      final task = changeAdminPassword(
        active,
        ['wrong', 'offline'].contains(scenario) ? scenario : 'correct',
        'replacement',
        verificationClient: verifier,
      );
      if (scenario == 'correct') {
        await task;
        expect(closed, isTrue);
        expect(active.writes, 1);
      } else {
        await expectLater(
          task,
          throwsA(scenario == 'offline' ? isStateError : isA<AuthException>()),
        );
        expect(active.writes, 0);
      }

      active.dispose();
    });
  }
  test('Only verified factors appear, oldest first', () {
    final auth = Fixture('admin');
    for (final i in [3, 1, 2]) {
      auth.factors.add(
        Factor.fromJson({
          'id': 'factor-$i',
          'factor_type': 'totp',
          'status': i == 2 ? 'unverified' : 'verified',
          'created_at': '2026-01-0${i}T00:00:00Z',
          'updated_at': '2026-02-01T00:00:00Z',
        }),
      );
    }
    expect(factorsFor(auth).map((f) => f.id), ['factor-1', 'factor-3']);
    auth.dispose();
  });
  test('Different rate limit responses are recognized', () {
    expect(
      isResetLimit(const AuthException('limited', statusCode: '429')),
      isTrue,
    );
    expect(
      isResetLimit(const AuthException('email rate limit exceeded')),
      isTrue,
    );
    expect(
      isResetLimit(
        const AuthException('limited', code: 'over_email_send_rate_limit'),
      ),
      isTrue,
    );
    expect(
      isResetLimit(const AuthException('unavailable', statusCode: '503')),
      isFalse,
    );
  });
}
