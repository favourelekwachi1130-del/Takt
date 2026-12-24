Takt (PresentationTimer) — web hosting for takt-app.org
======================================================

This folder is the public face of Takt: home, privacy, shared-plan fallback,
and the Apple App Site Association file.

Run it locally from the repo root:
  python3 scripts/serve_takt_web.py
Then open http://127.0.0.1:8080/

Fast path for deploy: from the repo root, run
  python3 scripts/configure_web_template.py --team-id ABCDE12345 --appstore-id 1234567890 --zip
It validates your IDs, fills every placeholder below into a copy of this folder, and
produces a zip ready for Cloudflare upload. The steps below describe the manual route.

Cloudflare: see CLOUDFLARE-PAGES.txt for a full click-path (Pages + custom domain + checks).

1) Apple App Site Association (Universal Links)
   - Upload the file at:
     .well-known/apple-app-site-association
   - It must be served at:
     https://takt-app.org/.well-known/apple-app-site-association
   - Edit the JSON first: replace TEAM_ID with your Apple Developer Team ID (10 characters).
     Find it in developer.apple.com → Membership, or Xcode → Signing & Capabilities.
   - Serve with Content-Type: application/json (many hosts do this by default for extensionless JSON).
   - No file extension on apple-app-site-association.

2) Public pages
   - Home: https://takt-app.org/
   - Privacy: https://takt-app.org/privacy/
   - Shared-plan fallback: https://takt-app.org/import/
   - Replace APPSTORE_NUMERIC_ID in import/index.html with the App Store app id
     from App Store Connect. Until that id is real, the fallback page does not
     show a download button.

3) DNS
   - Point takt-app.org (and optionally www.takt-app.org) at your static host or CDN.

4) Xcode
   - Associated Domains are already enabled in PresentationTimer.entitlements for applinks:takt-app.org and www.
   - After AASA is live, install the app from a development/ad-hoc build and tap a shared https://takt-app.org/import?p=... link to verify the app opens.

5) Optional
   - Redirect www.takt-app.org → takt-app.org for a single canonical host (share URLs use takt-app.org without www).
