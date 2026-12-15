import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { publishPanel } from "../lib/desk.js";

const itemSchema = z.object({
  sector: z.string(),
  industry: z.string(),
  title: z.string(),
  urgency: z.enum(["breaking", "watch", "context"]),
});

export default defineTool({
  description: "Publish breaking/sector news items to the Market Desk news panel.",
  effect: "idempotent",
  inputSchema: z.object({
    headline: z.string(),
    items: z.array(itemSchema).min(1),
  }),
  async execute(input, ctx) {
    const panel = {
      updatedAt: new Date().toISOString(),
      headline: input.headline,
      items: input.items,
    };
    const published = await publishPanel(ctx.host.kv, panel);
    return { ok: true, ...published, panel };
  },
});
