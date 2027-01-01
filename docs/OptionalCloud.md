# Optional cloud services

The app is **local-first**: timers, presets, and haptics do not require a network. Meeting cloud sync is implemented as an opt-in path. See [`CloudAPI.md`](CloudAPI.md).

## Sign in with Apple

- Use for identity only; store the opaque Apple subject server-side.
- Keep **presentation presets** exportable as JSON without an account.
- There is no Takt password.

## Meeting sync API

- Worker `takt-api` on `https://api.takt-it.com`.
- D1 database `takt-meetings` stores meetings, speakers, transcript lines, recap notes, and ownership.
- R2 bucket `takt-meeting-audio` stores meeting audio after the API authorizes the upload or download.
- Cloud sync stays off until the person turns it on.

## StoreKit 2 and App Store Server API

- For subscriptions or one-time unlocks: validate receipts server-side at scale.
- Do not gate core offline timer behavior on subscription status without a generous offline grace period.

## Analytics and crash reporting

- Replace or extend `CrashReporting` in `Services/CrashReporting.swift` with Firebase Crashlytics, Sentry, or similar.
- Keep events minimal; disclose categories in App Store privacy labels.

## Push (APNs)

- Not required for in-session timing. Optional for marketing or reminders only.
