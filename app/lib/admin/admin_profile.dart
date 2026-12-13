import 'dart:convert';

// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/data.dart' as db;
import '../core/design.dart';
import '../core/legal_support.dart';
import 'admin_mfa.dart';
import 'password_guard.dart';

class AdminProfilePage extends StatefulWidget {
  const AdminProfilePage({
    required this.repo,
    required this.profile,
    required this.onNameSaved,
    super.key,
  });

  final db.AttendxRepository repo;
  final db.Row profile;
  final VoidCallback onNameSaved;

  @override
  State<AdminProfilePage> createState() => _AdminProfilePageState();
}

class _AdminProfilePageState extends State<AdminProfilePage> {
  final nameForm = GlobalKey<FormState>();
  final passwordForm = GlobalKey<FormState>();
  late final name = TextEditingController(
    text: db.value(widget.profile, 'full_name'),
  );
  final current = TextEditingController();
  final replacement = TextEditingController();
  final confirmPassword = TextEditingController();
  bool savingName = false, savingPassword = false, reveal = false;
  String? passwordError;

  @override
  void dispose() {
    for (final controller in [name, current, replacement, confirmPassword]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> saveName() async {
    final displayName = name.text.trim();
    if (savingName || !nameForm.currentState!.validate()) return;
    if (displayName == db.value(widget.profile, 'full_name')) {
      toast(context, 'Your display name is already up to date.');
      return;
    }
    setState(() => savingName = true);
    try {
      await widget.repo.call('update_my_name', {'new_name': displayName});
      if (!mounted) return;
      toast(context, 'Display name saved.');
      widget.onNameSaved();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => savingName = false);
    }
  }

  Future<void> savePassword() async {
    if (savingPassword || !passwordForm.currentState!.validate()) return;
    setState(() {
      savingPassword = true;
      passwordError = null;
    });
    try {
      await changeAdminPassword(
        widget.repo.client.auth,
        current.text,
        replacement.text,
      );
      if (!mounted) return;
      for (final controller in [current, replacement, confirmPassword]) {
        controller.clear();
      }
      setState(() => reveal = false);
      toast(context, 'Password updated.');
    } on AuthException catch (error) {
      if (mounted) {
        setState(
          () => passwordError = switch (error.code) {
            'invalid_credentials' || 'incorrect_password' =>
              'Your current password could not be verified.',
            'reauthentication_needed' =>
              'Sign out and sign back in, then retry the password change.',
            'over_request_rate_limit' =>
              'Too many tries. Wait a few minutes before trying again.',
            'weak_password' => 'Choose a stronger new password.',
            'same_password' =>
              'Choose a password different from your current one.',
            _ =>
              'Could not change your password. Check your current password and try again.',
          },
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => passwordError = 'Could not change your password. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => savingPassword = false);
    }
  }

  Widget passwordField(
    TextEditingController controller,
    String label,
    String? Function(String?) validate,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      decoration: InputDecoration(labelText: label),
      autocorrect: false,
      enableSuggestions: false,
      obscureText: !reveal,
      enabled: !savingPassword,
      autofillHints: [
        controller == current
            ? AutofillHints.password
            : AutofillHints.newPassword,
      ],
      validator: validate,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final auth = widget.repo.client.auth;
    final verified =
        auth.currentUser?.factors?.any(
          (item) =>
              item.factorType == FactorType.totp &&
              item.status == FactorStatus.verified,
        ) ??
        false;
    return PageBody(
      children: [
        const PageTitle(
          'Admin profile',
          subtitle: 'Manage your name, password and sign-in protection',
        ),
        WorkspaceColumns(
          primary: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Panel(
                child: Form(
                  key: nameForm,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const PageTitle('Personal details'),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: name,
                        enabled: !savingName,
                        textCapitalization: TextCapitalization.words,
                        autofillHints: const [AutofillHints.name],
                        decoration: const InputDecoration(
                          labelText: 'Display name',
                        ),
                        validator: (value) {
                          final length = (value ?? '').trim().runes.length;
                          return length < 2 || length > 120
                              ? 'Enter 2 to 120 characters.'
                              : null;
                        },
                        onFieldSubmitted: (_) => saveName(),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.tonal(
                        onPressed: savingName ? null : saveName,
                        child: Text(
                          savingName ? 'Saving…' : 'Save display name',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Panel(
                child: Form(
                  key: passwordForm,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const PageTitle('Change password'),
                        const SizedBox(height: 12),
                        passwordField(
                          current,
                          'Current password',
                          (value) => value == null || value.isEmpty
                              ? 'Enter your current password.'
                              : null,
                        ),
                        passwordField(replacement, 'New password', (value) {
                          final secret = value ?? '';
                          if (secret.length < 10 ||
                              utf8.encode(secret).length > 72) {
                            return 'Use at least 10 characters and at most 72 bytes.';
                          }
                          return secret == current.text
                              ? 'Choose a different password.'
                              : null;
                        }),
                        passwordField(
                          confirmPassword,
                          'Confirm new password',
                          (value) => value != replacement.text
                              ? 'Passwords must match.'
                              : null,
                        ),
                        TextButton.icon(
                          onPressed: savingPassword
                              ? null
                              : () => setState(() => reveal = !reveal),
                          icon: Icon(
                            reveal
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                          label: Text(
                            reveal ? 'Hide passwords' : 'Show passwords',
                          ),
                        ),
                        if (passwordError != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(passwordError!),
                            ),
                          ),
                        FilledButton(
                          onPressed: savingPassword ? null : savePassword,
                          child: Text(
                            savingPassword ? 'Updating…' : 'Update password',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          secondary: Panel(
            tone: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PageTitle('Sign-in security'),
                const SizedBox(height: 8),
                Text(
                  auth.currentUser?.email ?? db.value(widget.profile, 'email'),
                ),
                const SizedBox(height: 13),
                ToneBanner(
                  icon: Icons.shield_outlined,
                  title: verified
                      ? 'Authenticator enabled'
                      : 'Authenticator setup',
                  message: verified
                      ? 'Your admin sign-in uses a second verification step.'
                      : 'Add a second verification step for admin sign-in.',
                  tone: 3,
                ),
                TextButton.icon(
                  onPressed: () async {
                    await showAdminSecurity(context, auth);
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.shield_outlined),
                  label: const Text('Manage Authenticator'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const PageTitle('Legal & compliance'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const TermsConditionsPage(),
                      ),
                    ),
                    icon: const Icon(Icons.gavel_outlined),
                    label: const Text('Terms & Conditions'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PrivacyPolicyPage(),
                      ),
                    ),
                    icon: const Icon(Icons.privacy_tip_outlined),
                    label: const Text('Privacy Policy'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
