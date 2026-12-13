// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'data.dart' as db;
import 'design.dart';

String _formatTimestamp(String raw) {
  final parsed = DateTime.tryParse(raw)?.toLocal();
  if (parsed == null) return raw;
  return DateFormat('d MMM y · h:mm a').format(parsed);
}

class LegalConsentCheckbox extends StatelessWidget {
  const LegalConsentCheckbox({
    required this.value,
    required this.showError,
    required this.onChanged,
    required this.onOpenTerms,
    required this.onOpenPrivacy,
    super.key,
  });

  final bool value;
  final bool showError;
  final ValueChanged<bool> onChanged;
  final VoidCallback onOpenTerms;
  final VoidCallback onOpenPrivacy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
      height: 1.4,
    );
    final linkStyle = TextStyle(
      color: colors.primary,
      fontWeight: FontWeight.w700,
      decoration: TextDecoration.underline,
      decorationColor: colors.primary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => onChanged(!value),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: showError && !value
                  ? colors.errorContainer.withValues(alpha: .35)
                  : colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: showError && !value
                    ? colors.error
                    : colors.outlineVariant.withValues(alpha: .8),
                width: showError && !value ? 1.2 : 0.8,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Checkbox(
                  value: value,
                  visualDensity: VisualDensity.compact,
                  onChanged: (checked) => onChanged(checked ?? false),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('I accept the ', style: textStyle),
                        GestureDetector(
                          onTap: onOpenTerms,
                          child: Text('Terms & Conditions', style: linkStyle),
                        ),
                        Text(' and ', style: textStyle),
                        GestureDetector(
                          onTap: onOpenPrivacy,
                          child: Text('Privacy Policy', style: linkStyle),
                        ),
                        Text('.', style: textStyle),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (showError && !value)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 6),
            child: Text(
              'Please accept the Terms & Conditions and Privacy Policy to continue.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }
}

class TermsConditionsPage extends StatelessWidget {
  const TermsConditionsPage({
    this.embedded = false,
    this.onOpenPrivacy,
    super.key,
  });

  final bool embedded;
  final VoidCallback? onOpenPrivacy;

  @override
  Widget build(BuildContext context) {
    final content = PageBody(
      children: [
        const PageTitle(
          'Terms & Conditions',
          subtitle: 'Effective December 2026 · AttendX',
        ),
        const _LegalSection(
          icon: Icons.verified_user_outlined,
          tone: 0,
          title: '1. Community & Personal Attendance Tracking',
          body:
              'AttendX is a student-built attendance tracker created for classmates and peers to log classes, lab components, holidays, and personal attendance percentages. It is NOT an official college or university ERP record. Always use your official college portal for final institutional records.',
        ),
        const _LegalSection(
          icon: Icons.fact_check_outlined,
          tone: 1,
          title: '2. Self-Marked Attendance, Semesters & Timetable',
          body:
              'Students can track semesters (1 to 8), add personal subjects, schedule Mon–Sat timetables, mark classes, record cancellations or events, and track exams (automatically ending semester class days 1 day before End-Sem exams). Sundays, scheduled holidays, event days, and exam dates are excluded. Official Admin schedules and overrides are final.',
        ),
        const _LegalSection(
          icon: Icons.admin_panel_settings_outlined,
          tone: 4,
          title: '3. App Maintainers (Admin)',
          body:
              'Student maintainers acting as App Admin verify peer registrations, publish official shared timetables, resolve support requests, and keep shared branch/lab records accurate.',
        ),
        const _LegalSection(
          icon: Icons.lock_clock_outlined,
          tone: 3,
          title: '4. Security & Acceptable Conduct',
          body:
              'You must not automate requests, reverse-engineer or tamper with records, share private temporary passwords, or abuse rate-limited endpoints. Accounts violating fair-use rules may be suspended or removed.',
        ),
        const _LegalSection(
          icon: Icons.delete_sweep_outlined,
          tone: 2,
          title: '5. Account Removal (48-Hour Grace Period)',
          body:
              'You may request permanent account deletion from the Delete Account page inside your profile at any time. Requests auto-approve after 48 hours unless you cancel beforehand or an Admin processes the request earlier.',
        ),
        if (onOpenPrivacy != null)
          Panel(
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onOpenPrivacy,
                icon: const Icon(Icons.privacy_tip_outlined),
                label: const Text('Read Privacy Policy'),
              ),
            ),
          ),
      ],
    );
    if (embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('Terms & Conditions')),
      body: content,
    );
  }
}

class PrivacyPolicyPage extends StatelessWidget {
  const PrivacyPolicyPage({
    this.embedded = false,
    this.onOpenTerms,
    this.onOpenDeleteAccount,
    super.key,
  });

  final bool embedded;
  final VoidCallback? onOpenTerms;
  final VoidCallback? onOpenDeleteAccount;

  @override
  Widget build(BuildContext context) {
    final content = PageBody(
      children: [
        const PageTitle(
          'Privacy Policy',
          subtitle: 'Effective December 2026 · How AttendX handles your data',
        ),
        const _LegalSection(
          icon: Icons.badge_outlined,
          tone: 0,
          title: '1. Information We Collect',
          body:
              'AttendX is an independent student-built app (non-institutional) and stores only what is needed for your personal attendance tracking: your display name, enrollment ID, branch and lab group, class/semester records, and any custom subjects or exam schedules you add.',
        ),
        const _LegalSection(
          icon: Icons.notifications_active_outlined,
          tone: 4,
          title: '2. In-App Notices & Local Offline Storage',
          body:
              'AttendX keeps lightweight in-app notices for class cancellations, registration approvals, and deletion updates. Session tokens use encrypted device storage, and a read-only copy of your current workspace may be cached locally for offline viewing in classrooms and cleared automatically when you sign out.',
        ),
        const _LegalSection(
          icon: Icons.shield_outlined,
          tone: 1,
          title: '3. Strict Data Isolation & Zero Ads',
          body:
              'Every table uses strict PostgreSQL Row-Level Security (RLS) so peers can read and manage only their own data. AttendX includes zero third-party ad networks, analytics SDKs, or external data brokers.',
        ),
        const _LegalSection(
          icon: Icons.manage_accounts_outlined,
          tone: 2,
          title: '4. Your Rights & 48-Hour Account Deletion',
          body:
              'You can update your profile, export attendance CSV/PDF reports, or submit an in-app Account Deletion Request. Requests automatically execute after a 48-hour grace period (unless you cancel within 48 hours), anonymizing your profile, removing personal timetable data, and permanently disabling sign-in.',
        ),
        if (onOpenTerms != null || onOpenDeleteAccount != null)
          Panel(
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                if (onOpenTerms != null)
                  OutlinedButton.icon(
                    onPressed: onOpenTerms,
                    icon: const Icon(Icons.gavel_outlined),
                    label: const Text('Terms & Conditions'),
                  ),
                if (onOpenDeleteAccount != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    ),
                    onPressed: onOpenDeleteAccount,
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: const Text('Request Account Deletion'),
                  ),
              ],
            ),
          ),
      ],
    );
    if (embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy')),
      body: content,
    );
  }
}

class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({
    required this.repo,
    required this.profile,
    this.embedded = false,
    super.key,
  });

  final db.AttendxRepository repo;
  final db.Row profile;
  final bool embedded;

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  final _confirmText = TextEditingController();
  bool _acknowledged = false;
  bool _busy = false;
  late Future<List<db.Row>> _requestsFuture = _loadRequests();

  Future<List<db.Row>> _loadRequests() => widget.repo.list(
    'account_deletion_requests',
    order: 'created_at',
    descending: true,
    max: 10,
  );

  Future<void> _refresh() async {
    final next = _loadRequests();
    setState(() => _requestsFuture = next);
    try {
      await next;
    } catch (_) {}
  }

  @override
  void dispose() {
    _reason.dispose();
    _confirmText.dispose();
    super.dispose();
  }

  Future<void> _submitDeletion() async {
    if (_busy) return;
    if (!_acknowledged) {
      toast(context, 'Confirm that you understand this removes your account.');
      return;
    }
    if (!_form.currentState!.validate()) return;
    final confirmed = await confirm(
      context,
      'Submit deletion request?',
      'Your account is scheduled for automatic permanent deletion after a 48-hour grace period. You can cancel anytime within 48 hours to keep your account.',
      'Delete in 48 hours',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repo.call('request_account_deletion', {
        'reason_text': _reason.text.trim(),
      });
      if (!mounted) return;
      _reason.clear();
      _confirmText.clear();
      setState(() => _acknowledged = false);
      toast(context, 'Deletion scheduled (48h grace period). You can cancel anytime before then.');
      await _refresh();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _withdraw() async {
    if (_busy) return;
    final ok = await confirm(
      context,
      'Keep your account?',
      'Your AttendX account will remain active and your scheduled 48-hour deletion will be cancelled immediately.',
      'Keep account',
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repo.call('cancel_account_deletion');
      if (!mounted) return;
      toast(context, 'Deletion cancelled. Your account remains active.');
      await _refresh();
    } catch (error) {
      if (mounted) toast(context, db.userError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _remainingLabel(String rawScheduled) {
    final target = DateTime.tryParse(rawScheduled)?.toLocal();
    if (target == null) return 'Scheduled after 48-hour grace period';
    final diff = target.difference(DateTime.now());
    if (diff.isNegative) {
      return 'Grace period elapsed · Processing deletion (${_formatTimestamp(rawScheduled)})';
    }
    final hours = diff.inHours;
    final mins = diff.inMinutes % 60;
    return 'Auto-deletes in ${hours}h ${mins}m · ${_formatTimestamp(rawScheduled)}';
  }

  @override
  Widget build(BuildContext context) {
    final isOwner = widget.profile['role'] == 'super_admin';
    final content = PageBody(
      onRefresh: _refresh,
      children: [
        const PageTitle(
          'Delete Account',
          subtitle: 'Schedule permanent account deletion with a 48-hour grace period.',
        ),
        const ToneBanner(
          icon: Icons.warning_amber_rounded,
          tone: 2,
          title: '48-Hour Auto-Approve Grace Period',
          message:
              'Your deletion request enters a 48-hour waiting window. Cancel anytime within 48 hours to keep your account. After 48 hours (or earlier Admin approval), your profile and personal timetable are wiped and sign-in is permanently disabled.',
        ),
        if (isOwner)
          const ToneBanner(
            icon: Icons.admin_panel_settings_outlined,
            tone: 3,
            title: 'Admin Account Protection',
            message:
                'Admin owner accounts cannot be self-deleted through the student deletion flow.',
          )
        else
          FutureBuilder<List<db.Row>>(
            future: _requestsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const AttendxLoading(
                  LoadingScene.settings,
                  compact: true,
                );
              }
              if (snapshot.hasError) {
                return ToneBanner(
                  icon: Icons.error_outline,
                  tone: 2,
                  title: 'Could not load deletion status',
                  message: db.userError(snapshot.error!),
                );
              }
              final rows = snapshot.data ?? const [];
              final pending = rows
                  .where((r) => r['status'] == 'pending')
                  .firstOrNull;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (pending != null)
                    Panel(
                      tone: 3,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Expanded(
                                child: Text(
                                  'Pending Deletion Request',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                              StatusTag(db.value(pending, 'status')),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Submitted ${_formatTimestamp(db.value(pending, 'created_at'))}',
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _remainingLabel(db.value(pending, 'scheduled_delete_at')),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (pending['reason'] != null &&
                              db.value(pending, 'reason').isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text('Reason: ${db.value(pending, 'reason')}'),
                          ],
                          const SizedBox(height: 14),
                          FilledButton.tonalIcon(
                            onPressed: _busy ? null : _withdraw,
                            icon: const Icon(Icons.undo_rounded),
                            label: Text(
                              _busy ? 'Cancelling…' : 'Keep My Account (Cancel Deletion)',
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Panel(
                      child: Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'Submit Account Deletion Request',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 17,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Signed in as ${db.value(widget.profile, 'full_name')} (${db.value(widget.profile, 'enrollment', 'Student')}).',
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: _reason,
                              minLines: 2,
                              maxLines: 4,
                              maxLength: 1000,
                              decoration: const InputDecoration(
                                labelText: 'Reason (optional)',
                                hintText:
                                    'e.g., Graduated, transferred college, no longer enrolled',
                              ),
                            ),
                            const SizedBox(height: 10),
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _acknowledged,
                              onChanged: (checked) => setState(
                                () => _acknowledged = checked ?? false,
                              ),
                              title: const Text(
                                'I understand this permanently disables my AttendX login and removes my personal data once reviewed.',
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextFormField(
                              controller: _confirmText,
                              textCapitalization: TextCapitalization.characters,
                              decoration: const InputDecoration(
                                labelText: 'Type DELETE to confirm',
                                hintText: 'DELETE',
                              ),
                              validator: (value) =>
                                  (value ?? '').trim().toUpperCase() == 'DELETE'
                                  ? null
                                  : 'Type DELETE to confirm your request',
                            ),
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              onPressed: _busy ? null : _submitDeletion,
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Theme.of(context).colorScheme.error,
                                foregroundColor:
                                    Theme.of(context).colorScheme.onError,
                              ),
                              icon: const Icon(Icons.delete_forever_outlined),
                              label: Text(
                                _busy
                                    ? 'Submitting…'
                                    : 'Submit Deletion Request',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (rows.any((r) => r['status'] != 'pending')) ...[
                    const SizedBox(height: 14),
                    const PageTitle('Previous requests'),
                    for (final row in rows.where((r) => r['status'] != 'pending'))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Panel(
                          padding: 14,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      _formatTimestamp(
                                        db.value(row, 'created_at'),
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  StatusTag(db.value(row, 'status')),
                                ],
                              ),
                              if (row['admin_note'] != null &&
                                  db.value(row, 'admin_note').isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text('Note: ${db.value(row, 'admin_note')}'),
                              ],
                            ],
                          ),
                        ),
                      ),
                  ],
                ],
              );
            },
          ),
      ],
    );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(title: const Text('Delete Account')),
      body: content,
    );
  }
}

class _LegalSection extends StatelessWidget {
  const _LegalSection({
    required this.icon,
    required this.tone,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final int tone;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Panel(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AccentIcon(icon, tone: tone, size: 40),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
              const SizedBox(height: 6),
              Text(body),
            ],
          ),
        ),
      ],
    ),
  );
}
