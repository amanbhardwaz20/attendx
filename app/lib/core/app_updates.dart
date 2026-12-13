import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'design.dart';

const _channel = MethodChannel('com.attendx.app/updates');

bool get supportsAppUpdates =>
    !const bool.fromEnvironment('GOOGLE_PLAY_BUILD') &&
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.android;

class AppUpdateHost extends StatefulWidget {
  const AppUpdateHost({required this.child, super.key});

  final Widget child;

  static VoidCallback? checkFrom(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_UpdateControls>()?.check;

  @override
  State<AppUpdateHost> createState() => _AppUpdateHostState();
}

class _AppUpdateHostState extends State<AppUpdateHost>
    with WidgetsBindingObserver {
  bool _checking = false, _showing = false;
  int? _offered;
  DateTime? _lastCheck;

  @override
  void initState() {
    super.initState();
    if (supportsAppUpdates) {
      WidgetsBinding.instance.addObserver(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_check());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final previous = _lastCheck;
    if (state == AppLifecycleState.resumed &&
        (previous == null ||
            DateTime.now().difference(previous) >=
                const Duration(minutes: 5))) {
      unawaited(_check());
    }
  }

  @override
  void dispose() {
    if (supportsAppUpdates) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _check({bool manual = false}) async {
    if (_checking || _showing) return;
    _checking = true;
    _lastCheck = DateTime.now();
    try {
      final update = await _channel.invokeMapMethod<String, Object?>('check');
      if (!mounted) return;
      if (update == null) {
        if (manual) toast(context, 'AttendX is up to date.');
        return;
      }
      final code = update['code'] as int;
      if (!manual && _offered == code) return;
      _offered = code;
      _showing = true;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpdateDialog(
          name: update['name'] as String,
          bytes: update['size'] as int,
          downloaded: update['ready'] == true,
        ),
      );
    } on PlatformException {
      if (mounted && manual) {
        toast(context, 'Couldn’t check for updates. Try again shortly.');
      }
    } on MissingPluginException {
      if (mounted && manual) {
        toast(context, 'Updates are unavailable in this build.');
      }
    } finally {
      _showing = false;
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) => supportsAppUpdates
      ? _UpdateControls(
          check: () => unawaited(_check(manual: true)),
          child: widget.child,
        )
      : widget.child;
}

class _UpdateControls extends InheritedWidget {
  const _UpdateControls({required this.check, required super.child});

  final VoidCallback check;

  @override
  bool updateShouldNotify(_UpdateControls oldWidget) => false;
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.name,
    required this.bytes,
    required this.downloaded,
  });

  final String name;
  final int bytes;
  final bool downloaded;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  late bool _downloaded = widget.downloaded;
  bool _working = false, _cancelling = false;
  int _progress = 0;
  String? _message;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (mounted && call.method == 'progress' && call.arguments is int) {
        setState(() => _progress = (call.arguments as int).clamp(0, 99));
      }
    });
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _download() async {
    setState(() {
      _working = true;
      _message = null;
      _progress = 0;
    });
    try {
      await _channel.invokeMethod<void>('download');
      if (mounted) setState(() => _downloaded = true);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _message = switch (error.code) {
          'cancelled' => 'Download cancelled.',
          'verification' =>
            'The update couldn’t be verified. Please try again later.',
          _ =>
            'The download didn’t finish. Check your connection and free storage.',
        };
      });
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _cancelling = false;
        });
      }
    }
  }

  Future<void> _install() async {
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      final result = await _channel.invokeMethod<String>('install');
      if (!mounted) return;
      setState(() {
        _message = result == 'permission'
            ? 'Allow installs from AttendX in Android Settings, then return and tap Install update.'
            : 'Follow Android’s installation prompt.';
      });
    } on PlatformException {
      if (mounted) {
        setState(() => _message = 'Android couldn’t open the installer.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final downloading = _working && !_downloaded;
    final megabytes = (widget.bytes / 1000000).toStringAsFixed(0);
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        icon: const Icon(Icons.system_update_rounded),
        title: Text(
          _downloaded ? 'Update ready to install' : 'AttendX update available',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version ${widget.name} · $megabytes MB'),
            const SizedBox(height: 10),
            if (downloading) ...[
              LinearProgressIndicator(
                value: _progress / 100,
                semanticsLabel: 'Update download',
                semanticsValue: '$_progress%',
              ),
              const SizedBox(height: 8),
              Text(
                _progress == 99
                    ? 'Verifying update…'
                    : 'Downloading… $_progress%',
              ),
            ] else
              Text(
                _downloaded
                    ? 'Android will ask you to confirm the installation.'
                    : 'Download the update here and install it when you’re ready.',
              ),
            if (_message != null) ...[
              const SizedBox(height: 10),
              Semantics(liveRegion: true, child: Text(_message!)),
            ],
          ],
        ),
        actions: [
          if (downloading)
            TextButton(
              onPressed: _cancelling
                  ? null
                  : () {
                      setState(() => _cancelling = true);
                      unawaited(_channel.invokeMethod<void>('cancel'));
                    },
              child: const Text('Cancel download'),
            )
          else ...[
            TextButton(
              onPressed: _working ? null : () => Navigator.pop(context),
              child: const Text('Later'),
            ),
            FilledButton.icon(
              onPressed: _working
                  ? null
                  : _downloaded
                  ? _install
                  : _download,
              icon: Icon(_downloaded ? Icons.install_mobile : Icons.download),
              label: Text(_downloaded ? 'Install update' : 'Download update'),
            ),
          ],
        ],
      ),
    );
  }
}
