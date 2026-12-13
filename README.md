# AttendX

**AttendX** (`2.10.0+21`) is a full-stack college attendance and academic scheduling platform built with **Flutter**, **Supabase (PostgreSQL, Row-Level Security, Realtime, Edge Functions)**, and **Firebase Cloud Messaging**.

It separates **Student** and **Super Admin** workflows behind database-enforced zero-trust security, supports multi-branch combined classes and weighted lab policies, and ships across **Android** (`com.attendx.app`), **iOS**, and **Web**.

---

## Architecture

```mermaid
flowchart LR
  Client["Flutter App<br/>(Android / iOS / Web)"] -->|Auth & RPCs / RLS| Supa["Supabase PostgreSQL<br/>25 Migrations + pg_cron"]
  Client -->|Student Login / Recovery| StudentFn["Edge Function<br/>student-access"]
  Supa -->|Queued Deliveries| PushFn["Edge Function<br/>push-dispatch"]
  PushFn -->|HTTP v1| FCM["Firebase Cloud Messaging"]
  FCM -->|Push Alerts| Client
```

---

## Key Capabilities

### Student Experience
- **Live Timetable & Self-Marking:** Daily and weekly schedules scoped by branch, lab group, combined classes, cancellations, holidays, and exam pauses, with all-day self-marking on the class date locked after admin corrections, holidays, cancellations, or exam pauses.
- **Exact Attendance & Lab Policy Math (`app/lib/core/attendance_math.dart`):** Basis-point (`1`–`10000` bps) threshold calculations (`AttendanceCount`) supporting `by_session`, `equal_components`, and `weighted_components` lab policies, exact safe-miss counts, recovery class requirements, and next-class projections.
- **Semester Recap & Exam Planner:** Term-level summaries, visual slide recaps, and exam schedules (`exam_periods`, `exam_papers`).
- **Correction Requests & Inbox:** Request past-date attendance corrections for admin review and track push/in-app notifications.
- **Portable Reports:** Export personal attendance records to **CSV** (with formula-injection neutralization) and **PDF** using bundled `Inter` and `NotoSans` typography.

### Super Admin Governance
- **Admin Security & MFA:** TOTP multi-factor enrollment/challenge (`admin_mfa.dart`), short-lived current-password verification without clobbering active sessions (`password_guard.dart`), and deep-link password recovery (`admin_recovery_link.dart`).
- **Flexible Academic Modeling:** Dynamic branches, lab groups, M:N branch–lab mappings, theory/lab/hybrid subjects, weighted lab components, and combined multi-branch lectures.
- **Timetable & Week-Change Engine:** Recurring weekly schedule generation (`attendx.maintain_weekly_schedule()`), conflict-checked session authoring, draft/publish/undo week changes (`change_week.dart`, `week_plan.dart`), and partial branch/group cancellations or holidays.
- **Review Inbox & Auditability:** Approval queue for student registrations, correction request resolution, immutable `admin_audit_logs`, and full section JSON backup/restore (`maintenance.dart`).

---

## Security & Release Hardening

- **Zero-Trust PostgreSQL & RLS:** All domain writes flow through `SECURITY DEFINER` RPCs enforcing role checks, approval status, marking windows, and semester locks; tables are protected by strict RLS policies.
- **Client Token Isolation:** Native mobile sessions and PKCE verifiers are stored in encrypted platform storage (`flutter_secure_storage`).
- **R8 Shrunk & Signed Releases:** Android release builds enable `isMinifyEnabled = true` and `isShrinkResources = true` with explicit ProGuard rules (`app/android/app/proguard-rules.pro`) and external upload keystore signing (`app/android/key.properties`, git-ignored).
- **Verified Sideload Updates:** Optional self-hosted APK updates (`AppUpdates.kt`) require an explicit HTTPS `attendx.update_base_url` manifest configuration and verify payload size, SHA-256 digest, package ID, version monotonicity, and signing certificate equality before opening the installer. When unconfigured, no external update requests are made.
- **Zero Committed Secrets:** `app/config/env.json`, `app/android/key.properties`, `app/android/app/google-services.json`, `app/ios/Runner/GoogleService-Info.plist`, `app/lib/firebase_options.dart`, keystores (`*.jks`, `*.keystore`), service account JSONs, and local CLI caches remain excluded from Git.

---

## Repository Layout

```text
attendx/
├── .github/workflows/
│   ├── ci.yml                     # Flutter analyze/test/web, PGlite SQL & Edge CI
│   └── supabase_keepalive.yml     # Periodic REST ping against Supabase
├── app/
│   ├── android/                   # Gradle Kotlin DSL, play/sideload flavors, R8 rules
│   ├── assets/fonts/              # Bundled Inter & NotoSans fonts + OFL licenses
│   ├── config/env.example.json    # Client runtime environment template
│   ├── integration_test/          # Live Supabase RLS & access integration tests
│   ├── ios/                       # Xcode project & deep-link configuration
│   ├── lib/
│   │   ├── admin/                 # Super Admin UI, MFA, planning, backups, reviews
│   │   ├── core/                  # Auth, repository, theme/design, math, exports, push
│   │   └── student/               # Student workspace, schedule logic, semester recap
│   ├── test/                      # Unit & widget test suite (13 test files)
│   └── web/                       # PWA manifest, headers, icons, bootstrap
├── scripts/
│   ├── bootstrap-admin.sql        # Dedicated super_admin profile bootstrap helper
│   ├── package_android_update.py  # Chunked sideload release packager (SHA-256)
│   ├── pg-test/                   # SQL test runner against PostgreSQL
│   ├── schedule-push.sql          # Vault-backed pg_cron job for push-dispatch
│   ├── schedule-weekly.sql        # Standalone weekly schedule cron script
│   └── student-access-test.mjs    # Deno/Node test harness for student-access
└── supabase/
    ├── config.toml                # Supabase CLI project settings & redirects
    ├── functions/
    │   ├── push-dispatch/         # Authorized FCM HTTP v1 notification worker
    │   └── student-access/        # Rate-limited college-ID registration/login edge API
    ├── migrations/                # 25 ordered PostgreSQL migrations
    ├── templates/                 # Admin recovery email template
    └── tests/                     # Database workflow, planning & week-change SQL tests
```

---

## Setup & Deployment

### Prerequisites
- **Flutter SDK** (`>=3.8.0` Dart SDK; verified on Flutter `3.50.3` / Dart `3.14.3`)
- **Java 17** & **Android SDK** (compile/target per Flutter template, `minSdk = 23`)
- **Supabase CLI** (`npx supabase`)

### 1. Client Environment (`app/config/env.json`)
Copy [`app/config/env.example.json`](app/config/env.example.json) to `app/config/env.json` (git-ignored):

```json
{
  "SUPABASE_URL": "https://YOUR_PROJECT_REF.supabase.co",
  "SUPABASE_ANON_KEY": "sb_publishable_REPLACE_ME",
  "AUTH_REDIRECT_URL": "",
  "FCM_ENABLED": "true"
}
```

- Both `SUPABASE_PUBLISHABLE_KEY` and `SUPABASE_ANON_KEY` are supported.
- When `AUTH_REDIRECT_URL` is omitted, recovery links default to `com.attendx.app://auth/callback` on mobile and `${Uri.base.origin}/` on web.
- Configure Firebase platform bindings (`google-services.json`, `lib/firebase_options.dart`) via `flutterfire configure` for FCM support.

### 2. Supabase Database & Edge Functions
Link your project, apply migrations, set Edge secrets, and deploy both Edge Functions:

```powershell
npx supabase link --project-ref <PROJECT_REF>
npx supabase db push --remote --yes

npx supabase secrets set PUSH_DISPATCH_SECRET="<32+-byte-hex>" FCM_SERVICE_ACCOUNT_JSON='<service-account-json>' --yes
npx supabase functions deploy student-access --no-verify-jwt --use-api --yes
npx supabase functions deploy push-dispatch --no-verify-jwt --use-api --yes
```

- Bootstrap the initial Super Admin account after creating a verified email/password user (without student metadata) using [`scripts/bootstrap-admin.sql`](scripts/bootstrap-admin.sql).
- Enable scheduled FCM delivery in SQL Editor after storing `attendx_project_url` and `attendx_push_dispatch_secret` in Supabase Vault using [`scripts/schedule-push.sql`](scripts/schedule-push.sql).

---

## Verification & Release Builds

### Static Analysis & Tests
```powershell
cd app
flutter pub get
flutter analyze
flutter test
```

### Android Sideload Release APK
Provide signing credentials in git-ignored `app/android/key.properties` (see [`app/android/key.properties.example`](app/android/key.properties.example)):

```powershell
cd app
flutter build apk --release --flavor sideload --dart-define-from-file=config/env.json
```

Install onto a USB-debugging Android device:
```powershell
adb install -r "app/build/app/outputs/flutter-apk/app-sideload-release.apk"
```

*(Optional self-hosted update endpoint: set `UPDATE_BASE_URL=https://your-updates-host.example` or `-Pattendx.updateBaseUrl=...` during the sideload build, and package chunked releases with [`scripts/package_android_update.py`](scripts/package_android_update.py).)*

### Google Play App Bundle
```powershell
cd app
flutter build appbundle --release --flavor play --dart-define=GOOGLE_PLAY_BUILD=true --dart-define-from-file=config/env.json
```

### Flutter Web & iOS
```powershell
cd app
flutter build web --release --dart-define-from-file=config/env.json
```
- **iOS:** Requires macOS with Xcode, Apple Developer signing for `com.attendx.app`, APNs credentials configured in Firebase, and `flutter build ipa --release --dart-define-from-file=config/env.json`.
