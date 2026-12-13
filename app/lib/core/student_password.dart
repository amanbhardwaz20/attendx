import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'data.dart' as db;

class StudentPasswordForm extends StatefulWidget {
  const StudentPasswordForm(
    this.repo, {
    this.temporary = false,
    required this.onChanged,
    super.key,
  });
  final db.AttendxRepository repo;
  final bool temporary;
  final Future<void> Function() onChanged;
  @override
  State<StudentPasswordForm> createState() => _StudentPasswordFormState();
}

class _StudentPasswordFormState extends State<StudentPasswordForm> {
  final form = GlobalKey<FormState>();
  final current = TextEditingController(),
      password = TextEditingController(),
      confirmation = TextEditingController();
  bool saving = false, hidden = true;
  String? message;
  @override
  void dispose() {
    current.dispose();
    password.dispose();
    confirmation.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      message = null;
    });
    try {
      await widget.repo.client.functions.invoke(
        'student-access',
        body: {
          'action': 'change_password',
          'password': password.text,
          if (!widget.temporary) 'current_password': current.text,
        },
      );
      if (mounted) await widget.onChanged();
    } catch (error) {
      if (mounted) setState(() => message = db.userError(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget field(
    TextEditingController controller,
    String label,
    String? Function(String?) check,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      controller: controller,
      enabled: !saving,
      obscureText: hidden,
      autocorrect: false,
      enableSuggestions: false,
      validator: check,
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.temporary) ...[
          const Text(
            'Set your own password to continue. Then sign in again with your college ID.',
          ),
          const SizedBox(height: 14),
        ],
        if (!widget.temporary)
          field(
            current,
            'Current password',
            (v) =>
                v == null || v.isEmpty ? 'Enter your current password' : null,
          ),
        field(password, 'New password', (v) {
          if (v == null || v.length < 6) return 'Enter at least 6 characters';
          if (utf8.encode(v).length > 72) return 'Choose a shorter password';
          if (!widget.temporary && v == current.text) {
            return 'Choose a different password';
          }
          return null;
        }),
        field(
          confirmation,
          'Confirm new password',
          (v) => v == password.text ? null : 'Passwords must match',
        ),
        TextButton(
          onPressed: saving ? null : () => setState(() => hidden = !hidden),
          child: Text(hidden ? 'Show passwords' : 'Hide passwords'),
        ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        FilledButton(
          onPressed: saving ? null : submit,
          child: Text(saving ? 'Saving…' : 'Save new password'),
        ),
      ],
    ),
  );
}
