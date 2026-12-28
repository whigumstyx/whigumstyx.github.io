import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { assets } from "../lib/watchlists.js";

export default defineTool({
  description: "Return Table 1 assets (symbol, name, own flag) for monitoring.",
  effect: "read",
  inputSchema: z.object({}),
  async execute() {
    return { assets };
  },
});
