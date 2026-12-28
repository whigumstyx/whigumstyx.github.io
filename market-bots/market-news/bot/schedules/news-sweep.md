---
cron: "15 13,16,19 * * 1-5"
---

Run a MarketNews sweep for the configured sectors and industries.

1. Load sectors with get_sectors.
2. Collect breaking or material headlines inside that list.
3. Publish the Market Desk news panel.
4. Record proposals only when a story implies a concrete investment idea.
5. Reply with a short news summary.
