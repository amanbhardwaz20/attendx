# AttendX V21 Progress Checklist

## Environment & Toolchain
- [x] Flutter SDK 3.50.3 (stable) & Dart 3.14.3 installed at `D:\src\flutter`
- [x] OpenJDK 17 (`JAVA_HOME=D:\src\jdk-17`) & Android SDK configured with accepted licenses
- [x] `flutterfire_cli` configured for Firebase `attendx-fcm` (`com.attendx.app`)

## Backend (`jlslzlsvewrjtidewqsf`)
- [x] Remote database reset & migrated cleanly (`202612080001_schema.sql` through `202612130004_schedule_weekly.sql`)
- [x] Super Admin `attendxapk@gmail.com` (`85b8a734-05eb-4a50-b389-3b362143229b`) bootstrapped (`role = 'super_admin'`, `status = 'approved'`)
- [x] Supabase secrets (`PUSH_DISPATCH_SECRET`, `FCM_SERVICE_ACCOUNT_JSON`) set and Edge Functions (`student-access`, `push-dispatch`) deployed & active
- [x] Service account key (`D:\src\secrets\firebase-admin.json`) and release keystore (`D:\src\secrets\attendx-release.jks`) stored strictly outside Git

## Hardening, Cleanup & Release
- [x] Removed obsolete pre-V21 `edge-worker/` code, `attendx.iml`, stale `env.json` keys, and all old build artifacts/caches
- [x] Eliminated external `attx.pages.dev` hardcoding (`auth.dart` platform redirect getter + `AppUpdates.kt` manifest meta-data opt-in HTTPS check)
- [x] Enabled R8 code & resource shrinking (`isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-rules.pro`) + `minSdk = 23`
- [x] Clean `flutter analyze`, `flutter test`, and signed `sideload` release APK build verified
