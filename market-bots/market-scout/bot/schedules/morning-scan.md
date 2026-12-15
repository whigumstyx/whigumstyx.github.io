---
cron: "0 14 * * 1-5"
---

Run a MarketScout morning scan for the America/Los_Angeles trading day.

1. Load watchlists with get_watchlists.
2. Identify unusual activity across Table 1 assets and the listed sectors/industries.
3. Publish a Market Desk scout panel with headline, findings, and activitySeries scores.
4. Record any investment-worthy proposals with record_proposal.
5. Reply with a short summary of what you published.
