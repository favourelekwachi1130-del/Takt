# EVT-0 public access gate

The public MagSafe Listener EVT-0 page stays closed until all of these succeed:

1. Cloudflare Turnstile is green and verified server-side with `https://challenges.cloudflare.com/turnstile/v0/siteverify`.
2. The visitor enters a full legal first name and last name.
3. The visitor accepts the confidentiality / IP disclaimer.
4. The legal name, IP, and timestamp are written to the owner report log.

Unauthenticated requests receive the access gate. They do not receive the design HTML, drawings, SVGs, or renders.

`_worker.js` is the Pages Advanced Mode gate. Deploy it with the current share HTML injected in place of `__DESIGN_B64__`. Keep `ACCESS_SECRET`, `REPORT_KEY`, `TURNSTILE_SECRET`, and `TURNSTILE_SITEKEY` in Cloudflare Pages environment bindings. Do not commit those values.

Owner report path: `/owner/reports?key=…`
