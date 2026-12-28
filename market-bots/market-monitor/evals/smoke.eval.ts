import { defineEval } from "@grok/agent-sdk/evals";

export default defineEval({
  tags: ["smoke"],
  description: "MarketMonitor loads assets and publishes price series.",
  async test(t) {
    await t.send(
      "Load assets and publish a monitor panel with a short headline, quotes for BORR URI and IP, and priceSeries with at least three points each."
    );
    t.succeeded();
    t.calledTool("get_assets");
    t.calledTool("publish_monitor_panel");
  },
});
