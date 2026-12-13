import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import '../firebase_options.dart';
import 'data.dart';

class PushRegistration {
  PushRegistration(this.repo);
  final AttendxRepository repo;
  StreamSubscription<String>? _refresh;
  String? _token;

  Future<bool> enable() async {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS) ||
        !const bool.fromEnvironment('FCM_ENABLED', defaultValue: true)) {
      return false;
    }
    if (Firebase.apps.isEmpty) {
      const fcmApiKey = String.fromEnvironment('FCM_API_KEY');
      await Firebase.initializeApp(
        options: fcmApiKey.isNotEmpty
            ? const FirebaseOptions(
                apiKey: fcmApiKey,
                appId: String.fromEnvironment('FCM_APP_ID'),
                messagingSenderId: String.fromEnvironment('FCM_SENDER_ID'),
                projectId: String.fromEnvironment('FCM_PROJECT_ID'),
                iosBundleId: String.fromEnvironment(
                  'FCM_IOS_BUNDLE_ID',
                  defaultValue: 'com.attendx.app',
                ),
              )
            : DefaultFirebaseOptions.currentPlatform,
      );
    }
    final messaging = FirebaseMessaging.instance;
    final permission = await messaging.requestPermission();
    if (permission.authorizationStatus == AuthorizationStatus.denied) {
      return false;
    }
    await messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );
    final token = await messaging.getToken();
    if (token == null) return false;
    await _register(token);
    await _refresh?.cancel();
    _refresh = messaging.onTokenRefresh.listen((token) async {
      try {
        await _register(token);
      } catch (_) {
        /* Retry when push is enabled again. */
      }
    });
    return true;
  }

  Future<void> _register(String token) async {
    await repo.call('register_push', {'device_token': token});
    _token = token;
  }

  Future<void> detach() async {
    await _refresh?.cancel();
    _refresh = null;
    var token = _token;
    if (token == null && Firebase.apps.isNotEmpty && !kIsWeb) {
      token = await FirebaseMessaging.instance.getToken();
    }
    if (token != null) {
      await repo.call('unregister_push', {'device_token': token});
      if (Firebase.apps.isNotEmpty) {
        await FirebaseMessaging.instance.deleteToken();
      }
      _token = null;
    }
  }

  void dispose() {
    unawaited(_refresh?.cancel());
  }
}
