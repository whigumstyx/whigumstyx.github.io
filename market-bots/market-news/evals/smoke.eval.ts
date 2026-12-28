import { defineEval } from "@grok/agent-sdk/evals";

export default defineEval({
  tags: ["smoke"],
  description: "MarketNews loads sectors and publishes a news panel.",
  async test(t) {
    await t.send(
      "Load sectors and publish a news panel with headline 'Smoke news' and one breaking Biotechnology item."
    );
    t.succeeded();
    t.calledTool("get_sectors");
    t.calledTool("publish_news_panel");
  },
});
