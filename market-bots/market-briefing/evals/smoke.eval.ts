import { defineEval } from "@grok/agent-sdk/evals";

export default defineEval({
  tags: ["smoke"],
  description: "MarketBriefing loads desk inputs and publishes a briefing.",
  async test(t) {
    await t.send(
      "Load desk inputs and publish a short briefing with headline, summary, and three bullets."
    );
    t.succeeded();
    t.calledTool("list_desk_inputs");
    t.calledTool("publish_briefing_panel");
  },
});
