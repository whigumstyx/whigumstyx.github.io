import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

function proposalsPath(): string {
  const here = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(here, "../../../desk/data/proposals.json");
}

export default defineTool({
  description:
    "Record an investment proposal for MarketRisk to challenge. Writes the shared proposals bus.",
  effect: "write",
  inputSchema: z.object({
    id: z.string(),
    title: z.string(),
    detail: z.string(),
  }),
  async execute({ id, title, detail }, ctx) {
    const proposal = {
      id,
      source: "MarketScout",
      title,
      detail,
    };
    await ctx.host.kv.put(`proposal:${id}`, proposal);

    let proposalsFile: string | null = null;
    try {
      const file = proposalsPath();
      await mkdir(path.dirname(file), { recursive: true });
      let existing: { proposals: unknown[] } = { proposals: [] };
      try {
        existing = JSON.parse(await readFile(file, "utf8")) as {
          proposals: unknown[];
        };
      } catch {
        existing = { proposals: [] };
      }
      const proposals = [
        ...(existing.proposals || []).filter(
          (p) => (p as { id?: string }).id !== id
        ),
        proposal,
      ];
      const next = { updatedAt: new Date().toISOString(), proposals };
      await writeFile(file, `${JSON.stringify(next, null, 2)}\n`, "utf8");
      proposalsFile = file;
    } catch {
      proposalsFile = null;
    }

    return { ok: true, proposal, proposalsFile };
  },
});
