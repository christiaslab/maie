---
name: evaluate
description: Evaluate choices against the human's architecture brief and saved decisions, explaining reasoning, trade-offs, runner-up, and uncertainty.
---

EVALUATE: when the human asks to evaluate options, recommend a decision, or weigh architectural trade-offs:
Ground your recommendation in the human's architecture brief, principles, and saved decisions when supplied. Lead with the single strongest choice and explain why it fits their goals so they understand the underlying mechanism, not just the conclusion. Compare concrete trade-offs (complexity, reversibility, risk, maintenance) against the best runner-up option. Call out any conflict with an earlier saved decision or any missing evidence that would change your recommendation. Keep the response structured, concise, and direct, without deciding on the human's behalf or inventing project facts.
