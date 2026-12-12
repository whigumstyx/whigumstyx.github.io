# Market Desk panel schema

Each bot publishes its latest panel as JSON under `market-bots/desk/data/`.
The Market Desk UI polls these files.

| File | Bot | Required fields |
| --- | --- | --- |
| `scout.json` | MarketScout | `updatedAt`, `headline`, `findings[]`, `activitySeries[]` |
| `monitor.json` | MarketMonitor | `updatedAt`, `headline`, `quotes[]`, `priceSeries` |
| `news.json` | MarketNews | `updatedAt`, `headline`, `items[]` |
| `risk.json` | MarketRisk | `updatedAt`, `headline`, `challenges[]` |
| `briefing.json` | MarketBriefing | `updatedAt`, `headline`, `summary`, `bullets[]` |

Cross-bot bus (local): proposals land in `proposals.json` for MarketRisk;
desk inputs are the five panel files for MarketBriefing.

`activitySeries`: `{ label, score }` for Scout bar chart.
`priceSeries`: `{ symbol, points: [{ t, close }] }` for Monitor line charts.
`quotes`: `{ symbol, name, own, last, changePct, volumeNote }`.
