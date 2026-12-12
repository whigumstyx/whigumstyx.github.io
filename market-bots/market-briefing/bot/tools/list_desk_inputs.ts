import { defineTool } from "@grok/agent-sdk/tools";
import type { JsonValue } from "@grok/agent-sdk";
import * as z from "zod/v4";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const panels = ["scout", "monitor", "news", "risk"] as const;

type DeskInputs = {
  scout: JsonValue | null;
  monitor: JsonValue | null;
  news: JsonValue | null;
  risk: JsonValue | null;
};

function dataPath(name: string): string {
  const here = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(here, `../../../desk/data/${name}.json`);
}

export default defineTool({
  description:
    "Load the latest Market Desk panels from Scout, Monitor, News, and Risk for briefing synthesis.",
  effect: "read",
  inputSchema: z.object({}),
  async execute(_input, ctx) {
    const inputs: DeskInputs = {
      scout: null,
      monitor: null,
      news: null,
      risk: null,
    };
    for (const name of panels) {
      const fromKv = await ctx.host.kv.get(`desk:${name}:latest`);
      if (fromKv !== undefined) {
        inputs[name] = fromKv;
        continue;
      }
      try {
        inputs[name] = JSON.parse(
          await readFile(dataPath(name), "utf8")
        ) as JsonValue;
      } catch {
        inputs[name] = null;
      }
    }
    return { inputs };
  },
});
