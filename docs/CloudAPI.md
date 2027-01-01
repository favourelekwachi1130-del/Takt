# Takt cloud API

The marketing site stays on Worker `shiny-dream-bdb6` at `takt-it.com`. The app API is a separate Worker, `takt-api`, so a flood against meeting sync does not have to share the public site's asset path.

## Live hosts

- `https://api.takt-it.com`
- `https://takt-api.favourelekwachi1130.workers.dev`

## Stores

- D1 database `takt-meetings` (`f5dbd07c-59a5-4d8a-8293-9eedfd8ecef1`) holds users, meetings, speakers, transcript lines, recap notes, and ownership.
- Schema: `workers/api/migrations/0001_init.sql`
- R2 bucket `takt-meeting-audio` holds meeting audio objects. The API issues the upload and download. The bucket stays private.

R2 must be enabled on the Cloudflare account before the bucket can be created. Until that dashboard step is done, audio routes return `audio-store-unavailable`. Meeting metadata still uses D1.

## Auth

The iPhone app has no password login. Cloud sync uses Sign in with Apple.

1. The person turns on cloud sync in Settings. The toggle starts off.
2. The app requests an Apple identity token.
3. `POST /v1/auth/apple` verifies that token against Apple's JWKS and issues a Takt session token.
4. Later calls send `Authorization: Bearer <session>`.

`SESSION_SECRET` lives only as a Worker secret. It is not stored in git or in the app.

Sign in with Apple still needs a paid Apple Developer team and the Sign in with Apple capability on App ID `com.presentationtimer.PresentationTimer`. Until that capability can issue identity tokens, the API contract and Worker verification are in place and the app keeps meetings on the phone.

## Privacy

Meeting audio, transcripts, and recaps stay on the iPhone unless the person turns on cloud sync. The API refuses meeting reads and writes while `cloud_sync_enabled` is off.

`https://takt-it.com/privacy/` stays readable without the Turnstile visit check so an App Store reviewer can open it.
