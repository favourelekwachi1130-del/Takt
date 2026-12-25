# takt-it.com

The public host is `takt-it.com`. Share links use `https://takt-it.com/import?p=…`. Associated Domains list `applinks:takt-it.com` and `applinks:www.takt-it.com`. Legacy `takt://import?p=…` links still import. Import also still accepts leftover `https://takt-app.org/import?p=…` payloads.

## Current public status

The repository contains a runnable public site in `WebHostingTemplate/`: home, privacy, shared-plan fallback, and the AASA file. Serve it locally with `python3 scripts/serve_takt_web.py`.

`takt-it.com` is registered at GoDaddy. Nameservers are Cloudflare (`cory.ns.cloudflare.com`, `harlee.ns.cloudflare.com`). `https://takt-it.com` and `https://www.takt-it.com` serve the Takt site from Worker `shiny-dream-bdb6`. Always Use HTTPS is on for the zone, so `http://takt-it.com` and `http://www.takt-it.com` redirect to HTTPS. The leftover GoDaddy `_domainconnect` record is gone. `_dmarc` stays as a mail-security record (`v=DMARC1; p=quarantine; … rua=mailto:dmarc_rua@onsecureserver.net`). A later DMARC `rua` mailbox can be added when one exists. `WebHostingTemplate/_headers` is the source of CSP, HSTS, nosniff, frame denial, Referrer-Policy, and Permissions-Policy. Internal deploy notes live in `docs/` so they are not published with the site. Universal Links stay unverified until AASA contains the real Apple Team ID and a paid-team iOS build with Associated Domains is installed.

This repository does not contain registrar or Cloudflare credentials and does not invent an Apple Team ID. Personal-team Debug builds omit Associated Domains, iCloud, and App Groups.

## Checklist before links open the app

1. Confirm GoDaddy access for `takt-it.com`. The domain is already registered. Do not buy it again.
2. DNS is already on Cloudflare, and `takt-it.com` / `www.takt-it.com` already serve the Takt site.
3. Fill the real Apple Team ID and numeric App Store id:

```bash
python3 scripts/configure_web_template.py \
  --team-id ABCDE12345 --appstore-id 1234567890 --zip
```

4. Deploy `WebHostingTemplate/` (`build/takt-web/`, or the generated zip) and attach `takt-it.com` on the host so these URLs respond:
   - `https://takt-it.com/`
   - `https://takt-it.com/privacy/`
   - `https://takt-it.com/.well-known/apple-app-site-association`
   - `https://takt-it.com/import/`

5. Verify AASA: HTTP 200 and `Content-Type` that includes `application/json`. Also confirm HTTPS responses send HSTS, CSP, `X-Content-Type-Options`, `Referrer-Policy`, and `Permissions-Policy`, and that `/README.txt` is not public.
6. Install the new iOS build so Universal Links match `takt-it.com`.

The site in `WebHostingTemplate/` is ready for that upload. `apple-app-site-association` still contains the placeholder `TEAM_ID` until the script is run with a real id. `APPSTORE_NUMERIC_ID` is also still a placeholder. This repository does not invent either value.
