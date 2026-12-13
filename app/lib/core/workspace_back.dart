import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WorkspaceBackScope extends StatefulWidget {
  const WorkspaceBackScope({
    required this.atHome,
    required this.hasHistory,
    required this.drawerOpen,
    required this.onBack,
    required this.child,
    super.key,
  });

  final bool atHome;
  final bool hasHistory;
  final bool Function() drawerOpen;
  final VoidCallback onBack;
  final Widget child;

  @override
  State<WorkspaceBackScope> createState() => _WorkspaceBackScopeState();
}

class _WorkspaceBackScopeState extends State<WorkspaceBackScope> {
  bool _confirming = false;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> _confirmExit() async {
    if (_confirming) return;
    _confirming = true;
    try {
      final exit = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.exit_to_app_rounded),
          title: const Text('Exit AttendX?'),
          content: const Text(
            'Are you sure you want to close the app? You’ll stay signed in.',
          ),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stay'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Exit app'),
            ),
          ],
        ),
      );
      if (exit == true && mounted) await SystemNavigator.pop();
    } finally {
      _confirming = false;
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_android && !widget.hasHistory,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop || _confirming) return;
      if (_android &&
          !widget.drawerOpen() &&
          (widget.atHome || !widget.hasHistory)) {
        unawaited(_confirmExit());
      } else {
        widget.onBack();
      }
    },
    child: widget.child,
  );
}
