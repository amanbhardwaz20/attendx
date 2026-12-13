import 'package:web/web.dart' as web;

String? takeRecoveryHash() {
  final uri = Uri.parse(web.window.location.href);
  const prefix = 'attendx-recovery=';
  if (!uri.fragment.startsWith(prefix)) return null;
  // Keep the one-time secret out of the address bar and browser history.
  web.window.history.replaceState(null, '', uri.removeFragment().toString());
  final token = uri.fragment.substring(prefix.length);
  return RegExp(r'^[A-Za-z0-9_-]{32,256}$').hasMatch(token) ? token : '';
}
