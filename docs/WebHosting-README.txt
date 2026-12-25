Takt (PresentationTimer) — web hosting for takt-it.com
======================================================

WebHostingTemplate/ is the public face of Takt: home, privacy, shared-plan
fallback, and the Apple App Site Association file. Keep this note and
docs/CLOUDFLARE-PAGES.txt out of that folder so they are not published.

The public host is takt-it.com. The domain is registered at GoDaddy and DNS
is on Cloudflare. https://takt-it.com and https://www.takt-it.com already
serve this site. HTTP redirects to HTTPS. AASA uses Team ID 45X2FH2J64.
Universal Links still need a paid-team build with Associated Domains.
A Personal Team cannot provision that capability.

Run it locally from the repo root:
  python3 scripts/serve_takt_web.py
Then open http://127.0.0.1:8080/

Fast path for deploy: from the repo root, run
  python3 scripts/configure_web_template.py --team-id 45X2FH2J64 --appstore-id 1234567890 --zip
It validates your IDs, fills every placeholder below into a copy of this folder, and
produces a zip ready for Cloudflare upload. The steps below describe the manual route.

Cloudflare: see docs/CLOUDFLARE-PAGES.txt for a full click-path (Pages + custom domain + checks).
The live host is Worker shiny-dream-bdb6. _headers sets CSP, HSTS, nosniff,
frame denial, referrer policy, and Permissions-Policy.

1) Apple App Site Association (Universal Links)
   - Upload the file at:
     .well-known/apple-app-site-association
   - It must be served at:
     https://takt-it.com/.well-known/apple-app-site-association
   - AASA appID is 45X2FH2J64.com.presentationtimer.PresentationTimer.
     Team ID is the 10-character OU value from the Apple Development certificate.
   - Serve with Content-Type: application/json (many hosts do this by default for extensionless JSON).
   - No file extension on apple-app-site-association.

2) Public pages
   - Home: https://takt-it.com/
   - Privacy: https://takt-it.com/privacy/
   - Shared-plan fallback: https://takt-it.com/import/
   - Replace APPSTORE_NUMERIC_ID in import/index.html with the App Store app id
     from App Store Connect. Until that id is real, the fallback page does not
     show a download button or a Smart App Banner.

3) DNS
   - takt-it.com and www.takt-it.com already serve the Takt site. Keep those hosts attached on later deploys.

4) Xcode
   - Associated Domains are already enabled in PresentationTimer.entitlements for applinks:takt-it.com and www.
   - Personal-team Debug builds omit Associated Domains. Use a paid-team Release (or equivalent) build to verify Universal Links.
   - After AASA is live, install the app from a development/ad-hoc build and tap a shared https://takt-it.com/import?p=... link to verify the app opens.

5) Optional
   - Redirect www.takt-it.com → takt-it.com for a single canonical host (share URLs use takt-it.com without www).
