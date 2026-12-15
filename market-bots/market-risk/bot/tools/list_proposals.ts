import { defineTool } from "@grok/agent-sdk/tools";
import type { JsonValue } from "@grok/agent-sdk";
import * as z from "zod/v4";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

type Proposal = {
  id: string;
  source: string;
  title: string;
  detail: string;
};

function proposalsPath(): string {
  const here = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(here, "../../../desk/data/proposals.json");
}

function asProposals(value: JsonValue | null | undefined): Proposal[] {
  if (!value || typeof value !== "object" || Array.isArray(value)) return [];
  const proposals = (value as { proposals?: JsonValue }).proposals;
  if (!Array.isArray(proposals)) return [];
  return proposals.filter(
    (p): p is Proposal =>
      !!p &&
      typeof p === "object" &&
      !Array.isArray(p) &&
      typeof (p as Proposal).id === "string"
  );
}

export default defineTool({
  description:
    "List investment proposals from MarketScout, MarketMonitor, and MarketNews for risk challenge.",
  effect: "read",
  inputSchema: z.object({}),
  async execute(_input, ctx) {
    const fromKv = asProposals(await ctx.host.kv.get("proposals:latest"));

    let fromFile: Proposal[] = [];
    try {
      fromFile = asProposals(
        JSON.parse(await readFile(proposalsPath(), "utf8")) as JsonValue
      );
    } catch {
      fromFile = [];
    }

    const byId = new Map<string, Proposal>();
    for (const p of [...fromFile, ...fromKv]) {
      byId.set(p.id, p);
    }
    return { proposals: [...byId.values()] };
  },
});
