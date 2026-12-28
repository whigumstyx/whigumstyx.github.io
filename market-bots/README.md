# Market Desk bots

Five Agent SDK projects plus a shared Market Desk UI.

| Slug | Role |
| --- | --- |
| `market-scout` | Unusual activity across assets + sectors |
| `market-monitor` | Table 1 tape + price series for charts |
| `market-news` | Breaking news for listed sectors/industries |
| `market-risk` | Challenges proposals from the other bots |
| `market-briefing` | Short daily briefing for the human |

Shared watchlists live in `shared/watchlists.json` (duplicated into each bot’s `bot/lib/watchlists.ts`). Panel JSON for the desk lives in `desk/data/`.

## Open Market Desk locally

```bash
cd market-bots/desk
python3 -m http.server 8765 --bind 127.0.0.1
```

Open [http://127.0.0.1:8765](http://127.0.0.1:8765). Hover the Monitor price chart for crosshair + tooltip values; hover Scout bars for activity scores.

## Try an agent locally (after deploy credential / login)

```bash
npx --yes "@grok/agent-sdk@0.7.7" dev ./market-bots/market-scout
```

## Deploy later (do not deploy until confirmed)

Credential-free repository URL: `https://github.com/whigumstyx/whigumstyx.github.io`

Agent dirs:

- `market-bots/market-scout`
- `market-bots/market-monitor`
- `market-bots/market-news`
- `market-bots/market-risk`
- `market-bots/market-briefing`
