import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { publishPanel } from "../lib/desk.js";

const challengeSchema = z.object({
  source: z.enum(["MarketScout", "MarketMonitor", "MarketNews"]),
  proposal: z.string(),
  risks: z.array(z.string()).min(1),
  severity: z.enum(["low", "medium", "high"]),
});

export default defineTool({
  description:
    "Publish devil's-advocate risk challenges to the Market Desk risk panel.",
  effect: "idempotent",
  inputSchema: z.object({
    headline: z.string(),
    challenges: z.array(challengeSchema).min(1),
  }),
  async execute(input, ctx) {
    const panel = {
      updatedAt: new Date().toISOString(),
      headline: input.headline,
      challenges: input.challenges,
    };
    const published = await publishPanel(ctx.host.kv, panel);
    return { ok: true, ...published, panel };
  },
});
