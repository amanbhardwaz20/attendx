// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'design.dart';

class AdminRecoveryLink extends StatefulWidget {
  const AdminRecoveryLink({
    required this.auth,
    required this.tokenHash,
    required this.onClose,
    super.key,
  });

  final GoTrueClient auth;
  final String tokenHash;
  final VoidCallback onClose;

  @override
  State<AdminRecoveryLink> createState() => _AdminRecoveryLinkState();
}

class _AdminRecoveryLinkState extends State<AdminRecoveryLink> {
  bool busy = false;
  bool failed = false;

  Future<void> verify() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.auth.verifyOTP(
        type: OtpType.recovery,
        tokenHash: widget.tokenHash,
      );
      if (mounted) widget.onClose();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final invalid = failed || widget.tokenHash.isEmpty;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Panel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const BrandMark(),
                    const SizedBox(height: 16),
                    const PageTitle('Reset admin password'),
                    const SizedBox(height: 10),
                    Text(
                      invalid
                          ? 'This link could not be verified. Request a fresh email from the AttendX admin sign-in page.'
                          : 'Tap Continue to use the password reset link you requested.',
                    ),
                    const SizedBox(height: 16),
                    if (!invalid)
                      FilledButton(
                        onPressed: busy ? null : verify,
                        child: Text(busy ? 'Checking link…' : 'Continue'),
                      ),
                    TextButton(
                      onPressed: busy ? null : widget.onClose,
                      child: const Text('Back to admin sign in'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
