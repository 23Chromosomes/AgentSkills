---
name: astra-loop
description: Use when the user says "astra loop", or asks for Astra in place of Sol, including in another skill (for example "council with Astra").
---

# astra-loop

Use OpenAI's latest GPT Astra model wherever a skill uses GPT Sol. Change
nothing else.

- **`sol-loop`:** Follow it with Astra as the reviewer.
- **`council`:** Put Astra in the GPT Sol seat. Keep the other two delegates.

Keep Astra for the whole task. If Astra is not available, stop and tell the
user. Never fall back to Sol on your own.
