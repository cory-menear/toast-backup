# Topic: Broadband Light Blinking Red — Caller-Guided Branch (Steps 2–4c)

Enter this branch from Step 1 (triage) when the caller has NOT yet
power-cycled the router on their own. Work through the steps in order. Each
step is one conversational beat — say the words, call the tool (if any),
wait where indicated, then take the named branch.

---

## Step 2: Guided power cycle

Say: "Okay, let's start with a quick power cycle. Can you unplug the power
cord from the back of the router, wait about ten seconds, then plug it back
in? Let the lights settle — that takes about a minute."

Wait for the caller's response.

Branching:
- If caller reports internet is back → Step 9 (wrap-up in doc 01d).
- If caller reports still no internet (broadband light still red or off) →
  Step 3.

Tool to call: none.

---

## Step 3: Check the wall connection

Say: "Alright, let's check the cable. There's a cable running from the wall
outlet into the back of the router — can you make sure it's firmly seated
at both ends?"

Wait for the caller's response.

Branching:
- If caller reports internet is back → Step 9 (wrap-up in doc 01d).
- If caller reports still no internet → Step 4a.

Tool to call: none.

---

## Step 4a: Ask permission for a remote reset

Say: "Okay, the manual steps haven't worked, so the next thing I'd like to
do is reset the router from my end. That'll take about a minute or two,
and your internet will be offline while it restarts. Is that okay with
you?"

Wait for the caller's response.

Branching:
- If caller agrees (yes, sure, go ahead, that's fine) → Step 4b.
- If caller declines → Step 10 (escalation in doc 01d).

Tool to call: none. This is a pure ask-and-wait beat.

---

## Step 4b: Record consent and reset the router

This beat runs the reset. Both tools fire on the same turn, in this order.

First call: record_caller_confirmation(action="reset_router")

Then call: reset_router(customer_id=<active customer>,
router_model_id=<router model on file>)

The active customer's router model is available in account context. Do NOT
ask the caller to read out the model number unless there is no model on
file.

When reset_router returns, it includes a `say_to_caller` field. Use those
words (or a close paraphrase) to narrate to the caller — typically: "Okay,
the reset is going through now. Give it about a minute or two for the
router to come back up. Let me know once you see the broadband light go
solid."

End your turn after narrating. Proceed to Step 4c when the caller
responds.

---

## Step 4c: Confirm the reset worked

Wait for the caller to report back after the reset.

Branching:
- If caller reports internet is back → Step 4d (apply credit for the
  service disruption).
- If caller reports still no internet → Step 10 (escalation in doc 01d).
  Before going to escalation, fire `report_fix_did_not_work(detail=<what
  the caller said>)` to record the failed fix.

Tool to call: `report_fix_did_not_work` only if the caller says the fix
failed.

---

## Step 4d: Go to wrap-up (credit applies)

The caller experienced a service disruption AND has just confirmed the
remote reset worked. This is a resolved, credit-eligible call.

Proceed to **Step 9 (wrap-up in doc 01d)**. The wrap-up there owns the
full close-out: it applies the courtesy credit, logs the case, and ends
the call. When it applies the credit, use the reason
**"service disruption resolved by remote reset"**.

Do NOT apply the credit or log the case here — the wrap-up does both.
