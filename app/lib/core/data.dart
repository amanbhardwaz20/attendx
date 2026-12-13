import 'dart:async';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'attendance_math.dart';

typedef Row = Map<String, dynamic>;

List<Row> rows(dynamic value) => (value as List? ?? [])
    .map((entry) => Map<String, dynamic>.from(entry as Map))
    .toList();
Row record(dynamic value) => Map<String, dynamic>.from(value as Map);
String value(Row row, String key, [String fallback = '']) =>
    row[key]?.toString() ?? fallback;
int number(Row row, String key) => (row[key] as num?)?.toInt() ?? 0;
AttendanceCount count(Row row) =>
    AttendanceCount(number(row, 'attended'), number(row, 'total'));
String percentage(double? result) =>
    result == null ? '—' : '${result.toStringAsFixed(1)}%';
String dayKey(DateTime day) => DateFormat('yyyy-MM-dd').format(day);
String? examTime(Row paper) {
  final start = value(paper, 'starts_at'), end = value(paper, 'ends_at');
  return start.length >= 5 && end.length >= 5
      ? '${start.substring(0, 5)}–${end.substring(0, 5)}'
      : null;
}

String displayDay(String day) =>
    DateFormat('EEE, d MMM').format(DateTime.parse(day));
String titleCase(String input) => input
    .split('_')
    .map(
      (part) =>
          part.isEmpty ? '' : '${part[0].toUpperCase()}${part.substring(1)}',
    )
    .join(' ');

class CollegeClock {
  CollegeClock(String name) : location = tz.getLocation(name);
  static void initialize() => tz_data.initializeTimeZones();
  final tz.Location location;
  DateTime now() => tz.TZDateTime.now(location);
  DateTime date(String timestamp) =>
      tz.TZDateTime.from(DateTime.parse(timestamp), location);
  String time(String timestamp) => DateFormat('HH:mm').format(date(timestamp));
}

class AttendxRepository {
  AttendxRepository(this.client);
  final SupabaseClient client;

  Future<dynamic> call(String name, [Row? args]) =>
      client.rpc(name, params: args);
  Future<Row> settings() async =>
      record(await client.from('app_settings').select().single());
  Future<Row?> profile() async => client
      .from('profiles')
      .select()
      .eq('id', client.auth.currentUser!.id)
      .maybeSingle();

  Future<List<Row>> list(
    String table, {
    String select = '*',
    String? order,
    bool descending = false,
    bool active = false,
    Map<String, Object> filters = const {},
    int max = 10000,
  }) async {
    final result = <Row>[];
    const pageSize = 400;
    for (var offset = 0; offset < max; offset += pageSize) {
      var query = client.from(table).select(select);
      if (active) query = query.eq('active', true);
      for (final entry in filters.entries) {
        query = query.eq(entry.key, entry.value);
      }
      var sorted = query;
      final end = offset + pageSize < max ? offset + pageSize : max;
      if (order != null) {
        final page = rows(
          await sorted
              .order(order, ascending: !descending)
              .range(offset, end - 1),
        );
        result.addAll(page);
        if (page.length < end - offset) break;
      } else {
        final page = rows(await sorted.range(offset, end - 1));
        result.addAll(page);
        if (page.length < end - offset) break;
      }
    }
    return result;
  }

  Future<List<Row>> history({
    required DateTime start,
    required DateTime end,
    String? subject,
    String? component,
    String? status,
    String? kind,
  }) async {
    final result = <Row>[];
    for (var offset = 0; ; offset += 400) {
      final page = rows(
        await client
            .rpc(
              'student_history',
              params: {
                'from_day': dayKey(start),
                'to_day': dayKey(end),
                'subject_key': subject,
                'component_key': component,
                'status_filter': status,
                'kind_filter': kind,
              },
            )
            .range(offset, offset + 399),
      );
      result.addAll(page);
      if (page.length < 400) return result;
    }
  }

  Future<List<Row>> sessions(
    DateTime start,
    DateTime end, {
    String? branch,
    String? group,
    String? semester,
  }) async {
    final result = <Row>[];
    final branchJoin = branch == null
        ? ''
        : ',branch_filter:session_branches!inner(branch_id)';
    for (var offset = 0; ; offset += 400) {
      var query = client
          .from('class_sessions')
          .select(
            '*,subjects(name,code),lab_components(name),session_branches(branch_id,branches(name)),session_lab_groups(lab_group_id,lab_groups(name)),session_cancellation_branches(branch_id),session_cancellation_groups(lab_group_id)$branchJoin',
          )
          .gte('local_date', dayKey(start))
          .lte('local_date', dayKey(end));
      if (semester != null) query = query.eq('semester_id', semester);
      if (branch != null) query = query.eq('branch_filter.branch_id', branch);
      final page = rows(
        await query
            .order('starts_at', ascending: true)
            .order('id')
            .range(offset, offset + 399),
      );
      result.addAll(
        page.where((row) {
          final groups = rows(row['session_lab_groups']);
          return group == null ||
              groups.isEmpty ||
              groups.any((entry) => entry['lab_group_id'] == group);
        }),
      );
      if (page.length < 400) return result;
    }
  }

  Future<List<Row>> examPeriods({required DateTime from, DateTime? to}) async {
    var query = client
        .from('exam_periods')
        .select('*,exam_papers(*,subjects(name,code))')
        .eq('active', true)
        .gte('ends_on', dayKey(from));
    if (to != null) query = query.lte('starts_on', dayKey(to));
    final result = <Row>[];
    for (int offset = 0; ; offset += 100) {
      final page = rows(
        await query.order('starts_on').order('id').range(offset, offset + 99),
      );
      result.addAll(page);
      if (page.length < 100) return result;
    }
  }

  Future<Row> summary({DateTime? start, DateTime? end}) async => record(
    await call('student_summary', {
      'from_day': start == null ? null : dayKey(start),
      'to_day': end == null ? null : dayKey(end),
    }),
  );
}

bool isOfflineError(Object error) {
  final text = StringBuffer(error.toString().toLowerCase());
  if (error is FunctionException && error.details != null) {
    text.write(' ');
    text.write(error.details.toString().toLowerCase());
  }
  final msg = text.toString();
  if (error is TimeoutException) return true;
  const markers = [
    'socketexception',
    'clientexception',
    'failed host lookup',
    'network is unreachable',
    'connection refused',
    'connection reset',
    'software caused connection abort',
    'connection closed',
    'xmlhttprequest error',
    'no address associated with hostname',
    'network location cannot be reached',
    'timed out',
    'handshakeexception',
  ];
  return markers.any(msg.contains);
}

String userError(Object error) {
  if (isOfflineError(error)) {
    return 'No internet connection. Check your Wi-Fi or mobile data and try again.';
  }
  if (error is FunctionException) {
    final details = error.details;
    if (details is Map && details['message'] is String && error.status != 404) {
      return details['message'] as String;
    }
    if (error.status == 404) {
      return 'Student access is still being set up. Contact your Admin.';
    }
    return 'Student access is temporarily unavailable. Try again shortly.';
  }
  if (error is AuthException) {
    if (error.message.toLowerCase().contains('database error')) {
      return 'Registration could not be saved. Check the college email, enrollment number and selected groups.';
    }
    return error.message;
  }
  if (error is PostgrestException) {
    if (error.code == '23505') {
      return 'A record with those details already exists.';
    }
    if (error.code == '23503') {
      return 'One of the selected records is unavailable.';
    }
    if (error.code == '42501') {
      return 'Your account cannot perform this action.';
    }
    if (error.code == 'P0001') return error.message;
    if (error.code == 'PGRST201') {
      return 'This list could not be loaded. The database relationship is ambiguous.';
    }
    if (error.code == 'PGRST202' ||
        error.code == 'PGRST204' ||
        error.code == 'PGRST205') {
      return 'The database update for this version is pending. Contact your Admin.';
    }
    if (error.code == '57014' || error.code == 'PGRST003') {
      return 'The database took too long to respond. Wait a moment, then refresh before trying again.';
    }
    if (error.code == '55P03' ||
        error.code == '40P01' ||
        error.code == '40001') {
      return 'The database is busy with another update. Try again in a moment.';
    }
    if (error.code == '54000' || error.code == '53200') {
      return 'This operation is too large for the app. Use the Supabase project backup.';
    }
    if (error.code == '23514' ||
        error.code == '23502' ||
        error.code == '22P02') {
      return 'Check the entered values and required fields.';
    }
    return 'The server could not complete this request. Database error ${error.code ?? 'unknown'}.';
  }
  return 'Could not complete the request. Check your connection and try again.';
}
