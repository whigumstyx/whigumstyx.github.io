import { defineEval } from "@grok/agent-sdk/evals";

export default defineEval({
  tags: ["smoke"],
  description: "MarketRisk lists proposals and publishes challenges.",
  async test(t) {
    await t.send(
      "List proposals, then publish a risk panel that challenges at least one proposal with concrete risks."
    );
    t.succeeded();
    t.calledTool("list_proposals");
    t.calledTool("publish_risk_panel");
  },
});
