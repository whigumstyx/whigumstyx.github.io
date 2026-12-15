import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { sectors } from "../lib/watchlists.js";

export default defineTool({
  description:
    "Return the shared market sectors and industries watchlist for news scanning.",
  effect: "read",
  inputSchema: z.object({}),
  async execute() {
    return { sectors };
  },
});
