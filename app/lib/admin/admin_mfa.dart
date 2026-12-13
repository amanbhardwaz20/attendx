// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/design.dart';

bool adminVerificationNeeded(GoTrueClient auth) {
  try {
    final aal = auth.mfa.getAuthenticatorAssuranceLevel();
    return aal.nextLevel == AuthenticatorAssuranceLevels.aal2 &&
        aal.currentLevel != AuthenticatorAssuranceLevels.aal2;
  } on FormatException {
    return true;
  }
}

Future<void> showAdminSecurity(BuildContext context, GoTrueClient auth) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _AdminSecurityDialog(auth),
  );
}

class _AdminSecurityDialog extends StatefulWidget {
  const _AdminSecurityDialog(this.auth);

  final GoTrueClient auth;

  @override
  State<_AdminSecurityDialog> createState() => _AdminSecurityDialogState();
}

class _AdminSecurityDialogState extends State<_AdminSecurityDialog> {
  AuthMFAEnrollResponse? enrollment;
  bool loading = false;
  String? error;

  Future<void> start() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final backup = factorsFor(widget.auth).isNotEmpty;
      if (backup && adminVerificationNeeded(widget.auth)) {
        throw StateError('Verify your primary factor first');
      }
      final result = await widget.auth.mfa.enroll(
        issuer: backup ? 'AttendX backup' : 'AttendX',
        friendlyName: backup
            ? 'Backup ${DateTime.now().millisecondsSinceEpoch}'
            : 'Primary ${DateTime.now().millisecondsSinceEpoch}',
      );
      if (mounted) setState(() => enrollment = result);
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not start setup. Try again shortly.');
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = factorsFor(widget.auth).length;
    final verified = count > 0;
    final setup = enrollment;
    return AlertDialog(
      title: const Text('Admin security'),
      scrollable: true,
      content: SizedBox(
        width: 390,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (setup?.totp case final totp?)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    verified
                        ? 'On a separate trusted device, add a time-based account named AttendX backup. Enter the setup key below, then confirm its six-digit code. Never send this key to anyone.'
                        : 'Add a time-based account named AttendX in your authenticator app using this setup key. Keep the key private.',
                  ),
                  const SizedBox(height: 10),
                  SelectableText(totp.secret),
                  const SizedBox(height: 12),
                  _CodeForm(
                    onSubmit: (code) => widget.auth.mfa.challengeAndVerify(
                      factorId: setup!.id,
                      code: code,
                    ),
                    onVerified: () => Navigator.pop(context),
                  ),
                ],
              )
            else if (verified)
              Text(
                count > 1
                    ? 'Backup ready. You can choose a verified authenticator at sign-in.'
                    : 'Your authenticator is active. Add a backup on another device now in case you lose access to this phone.',
              )
            else
              const Text(
                'Use an authenticator app to require a six-digit code when you sign in as an administrator.',
              ),
            if (error != null) Text(error!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: loading ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (count < 2 && setup == null)
          FilledButton(
            onPressed: loading ? null : start,
            child: Text(
              verified ? 'Add backup authenticator' : 'Set up authenticator',
            ),
          ),
      ],
    );
  }
}

List<Factor> factorsFor(GoTrueClient auth) =>
    (auth.currentUser?.factors ?? <Factor>[])
        .where(
          (f) =>
              f.status == FactorStatus.verified &&
              f.factorType == FactorType.totp,
        )
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

class AdminMfaPrompt extends StatefulWidget {
  const AdminMfaPrompt({
    required this.auth,
    required this.onVerified,
    super.key,
  });

  final GoTrueClient auth;
  final VoidCallback onVerified;

  @override
  State<AdminMfaPrompt> createState() => _PromptState();
}

class _PromptState extends State<AdminMfaPrompt> {
  String? selected;
  @override
  Widget build(BuildContext context) {
    final auth = widget.auth;
    final factors = factorsFor(auth);
    final factor =
        factors.where((item) => item.id == selected).firstOrNull ??
        factors.firstOrNull;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Panel(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AccentIcon(Icons.shield_outlined, tone: 4),
                  const SizedBox(height: 14),
                  const PageTitle('Verify your admin sign-in'),
                  const SizedBox(height: 10),
                  if (factors.length > 1 && factor != null) ...[
                    DropdownButtonFormField<String>(
                      initialValue: factor.id,
                      decoration: const InputDecoration(
                        labelText: 'Verification method',
                      ),
                      isExpanded: true,
                      items: [
                        for (final (i, item) in factors.indexed)
                          DropdownMenuItem(
                            value: item.id,
                            child: Text(
                              i == 0
                                  ? 'Main authenticator'
                                  : i == 1
                                  ? 'Backup authenticator'
                                  : 'Authenticator ${i + 1}',
                            ),
                          ),
                      ],
                      onChanged: (id) => setState(() => selected = id),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (factor != null)
                    _CodeForm(
                      key: ValueKey(factor.id),
                      onSubmit: (code) => auth.mfa.challengeAndVerify(
                        factorId: factor.id,
                        code: code,
                      ),
                      onVerified: widget.onVerified,
                    )
                  else
                    const Text(
                      'No app-based authenticator is available. Use your Supabase account recovery process.',
                    ),
                  TextButton(
                    onPressed: () => auth.signOut(scope: SignOutScope.local),
                    child: const Text('Sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CodeForm extends StatefulWidget {
  const _CodeForm({
    super.key,
    required this.onSubmit,
    required this.onVerified,
  });

  final Future<AuthMFAVerifyResponse> Function(String) onSubmit;
  final VoidCallback onVerified;

  @override
  State<_CodeForm> createState() => _CodeFormState();
}

class _CodeFormState extends State<_CodeForm> {
  final controller = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> verify() async {
    if (busy) return;
    if (!RegExp(r'^\d{6}$').hasMatch(controller.text)) {
      setState(() => error = 'Enter the six-digit code.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onSubmit(controller.text);
      if (mounted) widget.onVerified();
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'That code could not be verified. Try the latest code.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: controller,
        enabled: !busy,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        decoration: InputDecoration(
          labelText: 'Authenticator code',
          errorText: error,
        ),
        onSubmitted: (_) => verify(),
      ),
      const SizedBox(height: 10),
      FilledButton(
        onPressed: busy ? null : verify,
        child: Text(busy ? 'Verifying…' : 'Verify code'),
      ),
    ],
  );
}
