Takt (PresentationTimer) — web hosting for takt-it.com
======================================================

This folder is the public face of Takt: home, privacy, shared-plan fallback,
and the Apple App Site Association file.

The public host is takt-it.com. The domain is registered at GoDaddy and DNS
is on Cloudflare. The origin is still the GoDaddy parking page. Deploy this
folder to Cloudflare Pages and attach the domain before share links and
Universal Links can work. This repository does not change DNS.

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
     https://takt-it.com/.well-known/apple-app-site-association
   - Edit the JSON first: replace TEAM_ID with your Apple Developer Team ID (10 characters).
     Find it in developer.apple.com → Membership, or Xcode → Signing & Capabilities.
   - Serve with Content-Type: application/json (many hosts do this by default for extensionless JSON).
   - No file extension on apple-app-site-association.

2) Public pages
   - Home: https://takt-it.com/
   - Privacy: https://takt-it.com/privacy/
   - Shared-plan fallback: https://takt-it.com/import/
   - Replace APPSTORE_NUMERIC_ID in import/index.html with the App Store app id
     from App Store Connect. Until that id is real, the fallback page does not
     show a download button.

3) DNS
   - Attach takt-it.com (and optionally www.takt-it.com) to the Cloudflare Pages project so the origin is the Takt site, not the parking lander.

4) Xcode
   - Associated Domains are already enabled in PresentationTimer.entitlements for applinks:takt-it.com and www.
   - Personal-team Debug builds omit Associated Domains. Use a paid-team Release (or equivalent) build to verify Universal Links.
   - After AASA is live, install the app from a development/ad-hoc build and tap a shared https://takt-it.com/import?p=... link to verify the app opens.

5) Optional
   - Redirect www.takt-it.com → takt-it.com for a single canonical host (share URLs use takt-it.com without www).
