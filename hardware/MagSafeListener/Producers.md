# ZAGG China producers for the Takt MagSafe Listener

This note is for Takt. Do not send it to a factory.

ZAGG does not run its own plants. Its 2019 Form 10-K says accessories are built
by third-party contract manufacturers in Asia, split by product: cases and glass,
power, and audio. The China names below come from public shipment records,
ZAGG/mophie filings, and the factories’ own sites. None of them has been asked
to quote Takt yet.

The MagSafe listener is a MagSafe desk puck with USB-C audio, a battery, and
far-field microphones. Case and glass factories are the wrong first quote.

## First quotes

| Producer | Why they are on the ZAGG list | Fit for EVT-0 |
| --- | --- | --- |
| Shenzhen Reflying Electronic Co., Ltd. | Reflying says it became a ZAGG and mophie supplier in 2021. A 2024 Korea filing for the mophie 3-in-1 travel charger lists Reflying as manufacturer. They make MagSafe pads, USB-C accessories, and audio adapters. Public sales contact: `sales@reflying.com`. | Best first quote. MagSafe alignment, USB-C, and accessory electronics are already their work. Ask them to confirm MEMS microphones and USB Audio Class 2.0. |
| HAME Technology Co., Ltd. | Current ZAGG supplier of power banks and lithium-ion batteries, including MagSafe-compatible packs. | Second quote for the battery, charging, and MagSafe puck body. Confirm they can add the microphone array and USB audio identity. |
| Dongguan iRice Electronics Development Co., Ltd. | Current ZAGG/mophie supplier of power banks and related electronics. | Third quote if Reflying or HAME declines the five-unit EVT. Same confirmation: microphones and USB audio. |

## ZAGG China producers that should not get the first listener quote

| Producer | What they ship for ZAGG | Why they wait |
| --- | --- | --- |
| WTL Technology Shenzhen Co., Ltd. | Phone cases and screen protection. Sister plants in Vietnam also ship wireless charge bases. | Case volume is not the listener. Revisit only for enclosure tooling after an electronics house owns the board. |
| Sunonline Mobile Accessories | Phone cases, iPad cases, styluses. | Case factory. |
| Dongguan JEX Industrial Co., Ltd. | InvisibleShield glass. | Glass factory. |
| Shenzhen Kangchengtai Industrial | Cases and MagSafe ecosystem accessories. | Possible later enclosure partner, not the first audio quote. |

## How to send the pack

1. Send [`share/Takt-MagSafe-Listener-EVT-0.html`](share/Takt-MagSafe-Listener-EVT-0.html)
   and [`FactoryRFQ.md`](FactoryRFQ.md) to Reflying first.
2. Send the same pack to HAME if a second quote is wanted.
3. Keep the locked design. Do not let a case factory turn this into a phone case
   with a microphone hole.
4. A quote is not a partnership with ZAGG. Takt is not a ZAGG product.

## Sources

- ZAGG Inc Form 10-K for the year ended 31 December 2019: contract manufacturing
  in Asia for protection, power, and audio.
- Reflying company history: ZAGG and mophie supplier from 2021.
- Korea conformity filing R-R-ZA8-3N1-TRVL-QI2-A: mophie 3-in-1 travel charger,
  manufacturer Shenzhen Reflying Electronic Co., Ltd., 26 September 2024.
- US import records for ZAGG Inc. naming HAME, iRice, WTL Shenzhen, Sunonline,
  and Dongguan JEX as shippers.
