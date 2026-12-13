import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart';
// Keep the SDK Material import compatible with the Flutter plugins used here.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin/admin.dart';
import 'admin/admin_profile.dart';
import 'admin/review_queue.dart';
import 'admin/admin_mfa.dart';
import 'core/auth.dart';
import 'core/admin_recovery_link.dart';
import 'core/recovery_location.dart';
import 'core/app_updates.dart';
import 'core/data.dart' as db;
import 'core/design.dart';
import 'core/legal_support.dart';
import 'core/offline_cache.dart';
import 'core/session_storage.dart';
import 'core/student_password.dart';
import 'core/workspace_back.dart';
import 'student/student.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Bootstrap());
}

class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  static const url = String.fromEnvironment('SUPABASE_URL');
  static const _publishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );
  static const _anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static String get key =>
      _publishableKey.isNotEmpty ? _publishableKey : _anonKey;

  final recoveryHash = takeRecoveryHash();
  late Future<(db.AttendxRepository, SharedPreferences)> startup = prepare();

  Future<(db.AttendxRepository, SharedPreferences)> prepare() async {
    db.CollegeClock.initialize();
    final secure =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final supabase = await Supabase.initialize(
      url: url,
      publishableKey: key,
      authOptions: FlutterAuthClientOptions(
        localStorage: secure ? const SecureSessionStorage() : null,
        pkceAsyncStorage: secure ? const SecureVerifierStorage() : null,
      ),
    );
    final store = await SharedPreferences.getInstance();
    return (db.AttendxRepository(supabase.client), store);
  }

  @override
  Widget build(BuildContext context) {
    final configured = url.isNotEmpty && key.isNotEmpty;
    return FutureBuilder(
      future: configured ? startup : null,
      builder: (context, snapshot) {
        if (snapshot.data case (final repo, final store)) {
          return AttendX(repo, store, recoveryHash: recoveryHash);
        }
        return MaterialApp(
          title: 'AttendX',
          debugShowCheckedModeBanner: false,
          theme: attendxTheme(),
          home: Scaffold(
            body: configured && !snapshot.hasError
                ? const AttendxLoading(LoadingScene.startup)
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const BrandMark(),
                            const SizedBox(height: 18),
                            Text(
                              configured
                                  ? 'AttendX couldn’t start. Try opening it again.'
                                  : 'AttendX needs a Supabase URL and publishable key. See the setup guide.',
                              textAlign: TextAlign.center,
                            ),
                            if (configured)
                              TextButton(
                                onPressed: () => setState(() {
                                  startup = prepare();
                                }),
                                child: const Text('Try again'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class AttendX extends StatefulWidget {
  const AttendX(this.repo, this.store, {this.recoveryHash, super.key});
  final String? recoveryHash;
  final db.AttendxRepository repo;
  final SharedPreferences store;
  @override
  State<AttendX> createState() => _AttendXState();
}

class _AttendXState extends State<AttendX> {
  bool recovery = false;
  bool openAdmin = false;
  bool passwordWasReset = false;
  late String? recoveryHash = widget.recoveryHash;

  Future<void> finishRecovery() async {
    try {
      await widget.repo.client.auth.signOut(scope: SignOutScope.global);
    } catch (_) {
      await widget.repo.client.auth.signOut(scope: SignOutScope.local);
    }
    if (mounted) {
      setState(() {
        recovery = false;
        openAdmin = true;
        passwordWasReset = true;
      });
    }
  }

  late final StreamSubscription<AuthState> auth;
  late String? user = widget.repo.client.auth.currentUser?.id;
  @override
  void initState() {
    super.initState();
    auth = widget.repo.client.auth.onAuthStateChange.listen((event) {
      if (!mounted) return;
      setState(() {
        user = event.session?.user.id;
        if (event.event == AuthChangeEvent.signedIn) passwordWasReset = false;
        if (event.event == AuthChangeEvent.passwordRecovery) recovery = true;
        if (event.event == AuthChangeEvent.signedOut) recovery = false;
      });
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    unawaited(auth.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'AttendX',
    debugShowCheckedModeBanner: false,
    theme: attendxTheme(),
    home: AppUpdateHost(
      child: recoveryHash != null
          ? AdminRecoveryLink(
              auth: widget.repo.client.auth,
              tokenHash: recoveryHash!,
              onClose: () => setState(() {
                recoveryHash = null;
                openAdmin = true;
              }),
            )
          : recovery && adminVerificationNeeded(widget.repo.client.auth)
          ? Scaffold(
              body: AdminMfaPrompt(
                auth: widget.repo.client.auth,
                onVerified: () => setState(() {}),
              ),
            )
          : recovery
          ? AuthPage(
              widget.repo,
              key: const ValueKey('recovery'),
              recovery: true,
              onRecovered: finishRecovery,
            )
          : user == null
          ? AuthPage(
              widget.repo,
              key: ValueKey(('sign-in', openAdmin, passwordWasReset)),
              openAdmin: openAdmin,
              passwordWasReset: passwordWasReset,
            )
          : widget
                    .repo
                    .client
                    .auth
                    .currentUser
                    ?.appMetadata['attendx_temporary_password'] ==
                true
          ? Scaffold(
              body: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 450),
                      child: Panel(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const BrandMark(),
                            const SizedBox(height: 20),
                            const PageTitle('Change temporary password'),
                            const SizedBox(height: 12),
                            StudentPasswordForm(
                              widget.repo,
                              temporary: true,
                              onChanged: () => widget.repo.client.auth.signOut(
                                scope: SignOutScope.local,
                              ),
                            ),
                            TextButton(
                              onPressed: () => widget.repo.client.auth.signOut(
                                scope: SignOutScope.local,
                              ),
                              child: const Text('Sign out'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : Workspace(
              widget.repo,
              key: ValueKey(user),
            ),
    ),
  );
}

class Destination {
  const Destination(this.label, this.icon);
  final String label;
  final IconData icon;
}

class Workspace extends StatefulWidget {
  const Workspace(this.repo, {super.key});
  final db.AttendxRepository repo;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

typedef _WorkspaceLocation = ({
  int page,
  bool pending,
  db.Row? semester,
  ReviewSection? support,
});

class _WorkspaceState extends State<Workspace> with WidgetsBindingObserver {
  late Future<(db.Row?, db.Row)> state = load();
  late final RealtimeChannel profileUpdates;
  RealtimeChannel? inboxUpdates;
  int selected = 0;
  int studentSemesterNo = 1;
  bool bootOffline = false;
  final List<_WorkspaceLocation> backStack = [];
  final menuSearch = TextEditingController();
  String menuQuery = '';
  bool pendingOnly = false, adminSession = false;
  Timer? approvalTimer, academicTimer, recapExpiry;
  db.Row? adminSemester, studentSemester;
  List<db.Row> studentTerms = const [];
  DateTime? recapUntil;
  bool get recapAvailable => recapUntil?.isAfter(DateTime.now()) ?? false;
  ReviewQueue reviewQueue = const ReviewQueue();
  ReviewSection? supportSection;
  bool queueAvailable = false;
  final queueRevision = ValueNotifier(0);
  int queueRequest = 0;
  int get bellCount => reviewQueue.total;
  bool get requiresMfa => adminVerificationNeeded(widget.repo.client.auth);
  static const student = [
    Destination('Overview', Icons.space_dashboard_outlined),
    Destination('Timetable', Icons.view_week_outlined),
    Destination('Subjects & labs', Icons.school_outlined),
    Destination('History & calendar', Icons.calendar_month_outlined),
    Destination('Reports', Icons.query_stats_outlined),
    Destination('Notices', Icons.notifications_none),
    Destination('Profile', Icons.person_outline),
    Destination('Exams', Icons.assignment_outlined),
    Destination('Semester recap', Icons.auto_awesome_outlined),
    Destination('Privacy Policy', Icons.privacy_tip_outlined),
    Destination('Terms & Conditions', Icons.gavel_outlined),
    Destination('Delete Account', Icons.delete_forever_outlined),
  ];

  Future<(db.Row?, db.Row)> load() async {
    final uid = widget.repo.client.auth.currentUser?.id ?? '';
    studentSemesterNo = (await OfflineCache.getSelectedSemester(uid)).clamp(1, 8);
    late final db.Row? profile;
    late final db.Row settings;
    try {
      profile = await widget.repo.profile();
      settings = await widget.repo.settings();
      bootOffline = false;
      final profSem = profile?['semester_no'];
      if (profSem is int && profSem >= 1 && profSem <= 8) {
        studentSemesterNo = profSem;
        await OfflineCache.setSelectedSemester(uid, profSem);
      }
      await OfflineCache.saveBoot(uid, profile, settings);
    } catch (error) {
      if (db.isOfflineError(error)) {
        final cached = await OfflineCache.loadBoot(uid);
        if (cached != null) {
          bootOffline = true;
          return cached;
        }
      }
      rethrow;
    }
    if (mounted) {
      final needsQueue =
          profile?['role'] == 'super_admin' &&
          profile?['status'] == 'approved' &&
          !requiresMfa;
      if (needsQueue && !adminSession) {
        adminSession = true;
        inboxUpdates = widget.repo.client
            .channel('attendx-admin-inbox')
            .onPostgresChanges(
              event: PostgresChangeEvent.update,
              schema: 'public',
              table: 'admin_inbox_signal',
              callback: (_) => unawaited(refreshApprovals()),
            )
            .subscribe();
        unawaited(refreshApprovals());
        approvalTimer = Timer.periodic(
          const Duration(seconds: 20),
          (_) => unawaited(refreshApprovals()),
        );
      } else if (!needsQueue && adminSession) {
        adminSession = false;
        approvalTimer?.cancel();
        if (inboxUpdates case final channel?) {
          unawaited(widget.repo.client.removeChannel(channel));
          inboxUpdates = null;
        }
        reviewQueue = const ReviewQueue();
        queueAvailable = false;
      }
    }
    if (profile?['role'] == 'student' && profile?['status'] == 'approved') {
      await refreshAcademic(settings);
      academicTimer ??= Timer.periodic(
        const Duration(minutes: 15),
        (_) => unawaited(refreshAcademic(settings)),
      );
    }
    return (profile, settings);
  }

  Future<void> refreshAcademic(db.Row settings) async {
    try {
      final data = await Future.wait([
        widget.repo.list('semesters', order: 'starts_on', descending: true),
        widget.repo.list(
          'semester_recaps',
          select: 'semester_id,semesters(closed_at)',
        ),
      ]);
      if (!mounted) return;
      final today = db.dayKey(
        db.CollegeClock(db.value(settings, 'timezone')).now(),
      );
      final terms = data[0]
          .where((row) => db.value(row, 'starts_on').compareTo(today) <= 0)
          .toList();
      final deadline =
          data[1]
              .map(
                (row) => DateTime.tryParse(
                  ((row['semesters'] as Map?)?['closed_at'] ?? '').toString(),
                )?.add(const Duration(days: 7)),
              )
              .whereType<DateTime>()
              .where((date) => date.isAfter(DateTime.now()))
              .toList()
            ..sort();
      setState(() {
        studentTerms = terms;
        studentSemester =
            terms
                .where((row) => row['id'] == studentSemester?['id'])
                .firstOrNull ??
            terms.firstOrNull;
        recapUntil = deadline.lastOrNull;
        if (!recapAvailable && selected == 8) selected = 0;
      });
      recapExpiry?.cancel();
      if (deadline.isNotEmpty) {
        recapExpiry = Timer(
          deadline.first.difference(DateTime.now()) +
              const Duration(milliseconds: 250),
          () {
            if (mounted) {
              setState(() {});
              unawaited(refreshAcademic(settings));
            }
          },
        );
      }
    } catch (_) {
      // The attendance dashboard remains available if the semester metadata cannot load.
    }
  }

  void reload() {
    if (!mounted) return;
    final next = load();
    setState(() {
      state = next;
    });
  }

  Future<void> refreshApprovals() async {
    if (!adminSession || !mounted) return;
    final request = ++queueRequest;
    try {
      final queue = db.record(await widget.repo.call('admin_approval_queue'));
      if (mounted && adminSession && request == queueRequest) {
        setState(() {
          reviewQueue = ReviewQueue(queue);
          queueAvailable = true;
        });
        queueRevision.value++;
      }
    } catch (_) {
      if (mounted && adminSession && request == queueRequest) {
        setState(() => queueAvailable = false);
        queueRevision.value++;
      }
    }
  }

  void openPage(
    int page, {
    db.Row? term,
    bool pending = false,
    ReviewSection? support,
  }) {
    if (!mounted ||
        (selected == page &&
            pendingOnly == pending &&
            supportSection == support &&
            adminSemester?['id'] == term?['id'])) {
      return;
    }
    setState(() {
      backStack.add((
        page: selected,
        pending: pendingOnly,
        semester: adminSemester,
        support: supportSection,
      ));
      selected = page;
      pendingOnly = pending;
      supportSection = support;
      adminSemester = term;
    });
  }

  void goBack() {
    if (backStack.isEmpty) return;
    setState(() {
      final previous = backStack.removeLast();
      selected = previous.page == 8 && !recapAvailable && !adminSession
          ? 0
          : previous.page;
      pendingOnly = previous.pending;
      supportSection = previous.support;
      adminSemester = previous.semester;
    });
  }

  void openApprovals() => openPage(1, pending: true);
  void openAdminPage(int destination) =>
      openPage(destination, term: adminSemester);

  Future<void> openSecurity() async {
    await showAdminSecurity(context, widget.repo.client.auth);
    if (mounted) reload();
  }

  void openReview(ReviewSection section) {
    if (section == ReviewSection.registrations) {
      openApprovals();
    } else {
      openPage(19, support: section);
    }
  }

  Future<void> showApprovals() async {
    unawaited(refreshApprovals());
    final chosen = await showDialog<ReviewSection>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Review inbox'),
        content: SizedBox(
          width: 430,
          child: ValueListenableBuilder(
            valueListenable: queueRevision,
            builder: (context, _, _) => ReviewLinks(
              queue: reviewQueue,
              available: queueAvailable,
              open: (section) => Navigator.pop(context, section),
            ),
          ),
        ),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
    if (chosen != null && mounted) openReview(chosen);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refreshApprovals());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final id = widget.repo.client.auth.currentUser!.id;
    profileUpdates = widget.repo.client
        .channel('profile-$id')
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'profiles',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'id',
            value: id,
          ),
          callback: (_) {
            if (mounted) reload();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'student_id',
            value: id,
          ),
          callback: (change) {
            if (mounted &&
                adminSession &&
                change.newRecord['category'] == 'approval_request') {
              unawaited(refreshApprovals());
              toast(context, 'New student request. Tap the bell to review.');
            }
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    queueRevision.dispose();
    approvalTimer?.cancel();
    if (inboxUpdates case final channel?) {
      unawaited(widget.repo.client.removeChannel(channel));
    }
    academicTimer?.cancel();
    recapExpiry?.cancel();
    menuSearch.dispose();
    unawaited(widget.repo.client.removeChannel(profileUpdates));
    super.dispose();
  }

  Future<void> signOut() async {
    await OfflineCache.clearUser(widget.repo.client.auth.currentUser?.id);
    await widget.repo.client.auth.signOut();
  }

  @override
  Widget build(BuildContext context) => AsyncContent(
    future: state,
    retry: reload,
    loadingScene: LoadingScene.workspace,
    builder: (data) {
      final (profile, settings) = data;
      final admin =
          profile?['role'] == 'super_admin' && profile?['status'] == 'approved';
      if (admin && requiresMfa) {
        return Scaffold(
          body: AdminMfaPrompt(
            auth: widget.repo.client.auth,
            onVerified: reload,
          ),
        );
      }
      final archived = profile?['maintenance_archived'] == true;
      final approved = profile?['status'] == 'approved';
      final destinations = admin
          ? [
              for (final item in adminDestinations)
                Destination(item.label, item.icon),
            ]
          : student;
      final index = approved && (admin || selected != 8 || recapAvailable)
          ? selected.clamp(0, destinations.length - 1)
          : 0;
      final body = !approved
          ? PageBody(
              children: [
                const PageTitle('Registration status'),
                EmptyMessage(
                  profile == null
                      ? 'This sign-in has no AttendX profile. Contact the administrator.'
                      : archived
                      ? 'This account has been deactivated and anonymized.'
                      : profile['status'] == 'rejected'
                      ? 'Your registration was declined. Review your inbox or contact the administrator.'
                      : 'Your registration is awaiting approval.',
                ),
                if (profile != null)
                  SizedBox(height: 440, child: InboxPage(widget.repo)),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    OutlinedButton(
                      onPressed: reload,
                      child: const Text('Check status'),
                    ),
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PrivacyPolicyPage(),
                        ),
                      ),
                      child: const Text('Privacy Policy'),
                    ),
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TermsConditionsPage(),
                        ),
                      ),
                      child: const Text('Terms & Conditions'),
                    ),
                    if (profile != null && !archived)
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Theme.of(context).colorScheme.error,
                          foregroundColor: Theme.of(context).colorScheme.onError,
                        ),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => DeleteAccountPage(
                              repo: widget.repo,
                              profile: profile,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.delete_forever_outlined),
                        label: const Text('Request Account Deletion'),
                      ),
                  ],
                ),
              ],
            )
          : admin && index == 24
          ? AdminProfilePage(
              key: const ValueKey('admin-profile'),
              repo: widget.repo,
              profile: profile!,
              onNameSaved: reload,
            )
          : admin
          ? AdminPage(
              key: ValueKey(
                'admin-$index-$pendingOnly-$supportSection-${adminSemester?['id']}',
              ),
              repo: widget.repo,
              index: index,
              settings: settings,
              onSettings: reload,
              onQueueChanged: refreshApprovals,
              reviewQueue: reviewQueue,
              queueAvailable: queueAvailable,
              supportSection: supportSection,
              openReview: openReview,
              openProfile: () => openPage(24),
              openWeekly: () => openAdminPage(18),
              openWeeklyCombined: () => openAdminPage(21),
              openExams: () => openAdminPage(22),
              openSemesters: () => openAdminPage(23),
              pendingOnly: pendingOnly,
              semester: adminSemester,
              openSemester: (term, page) => openPage(page, term: term),
            )
          : index == 9
          ? PrivacyPolicyPage(
              key: const ValueKey('student-privacy'),
              embedded: true,
              onOpenTerms: () => openPage(10),
              onOpenDeleteAccount: () => openPage(11),
            )
          : index == 10
          ? TermsConditionsPage(
              key: const ValueKey('student-terms'),
              embedded: true,
              onOpenPrivacy: () => openPage(9),
            )
          : index == 11
          ? DeleteAccountPage(
              key: const ValueKey('student-delete'),
              repo: widget.repo,
              profile: profile!,
              embedded: true,
            )
          : StudentPage(
              key: ValueKey(
                'student-$index-$studentSemesterNo-$bootOffline-${studentSemester?['id']}',
              ),
              repo: widget.repo,
              index: index,
              profile: profile!,
              settings: settings,
              open: openPage,
              semesters: studentTerms,
              semester: studentSemester,
              semesterNo: studentSemesterNo,
              bootOffline: bootOffline,
              showRecap: recapAvailable,
              onSemester: (term) => setState(() => studentSemester = term),
              onSemesterNo: (nextNo) {
                unawaited(
                  OfflineCache.setSelectedSemester(
                    widget.repo.client.auth.currentUser?.id ?? '',
                    nextNo,
                  ),
                );
                setState(() => studentSemesterNo = nextNo);
              },
            );
      return LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 920;
          final tabs = admin ? const [0, 1, 18] : const [0, 1, 2];
          final tab = tabs.indexOf(index);
          int sectionPending(int i) {
            if (!admin) return 0;
            return switch (i) {
              1 => reviewQueue.registrations,
              19 => reviewQueue.support,
              _ => 0,
            };
          }

          List<Widget> buildMenuLinks(bool sheet) {
            Widget menuItem(int i) => ListTile(
              dense: true,
              selected: i == index,
              selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
              selectedColor: Theme.of(context).colorScheme.onPrimaryContainer,
              iconColor: Theme.of(context).colorScheme.primary,
              contentPadding: const EdgeInsets.symmetric(horizontal: 11),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
              ),
              leading: Icon(destinations[i].icon, size: 20),
              title: Text(destinations[i].label),
              trailing: sectionPending(i) > 0
                  ? Badge(
                      label: Text(
                        sectionPending(i) > 99 ? '99+' : '${sectionPending(i)}',
                      ),
                    )
                  : null,
              onTap: () {
                if (sheet) Navigator.pop(context);
                menuSearch.clear();
                if (menuQuery.isNotEmpty) setState(() => menuQuery = '');
                openPage(i);
              },
            );
            const groups = {
              'Workspace': [0, 1, 19, 2, 3, 4],
              'Academic planning': [23, 5, 6, 7, 18, 8, 21, 22, 10],
              'Attendance & notices': [9, 11, 13, 14, 15],
              'Administration': [24, 16, 17, 20],
            };
            bool isVisible(int i) =>
                admin ? i != 12 : (i != 8 || recapAvailable);
            bool matches(int i) =>
                isVisible(i) &&
                destinations[i].label.toLowerCase().contains(menuQuery);
            final checkUpdates = AppUpdateHost.checkFrom(context);
            return [
              if (menuQuery.isNotEmpty &&
                  !List.generate(destinations.length, (i) => i).any(matches) &&
                  !(admin && 'admin security'.contains(menuQuery)))
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('No menu items match your search.'),
                ),
              if (checkUpdates != null && menuQuery.isEmpty)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.system_update_outlined),
                  title: const Text('Check for app updates'),
                  onTap: () {
                    if (sheet) Navigator.pop(context);
                    checkUpdates();
                  },
                ),
              if (admin) ...[
                if (menuQuery.isEmpty || 'admin security'.contains(menuQuery))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.shield_outlined),
                    title: const Text('Admin security'),
                    onTap: () {
                      if (sheet) Navigator.pop(context);
                      openSecurity();
                    },
                  ),
                for (final section in groups.entries)
                  if (section.value.any(matches)) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 8, 4),
                      child: Text(
                        section.key,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    for (final i in section.value.where(matches)) menuItem(i),
                  ],
              ] else
                for (var i = 0; i < destinations.length; i++)
                  if (matches(i)) menuItem(i),
            ];
          }

          Widget buildMenuFilter([VoidCallback? refreshModal]) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 5),
            child: TextField(
              controller: menuSearch,
              onChanged: (value) {
                setState(() => menuQuery = value.trim().toLowerCase());
                refreshModal?.call();
              },
              decoration: InputDecoration(
                labelText: 'Search menu',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: menuQuery.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        onPressed: () {
                          menuSearch.clear();
                          setState(() => menuQuery = '');
                          refreshModal?.call();
                        },
                        icon: const Icon(Icons.close),
                      ),
              ),
            ),
          );

          Future<void> openMoreSheet() async {
            if (admin) unawaited(refreshApprovals());
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              showDragHandle: true,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              builder: (sheetContext) => StatefulBuilder(
                builder: (sheetContext, setSheetState) => DraggableScrollableSheet(
                  expand: false,
                  initialChildSize: 0.72,
                  minChildSize: 0.45,
                  maxChildSize: 0.92,
                  builder: (_, scrollController) => ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: [
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                        child: BrandMark(),
                      ),
                      buildMenuFilter(() => setSheetState(() {})),
                      ...buildMenuLinks(true),
                    ],
                  ),
                ),
              ),
            );
          }

          final colors = Theme.of(context).colorScheme;
          return WorkspaceBackScope(
            atHome: index == 0,
            hasHistory: backStack.isNotEmpty,
            drawerOpen: () => false,
            onBack: goBack,
            child: Scaffold(
              extendBody: !wide && approved,
              appBar: AppBar(
                leading: backStack.isNotEmpty
                    ? BackButton(onPressed: goBack)
                    : null,
                title: wide
                    ? Text(
                        approved ? destinations[index].label : 'Registration',
                      )
                    : const FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: BrandMark(),
                      ),
                actions: [
                  if (admin)
                    IconButton(
                      tooltip: bellCount == 0
                          ? 'Student applications'
                          : 'Student applications ($bellCount pending)',
                      onPressed: showApprovals,
                      icon: Badge(
                        isLabelVisible: bellCount > 0,
                        label: Text(bellCount > 99 ? '99+' : '$bellCount'),
                        child: const Icon(Icons.notifications_outlined),
                      ),
                    ),
                  if (admin && wide)
                    IconButton(
                      tooltip: 'Admin security',
                      icon: const Icon(Icons.shield_outlined),
                      onPressed: openSecurity,
                    ),
                  IconButton(
                    tooltip: 'Sign out',
                    onPressed: signOut,
                    icon: const Icon(Icons.logout),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              body: Row(
                children: [
                  if (wide && approved)
                    Container(
                      width: 252,
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerLow,
                        border: Border(
                          right: BorderSide(
                            color: colors.outlineVariant.withValues(alpha: .75),
                            width: 0.7,
                          ),
                        ),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ListView(
                          padding: const EdgeInsets.all(12),
                          children: [
                            const Padding(
                              padding: EdgeInsets.fromLTRB(8, 5, 0, 19),
                              child: BrandMark(),
                            ),
                            buildMenuFilter(),
                            ...buildMenuLinks(false),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: motion(context, 285),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInQuad,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          for (final page in previous)
                            ExcludeFocus(
                              child: IgnorePointer(
                                child: ExcludeSemantics(child: page),
                              ),
                            ),
                          ?current,
                        ],
                      ),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween(
                            begin: const Offset(0, .027),
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      ),
                      child: body,
                    ),
                  ),
                ],
              ),
              bottomNavigationBar: !wide && approved
                  ? SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: .10),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(28),
                            child: BackdropFilter(
                              filter: ImageFilter.blur(
                                sigmaX: 20,
                                sigmaY: 20,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: colors.surface.withValues(alpha: .88),
                                  borderRadius: BorderRadius.circular(28),
                                  border: Border.all(
                                    color: colors.outlineVariant.withValues(
                                      alpha: .70,
                                    ),
                                    width: 0.8,
                                  ),
                                ),
                                child: NavigationBar(
                                  selectedIndex: tab < 0 ? 3 : tab,
                                  height: 66,
                                  backgroundColor: Colors.transparent,
                                  elevation: 0,
                                  animationDuration: motion(context, 220),
                                  onDestinationSelected: (slot) {
                                    if (slot == 3) {
                                      unawaited(openMoreSheet());
                                    } else {
                                      openPage(tabs[slot]);
                                    }
                                  },
                                  destinations: [
                                    const NavigationDestination(
                                      icon: Icon(
                                        Icons.space_dashboard_outlined,
                                      ),
                                      selectedIcon: Icon(
                                        Icons.space_dashboard_rounded,
                                      ),
                                      label: 'Overview',
                                    ),
                                    NavigationDestination(
                                      icon: Icon(
                                        admin
                                            ? Icons.people_outline
                                            : Icons.view_week_outlined,
                                      ),
                                      selectedIcon: Icon(
                                        admin
                                            ? Icons.people_rounded
                                            : Icons.view_week_rounded,
                                      ),
                                      label: admin ? 'Students' : 'Timetable',
                                    ),
                                    NavigationDestination(
                                      icon: Icon(
                                        admin
                                            ? Icons.view_week_outlined
                                            : Icons.school_outlined,
                                      ),
                                      selectedIcon: Icon(
                                        admin
                                            ? Icons.view_week_rounded
                                            : Icons.school_rounded,
                                      ),
                                      label: admin ? 'Timetable' : 'Subjects',
                                    ),
                                    NavigationDestination(
                                      icon: Badge(
                                        isLabelVisible: admin && bellCount > 0,
                                        child: const Icon(
                                          Icons.grid_view_rounded,
                                        ),
                                      ),
                                      label: 'More',
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
            ),
          );
        },
      );
    },
  );
}
