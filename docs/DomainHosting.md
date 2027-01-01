# takt-it.com

The public host is `takt-it.com`. Share links use `https://takt-it.com/import?p=…`. Associated Domains list `applinks:takt-it.com` and `applinks:www.takt-it.com`. Legacy `takt://import?p=…` links still import. Import also still accepts leftover `https://takt-app.org/import?p=…` payloads.

## Current public status

The repository contains a runnable public site in `WebHostingTemplate/`: home, TaktDock, privacy, shared-plan fallback, and the AASA file. Serve it locally with `python3 scripts/serve_takt_web.py`. TaktDock at `/taktdock/` and privacy at `/privacy/` stay open so an App Store reviewer can read the privacy page. The old `/magsafe/` path redirects to TaktDock. Home, shared plans, and the site APIs use the Cloudflare visit check.

`takt-it.com` is registered at GoDaddy. Nameservers are Cloudflare (`cory.ns.cloudflare.com`, `harlee.ns.cloudflare.com`). `https://takt-it.com` and `https://www.takt-it.com` serve the Takt site from Worker `shiny-dream-bdb6`. Always Use HTTPS is on for the zone, so `http://takt-it.com` and `http://www.takt-it.com` redirect to HTTPS. The leftover GoDaddy `_domainconnect` record is gone. `_dmarc` stays as a mail-security record (`v=DMARC1; p=quarantine; … rua=mailto:dmarc_rua@onsecureserver.net`). A later DMARC `rua` mailbox can be added when one exists. `WebHostingTemplate/_headers` is the source of CSP, HSTS, nosniff, frame denial, Referrer-Policy, and Permissions-Policy. The Worker stamps those headers on every public response, including the open TaktDock page. The Worker verifies Cloudflare Turnstile on the main Takt pages. Until that API check passes, the Worker returns only the challenge page and refuses those pages, screenshots, and protected APIs. There is no IP, region, or client exemption. Tokens expire after five minutes, reused tokens are refused, and a successful check issues a short HttpOnly grant. HTML and gated assets are not publicly cached. Apple’s AASA file stays reachable so Universal Links can still resolve. Five minutes of idle time, an expired or missing token, rapid retries, or repeated failed starts re-arm the check. If siteverify or config fails, the visit stays locked and the protected action is refused. A verified visitor can still run the one-minute demo. Dummy Turnstile keys stay on local runs only. `/api/*` is modestly rate limited. Static assets are cached; HTML revalidates quickly. The Turnstile secret stays on the Worker. Internal deploy notes live in `docs/` so they are not published with the site. AASA `appID` is `45X2FH2J64.com.presentationtimer.PresentationTimer`. Universal Links still need a paid-team iOS build with Associated Domains; the current Personal Team cannot provision that capability.

This repository does not contain registrar or Cloudflare credentials. `APPSTORE_NUMERIC_ID` remains a placeholder until a real App Store id exists. The public import page does not emit a Smart App Banner while that placeholder remains. Personal-team Debug builds omit Associated Domains, iCloud, and App Groups. Device builds should come from `/Users/manny/Takt`; see [`MacCheckout.md`](MacCheckout.md).

## Checklist before links open the app

1. Confirm GoDaddy access for `takt-it.com`. The domain is already registered. Do not buy it again.
2. DNS is already on Cloudflare, and `takt-it.com` / `www.takt-it.com` already serve the Takt site.
3. AASA already uses Team ID `45X2FH2J64`. Fill the numeric App Store id when it exists:

```bash
python3 scripts/configure_web_template.py \
  --team-id 45X2FH2J64 --appstore-id 1234567890 --zip
```

4. Deploy `WebHostingTemplate/` (`build/takt-web/`, or the generated zip) and attach `takt-it.com` on the host so these URLs respond:
   - `https://takt-it.com/`
   - `https://takt-it.com/privacy/`
   - `https://takt-it.com/.well-known/apple-app-site-association`
   - `https://takt-it.com/import/`

5. Verify AASA: HTTP 200 and `Content-Type` that includes `application/json`. Also confirm HTTPS responses send HSTS, CSP, `X-Content-Type-Options`, `Referrer-Policy`, and `Permissions-Policy`, and that `/README.txt` is not public.
6. Install the new iOS build so Universal Links match `takt-it.com`.

The site in `WebHostingTemplate/` is ready for that upload. `apple-app-site-association` uses Team ID `45X2FH2J64`. `APPSTORE_NUMERIC_ID` is still a placeholder. This repository does not invent an App Store id. Personal Team membership cannot provision Associated Domains, so Universal Links stay unavailable until a paid team exists.
