import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'data.dart' as db;

class OfflineCache {
  static const _prefix = 'attendx.offline.v3.';

  static Future<void> saveBoot(
    String userId,
    db.Row? profile,
    db.Row settings,
  ) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '${_prefix}boot.$userId',
        jsonEncode({'profile': profile, 'settings': settings}),
      );
    } catch (_) {}
  }

  static Future<(db.Row?, db.Row)?> loadBoot(String userId) async {
    if (userId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('${_prefix}boot.$userId');
      if (raw == null || raw.isEmpty) return null;
      final decoded = db.record(jsonDecode(raw));
      final profile = decoded['profile'] is Map
          ? db.record(decoded['profile'])
          : null;
      final settings = db.record(decoded['settings']);
      if (settings.isEmpty) return null;
      return (profile, settings);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveWorkspace(
    String userId,
    int semesterNo,
    db.Row payload,
  ) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '${_prefix}ws.$userId.$semesterNo',
        jsonEncode({
          'cached_at': DateTime.now().toIso8601String(),
          'data': payload,
        }),
      );
    } catch (_) {}
  }

  static Future<(db.Row, String?)?> loadWorkspace(
    String userId,
    int semesterNo,
  ) async {
    if (userId.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('${_prefix}ws.$userId.$semesterNo');
      if (raw == null || raw.isEmpty) return null;
      final decoded = db.record(jsonDecode(raw));
      final data = db.record(decoded['data']);
      if (data.isEmpty) return null;
      return (data, decoded['cached_at'] as String?);
    } catch (_) {
      return null;
    }
  }

  static Future<int> getSelectedSemester(String userId) async {
    if (userId.isEmpty) return 1;
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getInt('${_prefix}sem.$userId') ?? 1;
      return value.clamp(1, 10);
    } catch (_) {
      return 1;
    }
  }

  static Future<void> setSelectedSemester(String userId, int semesterNo) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('${_prefix}sem.$userId', semesterNo.clamp(1, 10));
    } catch (_) {}
  }

  static Future<void> clearUser(String? userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = prefs.getKeys().where(
        (key) =>
            key.startsWith(_prefix) &&
            (userId == null ||
                key.contains('.$userId.') ||
                key.endsWith('.$userId')),
      );
      for (final key in keys.toList()) {
        await prefs.remove(key);
      }
    } catch (_) {}
  }
}
