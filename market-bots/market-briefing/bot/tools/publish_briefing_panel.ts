import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { publishPanel } from "../lib/desk.js";

export default defineTool({
  description:
    "Publish a short daily briefing for the human decision-maker to the Market Desk.",
  effect: "idempotent",
  inputSchema: z.object({
    headline: z.string(),
    summary: z.string(),
    bullets: z.array(z.string()).min(1).max(6),
  }),
  async execute(input, ctx) {
    const panel = {
      updatedAt: new Date().toISOString(),
      headline: input.headline,
      summary: input.summary,
      bullets: input.bullets,
    };
    const published = await publishPanel(ctx.host.kv, panel);
    return { ok: true, ...published, panel };
  },
});
