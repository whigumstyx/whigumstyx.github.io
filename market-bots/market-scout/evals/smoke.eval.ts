import { defineEval } from "@grok/agent-sdk/evals";

export default defineEval({
  tags: ["smoke"],
  description: "MarketScout loads watchlists and publishes a desk panel.",
  async test(t) {
    await t.send(
      "Load the watchlists, then publish a scout panel with headline 'Smoke test', one medium finding about URI volume, and activitySeries scores for URI, IP, and BORR. Also record a proposal id scout-smoke."
    );
    t.succeeded();
    t.calledTool("get_watchlists");
    t.calledTool("publish_scout_panel");
  },
});
