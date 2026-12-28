import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { publishPanel } from "../lib/desk.js";

const quoteSchema = z.object({
  symbol: z.string(),
  name: z.string(),
  own: z.boolean(),
  last: z.number(),
  changePct: z.number(),
  volumeNote: z.string(),
});

const seriesSchema = z.object({
  symbol: z.string(),
  points: z
    .array(z.object({ t: z.string(), close: z.number() }))
    .min(2),
});

export default defineTool({
  description:
    "Publish MarketMonitor quotes and intraday priceSeries for Market Desk line charts with crosshair tooltips.",
  effect: "idempotent",
  inputSchema: z.object({
    headline: z.string(),
    quotes: z.array(quoteSchema).min(1),
    priceSeries: z.array(seriesSchema).min(1),
  }),
  async execute(input, ctx) {
    const panel = {
      updatedAt: new Date().toISOString(),
      headline: input.headline,
      quotes: input.quotes,
      priceSeries: input.priceSeries,
    };
    const published = await publishPanel(ctx.host.kv, panel);
    return { ok: true, ...published, panel };
  },
});
