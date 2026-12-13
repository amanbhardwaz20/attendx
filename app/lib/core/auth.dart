import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'data.dart' as db;
import 'design.dart';
import 'legal_support.dart';

const _configuredRecoveryUrl = String.fromEnvironment('AUTH_REDIRECT_URL');
String get adminRecoveryUrl => _configuredRecoveryUrl.isNotEmpty
    ? _configuredRecoveryUrl
    : (kIsWeb ? '${Uri.base.origin}/' : 'com.attendx.app://auth/callback');

enum AuthMode { student, admin, register, studentForgot, forgot, recovery }

class AuthPage extends StatefulWidget {
  const AuthPage(
    this.repo, {
    this.recovery = false,
    this.openAdmin = false,
    this.passwordWasReset = false,
    this.onRecovered,
    super.key,
  });
  final db.AttendxRepository repo;
  final bool recovery, openAdmin, passwordWasReset;
  final Future<void> Function()? onRecovered;
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final form = GlobalKey<FormState>();
  final email = TextEditingController();
  final name = TextEditingController();
  final enrollment = TextEditingController();
  final password = TextEditingController();
  final confirmation = TextEditingController();
  late AuthMode mode = widget.recovery
      ? AuthMode.recovery
      : widget.openAdmin
      ? AuthMode.admin
      : AuthMode.student;
  List<db.Row> branches = [], groups = [];
  String? branch, group;
  int semesterNo = 1;
  late String? message = widget.passwordWasReset
      ? 'Password changed. Sign in with your new password.'
      : null;
  Timer? suggestionTimer, retryTimer;
  static DateTime? retryAt;
  static const cooldownKey = 'attendx.reset.until';
  @override
  void initState() {
    super.initState();
    unawaited(restoreCooldown());
  }

  Future<void> restoreCooldown() async {
    try {
      final ms = (await SharedPreferences.getInstance()).getInt(cooldownKey);
      if (ms == null || !mounted) return;
      final until = DateTime.fromMillisecondsSinceEpoch(ms);
      if (until.isAfter(retryAt ?? DateTime.now()) &&
          !until.isAfter(DateTime.now().add(const Duration(seconds: 61)))) {
        setState(() => retryAt = until);
        refreshCountdown();
      }
    } catch (_) {
      /* In-memory fallback for restricted browsers. */
    }
  }

  Future<void> rememberCooldown() async {
    try {
      await (await SharedPreferences.getInstance()).setInt(
        cooldownKey,
        retryAt!.millisecondsSinceEpoch,
      );
    } catch (_) {
      /* Storage unavailable. */
    }
  }

  int get waitSeconds => mode != AuthMode.forgot && mode != AuthMode.studentForgot
      ? 0
      : ((retryAt?.difference(DateTime.now()).inMilliseconds ?? 0) / 1000)
            .ceil()
            .clamp(0, 3600);

  void refreshCountdown() {
    retryTimer?.cancel();
    if (waitSeconds > 0) {
      retryTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || waitSeconds == 0) timer.cancel();
        if (mounted) setState(() {});
      });
    }
  }

  db.Row suggestion = const {};
  bool branchEdited = false, groupEdited = false;
  bool busy = false, loading = false, obscure = true;
  bool acceptedLegal = false, legalError = false;
  late bool success = widget.passwordWasReset;
  bool get needsLegalConsent =>
      mode == AuthMode.student || mode == AuthMode.register;
  static final idPattern = RegExp(r'^[A-Z0-9][A-Z0-9/_-]{1,39}$');
  static final emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  @override
  void dispose() {
    retryTimer?.cancel();
    suggestionTimer?.cancel();
    for (final controller in [
      email,
      name,
      enrollment,
      password,
      confirmation,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void select(AuthMode next) {
    form.currentState?.reset();
    password.clear();
    confirmation.clear();
    setState(() {
      mode = next;
      refreshCountdown();
      message = null;
      success = false;
      legalError = false;
      obscure = true;
      if (next == AuthMode.register) {
        branchEdited = false;
        groupEdited = false;
        semesterNo = 1;
      }
    });
    if (next == AuthMode.register) {
      if (branches.isEmpty || groups.isEmpty) {
        loadOptions();
      } else if (enrollment.text.isNotEmpty) {
        lookupPlacement(enrollment.text);
      }
    }
  }

  void lookupPlacement(String text) {
    suggestionTimer?.cancel();
    final id = text.trim().toUpperCase();
    setState(() {
      suggestion = const {};
      if (mode == AuthMode.register) {
        if (!branchEdited) branch = null;
        if (!groupEdited) group = null;
      }
    });
    if (!idPattern.hasMatch(id)) return;
    suggestionTimer = Timer(const Duration(milliseconds: 380), () async {
      try {
        final data = db.record(
          await widget.repo.call('suggest_enrollment', {'college_id': id}),
        );
        if (!mounted || enrollment.text.trim().toUpperCase() != id) return;
        setState(() {
          suggestion = data;
          if (mode == AuthMode.register) {
            if (!branchEdited) branch = data['branch_id'] as String?;
            if (!groupEdited) group = data['lab_group_id'] as String?;
          }
        });
      } catch (_) {
        // Students can select their own branch and group while lookup is unavailable.
      }
    });
  }

  Future<void> loadOptions() async {
    setState(() => loading = true);
    try {
      final result = await Future.wait([
        widget.repo.list('branches', active: true, order: 'name'),
        widget.repo.list('lab_groups', active: true, order: 'name'),
      ]);
      if (!mounted) return;
      setState(() {
        branches = result[0];
        groups = result[1];
        message = null;
      });
      if (enrollment.text.isNotEmpty) lookupPlacement(enrollment.text);
    } catch (error) {
      if (mounted) setState(() => message = db.userError(error));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<db.Row> studentRequest(String action) async {
    final result = await widget.repo.client.functions.invoke(
      'student-access',
      body: {
        'action': action,
        if (action == 'admin_login')
          'email': email.text.trim()
        else
          'college_id': enrollment.text.trim().toUpperCase(),
        'password': password.text,
        if (action == 'register') ...{
          'full_name': name.text.trim(),
          'email': email.text.trim().toLowerCase(),
          'branch_id': branch,
          'lab_group_id': group,
          'semester_no': semesterNo,
        },
      },
    );
    return db.record(result.data);
  }

  Future<void> submit() async {
    if (busy || waitSeconds > 0) return;
    final valid = form.currentState!.validate();
    if (needsLegalConsent && !acceptedLegal) {
      setState(() => legalError = true);
      return;
    }
    if (!valid) return;
    setState(() {
      busy = true;
      message = null;
      success = false;
    });
    final auth = widget.repo.client.auth;
    try {
      switch (mode) {
        case AuthMode.student:
          final session = await studentRequest('login');
          await auth.setSession(
            session['refresh_token'] as String,
            accessToken: session['access_token'] as String,
          );
        case AuthMode.admin:
          final session = await studentRequest('admin_login');
          await auth.setSession(
            session['refresh_token'] as String,
            accessToken: session['access_token'] as String,
          );
        case AuthMode.register:
          await studentRequest('register');
          if (mounted) {
            final submittedId = enrollment.text.trim().toUpperCase();
            select(AuthMode.student);
            enrollment.text = submittedId;
            setState(() {
              success = true;
              message =
                  'Application sent. Sign in with your college ID once an administrator approves it.';
            });
          }
        case AuthMode.studentForgot:
          await auth.resetPasswordForEmail(
            email.text.trim(),
            redirectTo: adminRecoveryUrl,
          );
          retryAt = DateTime.now().add(const Duration(seconds: 60));
          unawaited(rememberCooldown());
          if (mounted) refreshCountdown();
          if (mounted) {
            setState(() {
              success = true;
              message =
                  'If this email is registered, a password reset link has been sent. Open the link in your email to set a new password.';
            });
          }
        case AuthMode.forgot:
          await auth.resetPasswordForEmail(
            email.text.trim(),
            redirectTo: adminRecoveryUrl,
          );
          retryAt = DateTime.now().add(const Duration(seconds: 60));
          unawaited(rememberCooldown());
          if (mounted) refreshCountdown();
          if (mounted) {
            setState(() {
              success = true;
              message =
                  'If this admin email is registered, a reset link will arrive shortly. Open the newest email.';
            });
          }
        case AuthMode.recovery:
          await auth.updateUser(UserAttributes(password: password.text));
          if (widget.onRecovered == null) {
            await auth.signOut(scope: SignOutScope.global);
          } else {
            await widget.onRecovered!();
          }
      }
    } on AuthException catch (error) {
      if (!mounted) return;
      if ((mode == AuthMode.forgot || mode == AuthMode.studentForgot) &&
          isResetLimit(error)) {
        retryAt = DateTime.now().add(const Duration(seconds: 60));
        unawaited(rememberCooldown());
        refreshCountdown();
        setState(
          () => message =
              'Reset email limit reached. Check your inbox and spam for the latest link. If it hasn’t arrived, wait up to an hour before trying again.',
        );
      } else {
        setState(() => message = db.userError(error));
      }
    } catch (error) {
      if (mounted) setState(() => message = db.userError(error));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(
    TextEditingController controller,
    String label,
    String? Function(String) validate, {
    bool secret = false,
    TextInputType? keyboard,
    String? autofill,
    ValueChanged<String>? changed,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(
      key: ValueKey(label),
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        suffixIcon: secret
            ? IconButton(
                tooltip: obscure ? 'Show password' : 'Hide password',
                icon: Icon(
                  obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
                onPressed: () => setState(() => obscure = !obscure),
              )
            : null,
      ),
      enabled: !busy,
      obscureText: secret && obscure,
      keyboardType: keyboard,
      autocorrect: !secret,
      enableSuggestions: !secret,
      autofillHints: autofill == null ? null : [autofill],
      validator: (text) => validate(text ?? ''),
      onChanged: changed,
    ),
  );

  Widget pick(
    String label,
    List<db.Row> options,
    String? selected,
    ValueChanged<String?> changed,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$selected'),
      initialValue: options.any((row) => row['id'] == selected)
          ? selected
          : null,
      decoration: InputDecoration(labelText: label),
      isExpanded: true,
      items: [
        for (final row in options)
          DropdownMenuItem(
            value: db.value(row, 'id'),
            child: Text(db.value(row, 'name')),
          ),
      ],
      onChanged: busy || loading ? null : changed,
      validator: (value) =>
          value == null ? 'Choose a ${label.toLowerCase()}' : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final selecting = mode == AuthMode.student || mode == AuthMode.admin;
    final buildingPassword =
        mode == AuthMode.register || mode == AuthMode.recovery;
    final (heading, description, submitLabel) = switch (mode) {
      AuthMode.student => (
        'Welcome back',
        'Sign in with your college ID to check your attendance.',
        'Sign in',
      ),
      AuthMode.admin => (
        'Admin sign-in',
        'Use your admin email to manage classes, attendance and applications.',
        'Sign in',
      ),
      AuthMode.register => (
        'Request student access',
        'Enter your college details and email. An administrator will review your application.',
        'Submit application',
      ),
      AuthMode.studentForgot => (
        'Forgot password',
        'Enter your registered email to receive a password reset link.',
        'Send reset link',
      ),
      AuthMode.forgot => (
        'Reset admin password',
        'We’ll email you a secure recovery link.',
        'Send reset link',
      ),
      AuthMode.recovery => (
        'Choose a new password',
        'Enter at least 10 characters.',
        'Save password',
      ),
    };
    final card = Panel(
      padding: MediaQuery.sizeOf(context).width < 430 ? 20 : 30,
      child: Form(
        key: form,
        child: AutofillGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                heading,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 6),
              Text(description),
              const SizedBox(height: 18),
              if (selecting) ...[
                SegmentedButton<AuthMode>(
                  segments: const [
                    ButtonSegment(
                      value: AuthMode.student,
                      label: Text('Student'),
                      icon: Icon(Icons.school_outlined),
                    ),
                    ButtonSegment(
                      value: AuthMode.admin,
                      label: Text('Admin'),
                      icon: Icon(Icons.admin_panel_settings_outlined),
                    ),
                  ],
                  showSelectedIcon: false,
                  selected: {mode},
                  onSelectionChanged: busy
                      ? null
                      : (values) => select(values.first),
                ),
                const SizedBox(height: 20),
              ],
              if (mode == AuthMode.register)
                field(
                  name,
                  'Full name',
                  (text) => text.trim().length < 2 || text.trim().length > 120
                      ? 'Enter your full name'
                      : null,
                  autofill: AutofillHints.name,
                ),
              if (mode == AuthMode.student || mode == AuthMode.register)
                field(
                  enrollment,
                  'College ID',
                  (text) => idPattern.hasMatch(text.trim().toUpperCase())
                      ? null
                      : 'Enter a valid college ID',
                  autofill: AutofillHints.username,
                  changed: lookupPlacement,
                ),
              if (mode == AuthMode.admin ||
                  mode == AuthMode.forgot ||
                  mode == AuthMode.register ||
                  mode == AuthMode.studentForgot)
                field(
                  email,
                  mode == AuthMode.admin || mode == AuthMode.forgot
                      ? 'Admin email'
                      : 'Registered email',
                  (text) => emailPattern.hasMatch(text.trim())
                      ? null
                      : 'Enter a valid email',
                  keyboard: TextInputType.emailAddress,
                  autofill: AutofillHints.email,
                ),
              if (mode == AuthMode.student || mode == AuthMode.register)
                SizedBox(
                  height: 36,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: Text(
                      suggestion['branch'] == null
                          ? (mode == AuthMode.register
                                ? 'Choose a branch and lab group below.'
                                : 'Use the ID printed on your college card.')
                          : 'Suggested placement · ${db.value(suggestion, 'branch')}${suggestion['lab_group'] == null ? '' : ' · ${db.value(suggestion, 'lab_group')}'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              if (mode == AuthMode.register) ...[
                if (loading)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 14),
                    child: LinearProgressIndicator(),
                  ),
                if (!loading && (branches.isEmpty || groups.isEmpty))
                  TextButton(
                    onPressed: loadOptions,
                    child: const Text('Reload registration options'),
                  ),
                pick(
                  'Branch',
                  branches,
                  branch,
                  (value) => setState(() {
                    branch = value;
                    branchEdited = true;
                  }),
                ),
                pick(
                  'Lab group',
                  groups,
                  group,
                  (value) => setState(() {
                    group = value;
                    groupEdited = true;
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('Semester-$semesterNo'),
                    initialValue: semesterNo,
                    decoration: const InputDecoration(labelText: 'Semester'),
                    items: [
                      for (var n = 1; n <= 8; n++)
                        DropdownMenuItem(value: n, child: Text('Semester $n')),
                    ],
                    onChanged: busy
                        ? null
                        : (value) => setState(() => semesterNo = value ?? 1),
                  ),
                ),
              ],
              if (mode != AuthMode.forgot && mode != AuthMode.studentForgot)
                field(
                  password,
                  'Password',
                  (text) {
                    if (text.isEmpty) return 'Enter your password';
                    if (mode == AuthMode.register && text.length < 6) {
                      return 'Enter at least 6 characters';
                    }
                    if (mode == AuthMode.recovery && text.length < 10) {
                      return 'Enter at least 10 characters';
                    }
                    if (buildingPassword && utf8.encode(text).length > 72) {
                      return 'Choose a shorter password';
                    }
                    return null;
                  },
                  secret: true,
                  autofill: buildingPassword
                      ? AutofillHints.newPassword
                      : AutofillHints.password,
                ),
              if (buildingPassword)
                field(
                  confirmation,
                  'Confirm password',
                  (text) =>
                      text == password.text ? null : 'Passwords must match',
                  secret: true,
                ),
              if (needsLegalConsent) ...[
                LegalConsentCheckbox(
                  value: acceptedLegal,
                  showError: legalError,
                  onChanged: (checked) => setState(() {
                    acceptedLegal = checked;
                    if (checked) legalError = false;
                  }),
                  onOpenTerms: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const TermsConditionsPage(),
                    ),
                  ),
                  onOpenPrivacy: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrivacyPolicyPage(),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Semantics(
                    liveRegion: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: success
                            ? colors.primaryContainer
                            : colors.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          message!,
                          style: TextStyle(
                            color: success
                                ? colors.onPrimaryContainer
                                : colors.onErrorContainer,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              FilledButton(
                onPressed: busy || loading || waitSeconds > 0 ? null : submit,
                child: Text(
                  busy
                      ? 'Please wait…'
                      : waitSeconds > 0
                      ? 'Resend paused · ${waitSeconds}s'
                      : submitLabel,
                ),
              ),
              if (mode == AuthMode.student)
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: busy ? null : () => select(AuthMode.register),
                      child: const Text('Create account'),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => select(AuthMode.studentForgot),
                      child: const Text('Forgot password?'),
                    ),
                  ],
                )
              else if (mode == AuthMode.admin)
                TextButton(
                  onPressed: busy ? null : () => select(AuthMode.forgot),
                  child: const Text('Forgot password?'),
                )
              else if (mode == AuthMode.recovery)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => widget.repo.client.auth.signOut(
                          scope: SignOutScope.local,
                        ),
                  child: const Text('Cancel reset'),
                )
              else
                TextButton(
                  onPressed: busy
                      ? null
                      : () => select(
                          mode == AuthMode.forgot
                              ? AuthMode.admin
                              : AuthMode.student,
                        ),
                  child: const Text('Back to sign in'),
                ),
            ],
          ),
        ),
      ),
    );
    return Scaffold(
      backgroundColor: obsidian,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 860;
            final signIn = SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: wide ? 40 : 16,
                vertical: 16,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: MotionEntrance(child: card),
                ),
              ),
            );
            return wide
                ? Row(
                    children: [
                      const Flexible(
                        flex: 5,
                        child: _SignInMasthead(wide: true),
                      ),
                      Expanded(
                        flex: 6,
                        child: ColoredBox(
                          color: Theme.of(context).scaffoldBackgroundColor,
                          child: Center(child: signIn),
                        ),
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _SignInMasthead(wide: false),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: Theme.of(context).scaffoldBackgroundColor,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(30),
                            ),
                          ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: (constraints.maxHeight - 124).clamp(
                                0.0,
                                double.infinity,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    18,
                                    16,
                                    26,
                                  ),
                                  child: MotionEntrance(child: card),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
          },
        ),
      ),
    );
  }
}

class _SignInMasthead extends StatelessWidget {
  const _SignInMasthead({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final brand = const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AttendXLogoMark(size: 38),
        SizedBox(width: 10),
        Text(
          'AttendX',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 23,
            letterSpacing: -.8,
          ),
        ),
      ],
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [obsidian, Color(0xff0a2558)],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(wide ? 39 : 22),
        child: wide
            ? Align(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 490),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      brand,
                      const SizedBox(
                        width: double.infinity,
                        height: 272,
                        child: OrbitArtwork(),
                      ),
                      const Text(
                        'Attendance, classes\nand exams',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 43,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: FittedBox(fit: BoxFit.scaleDown, child: brand),
                  ),
                  const SizedBox(width: 92, height: 80, child: OrbitArtwork()),
                ],
              ),
      ),
    );
  }
}

bool isResetLimit(AuthException error) =>
    error.statusCode == '429' ||
    error.code == 'over_email_send_rate_limit' ||
    error.code == 'over_request_rate_limit' ||
    error.message.toLowerCase().contains('rate limit');
