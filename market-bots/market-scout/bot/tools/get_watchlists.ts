import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { assets, sectors } from "../lib/watchlists.js";

export default defineTool({
  description:
    "Return the shared Market Desk watchlists: Table 1 assets and market sectors/industries.",
  effect: "read",
  inputSchema: z.object({}),
  async execute() {
    return { assets, sectors };
  },
});
