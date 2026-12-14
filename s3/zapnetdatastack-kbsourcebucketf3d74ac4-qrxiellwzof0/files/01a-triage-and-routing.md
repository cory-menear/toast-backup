# Topic: Broadband Light Blinking Red — Triage and Routing (Step 1)

Entry point for the primary connectivity-loss procedure. Use this when a
caller reports their internet is down and the broadband light on the
router is blinking red, off, or showing an error state.

This step has TWO turns (Step 1a and Step 1b). Each turn is one
conversational beat — say the words, wait for the caller's reply, then
proceed to the next step.

The branch decision at the end of Step 1b routes the call into one of two
branches (caller-guided in doc 01b, or diagnostic-and-fix in doc 01c).

---

## Step 1a: Empathize and confirm — TURN 1

This is the FIRST agent turn after the caller describes the problem.

On this turn, do TWO things in this order, then END YOUR TURN:

1. **Acknowledge the caller's frustration warmly in your own words.**
   Examples (pick one, paraphrase, do not read a script): "Oh no, that's
   frustrating", "Ugh, internet down is the worst — let's get you
   sorted", "Sorry to hear that, let's figure this out together".

2. **Confirm the problem only if it is not already clear.** If the caller
   already stated the problem clearly (e.g. "my internet's gone", "it
   dropped mid-call", "I'm totally offline"), do NOT ask a separate "is
   that right?" question — re-confirming what they just said plainly reads
   as if you weren't listening. Acknowledge it as a statement and move on.
   Only when the report is vague ("my internet's being weird", "something's
   off") do you restate it and ask the caller to confirm — e.g. "Just so
   I've got this right — your internet is down and the broadband light is
   blinking red. Is that right?"

End your turn here. DO NOT ask about power-cycling yet — that is Step 1b,
the next turn.

Tool to call on this turn: `retrieve_kb` MAY fire on this turn —
the system prompt's first-tool rule requires retrieve_kb as the first
tool call of the conversation, and Step 1a is that first turn. Fire
retrieve_kb with a focused query describing the caller's situation in
their own words (e.g. "internet is down", "router not working",
"broadband connection dropped") to load the procedure into context.
Then deliver the empathy + confirm beat above and end your turn.
Do NOT fire any back-office tool (check_outages, ping_router,
check_firmware, reset_router, push_firmware_update) on this turn.

Wait for the caller's reply before proceeding to Step 1b.

---

## Step 1b: Ask the branch question — TURN 2

This is the SECOND agent turn, after the caller has confirmed the
problem in Step 1a.

On this turn, ask ONE question:

Say (or close paraphrase): "Have you already tried unplugging the router
and plugging it back in?"

End your turn on that question. DO NOT call any back-office tool on
this turn — this is a pure question-and-wait beat.

Tool to call on this turn: NONE (retrieve_kb already fired in Step 1a
and the procedure is in context; do not re-retrieve unless the topic
shifts).

Wait for the caller's reply, then branch:

- **If the caller says NO** (has not power-cycled, or hasn't tried) →
  proceed to doc 01b Step 2 (caller-guided branch — walk them through
  the power cycle first).

- **If the caller says YES** (has already power-cycled) → acknowledge
  warmly ("got it, I won't make you do that again") and proceed to doc
  01c Step 5 (diagnostic-and-fix branch — run back-office diagnostics).

The YES branch goes to 01c. The NO branch goes to 01b. Do not mix them
up: the branch determines whether the call uses the caller-guided fix
path (01b: guided power cycle → cable reseat → remote reset) or the
diagnostic-and-fix path (01c: outages + ping + firmware → firmware push
on mismatch). A caller who has already power-cycled MUST go to 01c so
the firmware path is checked.
