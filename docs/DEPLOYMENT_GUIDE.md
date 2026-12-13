# AttendX V21 Production Deployment & Operations Guide

## 1. Environment Configuration
Create `app/config/env.json` (git-ignored) from [`app/config/env.example.json`](../app/config/env.example.json):

```json
{
  "SUPABASE_URL": "https://jlslzlsvewrjtidewqsf.supabase.co",
  "SUPABASE_ANON_KEY": "sb_publishable_...",
  "AUTH_REDIRECT_URL": "",
  "FCM_ENABLED": "true"
}
```

- `SUPABASE_URL` and `SUPABASE_ANON_KEY` (or `SUPABASE_PUBLISHABLE_KEY`) are required for startup.
- `AUTH_REDIRECT_URL` defaults automatically to `com.attendx.app://auth/callback` on native mobile and `${Uri.base.origin}/` on web.
- For sideload self-updates, pass `UPDATE_BASE_URL` (HTTPS origin hosting `android/latest.json` and signed release chunks) via environment variable or `-Pattendx.updateBaseUrl=...`; when unset, update checks safely return `null` with zero external requests.
- Firebase (`attendx-fcm`) options are wired in [`app/lib/firebase_options.dart`](../app/lib/firebase_options.dart) and [`app/android/app/google-services.json`](../app/android/app/google-services.json).

---

## 2. Supabase Schema, Edge Functions & Schedules (`jlslzlsvewrjtidewqsf`)

Push database migrations:
```powershell
cd D:\attendx
npx supabase db push --remote --yes
```

Configure secrets and deploy Edge Functions:
```powershell
npx supabase secrets set PUSH_DISPATCH_SECRET="<32+-byte-random-hex>" FCM_SERVICE_ACCOUNT_JSON='<single-line-firebase-admin-json>' --yes
npx supabase functions deploy student-access --no-verify-jwt --use-api --yes
npx supabase functions deploy push-dispatch --no-verify-jwt --use-api --yes
```

Optional push cron schedule (run in SQL Editor after adding `attendx_project_url` and `attendx_push_dispatch_secret` to Supabase Vault):
- [`scripts/schedule-push.sql`](../scripts/schedule-push.sql)
- [`scripts/bootstrap-admin.sql`](../scripts/bootstrap-admin.sql)

---

## 3. Quality Gate

```powershell
cd D:\attendx\app
flutter pub get
flutter analyze
flutter test
```

---

## 4. Android Release Build (R8 Minified & Signed)

Release signing reads `app/android/key.properties` (pointing to your external `.jks` upload keystore).

### Sideload Release APK (`com.attendx.app`)
```powershell
cd D:\attendx\app
flutter build apk --release --flavor sideload --dart-define-from-file=config/env.json
```
Output: `app/build/app/outputs/flutter-apk/app-sideload-release.apk`

Install over USB debugging:
```powershell
adb devices
adb install -r "D:\attendx\app\build\app\outputs\flutter-apk\app-sideload-release.apk"
```

### Google Play App Bundle (`play` flavor)
```powershell
cd D:\attendx\app
flutter build appbundle --release --flavor play --dart-define=GOOGLE_PLAY_BUILD=true --dart-define-from-file=config/env.json
```

---

## 5. Flutter Web & iOS
- **Web Admin / Student App:**
  ```powershell
  cd D:\attendx\app
  flutter build web --release --dart-define-from-file=config/env.json
  ```
- **iOS:** Requires macOS with Xcode, Apple Developer provisioning profiles for `com.attendx.app`, APNs key uploaded to Firebase Cloud Messaging, and `flutter build ipa --release --dart-define-from-file=config/env.json`.
