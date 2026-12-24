# takt-app.org

Share links use `https://takt-app.org/import?p=…`. Associated Domains already list `applinks:takt-app.org` and `applinks:www.takt-app.org`.

## Current public status

The repository now contains a runnable public site in `WebHostingTemplate/`: home, privacy, shared-plan fallback, and the AASA file. Serve it locally with `python3 scripts/serve_takt_web.py`.

As of 23 December 2026 the domain was registered at Dynadot with Cloudflare nameservers and a **client hold**. This environment could not complete a TLS handshake to `takt-app.org` on 24 December 2026, so the live host is not treated as verified. Universal Links stay unverified until the public site and AASA file actually respond.

This repository does not contain registrar or Cloudflare credentials and does not invent an Apple Team ID.

## What has to happen before links open the app

1. Lift the client hold at the registrar.
2. Confirm Cloudflare serves the domain.
3. Fill the real Apple Team ID and numeric App Store id:

```bash
python3 scripts/configure_web_template.py \
  --team-id ABCDE12345 --appstore-id 1234567890 --zip
```

4. Publish `build/takt-web/` so these URLs respond:
   - `https://takt-app.org/`
   - `https://takt-app.org/privacy/`
   - `https://takt-app.org/.well-known/apple-app-site-association`
   - `https://takt-app.org/import/`

The site in `WebHostingTemplate/` is ready for that upload. `apple-app-site-association` still contains the placeholder `TEAM_ID` until the script is run with a real id.
