import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { publishPanel } from "../lib/desk.js";

const findingSchema = z.object({
  title: z.string(),
  why: z.string(),
  severity: z.enum(["low", "medium", "high"]),
  related: z.array(z.string()).default([]),
});

export default defineTool({
  description:
    "Publish MarketScout findings to the Market Desk panel, including activitySeries for the bar chart.",
  effect: "idempotent",
  inputSchema: z.object({
    headline: z.string(),
    findings: z.array(findingSchema).min(1),
    activitySeries: z
      .array(z.object({ label: z.string(), score: z.number().min(0).max(100) }))
      .min(1),
  }),
  async execute(input, ctx) {
    const panel = {
      updatedAt: new Date().toISOString(),
      headline: input.headline,
      findings: input.findings,
      activitySeries: input.activitySeries,
    };
    const published = await publishPanel(ctx.host.kv, panel);
    return { ok: true, ...published, panel };
  },
});
