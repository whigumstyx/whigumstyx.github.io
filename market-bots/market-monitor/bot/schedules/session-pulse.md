---
cron: "30 14,17,20 * * 1-5"
---

Run a MarketMonitor session pulse for Table 1 assets.

1. Load assets with get_assets.
2. Assemble quotes and intraday priceSeries for BORR, URI, and IP.
3. Publish the Market Desk monitor panel (charts need priceSeries for crosshair tooltips).
4. Record a proposal only if tape action clearly warrants investigation.
5. Reply with a short pulse summary.
