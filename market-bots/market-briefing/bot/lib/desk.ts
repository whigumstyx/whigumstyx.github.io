import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import type { HostKvApi, JsonValue } from "@grok/agent-sdk";

const panelName = "briefing";

function deskDataDir(): string {
  const here = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(here, "../../../desk/data");
}

export async function publishPanel(
  kv: HostKvApi,
  panel: JsonValue
): Promise<{ kvKey: string; deskPath: string | null }> {
  const kvKey = `desk:${panelName}:latest`;
  await kv.put(kvKey, panel);
  let deskPath: string | null = null;
  try {
    const dir = deskDataDir();
    await mkdir(dir, { recursive: true });
    deskPath = path.join(dir, `${panelName}.json`);
    await writeFile(deskPath, `${JSON.stringify(panel, null, 2)}\n`, "utf8");
  } catch {
    deskPath = null;
  }
  return { kvKey, deskPath };
}
