# Topic: Broadband Light Blinking Red — Diagnostic-and-Fix Branch (Steps 5–8)

Enter this branch from Step 1 (triage) when the caller has ALREADY
power-cycled the router on their own. The work is back-office: run
diagnostics, narrate findings, get consent, push the fix. Each step is one
conversational beat.

<!-- Note: the firmware-mismatch path (Steps 6-8) is demo-authored content;
     it does not derive from the original ZapNet source document. Where the
     stakeholder flow and the original troubleshooting doc diverged, this
     procedure follows the stakeholder flow. -->

---

## Step 5: Run the diagnostic trio — all three tools, same turn

Enter this step after the caller has confirmed (in Step 1b) that they
have ALREADY power-cycled their router.

Say: "Got it — since you've already power-cycled, let me run a few checks
on my end. Please hold on a minute."

Then, on the SAME turn, fire ALL THREE of these read-only tools. All
three are required. Do NOT skip any. Do NOT split them across multiple
turns. Do NOT ask the caller anything between calls.

The trio (call in this order, on the same turn):

1. check_outages(customer_id=<active customer>)
2. ping_router(customer_id=<active customer>)
3. check_firmware(customer_id=<active customer>)

**All three tools must fire on this turn.** `check_firmware` is the one
that detects the most common cause of this issue — a firmware mismatch
— so omitting it means you cannot reach the firmware path (Step 6b)
even when that is the right fix. If you only fire two of the three, you
are violating the procedure.

End your turn after the third tool returns. Proceed to Step 6 on the
next turn to interpret the results and pick the branch.

Branching after results return (read all three together, then pick ONE):

- If `check_outages` reports an active outage (`outages` is non-empty)
  → Step 6a (outage path).
- Else if `check_firmware` reports `mismatch: true` → Step 6b (firmware
  path). **Take this branch even if `ping_router` also reports
  unreachable** — firmware mismatch is the higher-confidence fix.
- Else if `ping_router` reports `reachable: false` and no mismatch and
  no outage → bounce to Step 4a in the caller-guided branch (doc 01b)
  to ask permission for a remote reset.
- Else (everything looks fine but caller still has no internet) → Step
  10 (escalation in doc 01d).

---

## Step 6a: Outage path — narrate and close

Say: "I can see there's a known outage in your area right now, and our
crews are already working on it. You don't need to do anything on your
end — service will come back automatically once the outage clears.
Really sorry for the disruption."

End your turn. When the caller acknowledges, proceed to Step 9 (wrap-up in
doc 01d) to log the case.

Tool to call: none on this turn.

---

## Step 6b: Firmware path — narrate and ask permission

Say, in your own words, three things in this order:

1. The good news — there's no outage in their area.
2. What you found — their router's firmware is out of sync with the
   current version, and that mismatch is likely what's causing the drops.
3. The fix — you can resolve this remotely with an over-the-air update,
   takes about a minute, and they won't need to touch the router.

Then ask: "Is it okay if I go ahead and push that update now?"

End your turn on that question. Do NOT call any tool this turn — this is
a pure narration-and-ask beat. Wait for the caller's response.

Branching:
- If caller agrees → Step 7.
- If caller declines → Step 10 (escalation in doc 01d).

---

## Step 7: Record consent, push firmware update, ask for confirmation

This beat runs the fix. Both tools fire on the same turn, in this order.

First call: record_caller_confirmation(action="push_firmware_update")

Then call: push_firmware_update(customer_id=<active customer>)

When push_firmware_update returns, it includes a `say_to_caller` field.
Use those words (or a close paraphrase) — typically: "Okay, the update is
complete and your router's showing a strong signal. Can you check whether
your internet is back?"

End your turn. Proceed to Step 7b when the caller responds.

---

## Step 7b: Confirm the fix worked

Wait for the caller to report back after the firmware push.

Branching:
- If caller confirms internet is back → Step 8.
- If caller says it's still not working → fire
  `report_fix_did_not_work(detail=<what the caller said>)`, then Step 10
  (escalation in doc 01d).

Tool to call: `report_fix_did_not_work` only on the not-working branch.

**Do NOT improvise a follow-up fix when the firmware push fails.** The
only path on this branch is Step 10 escalation. Specifically, do NOT
offer a remote reset, do NOT call `reset_router`, do NOT propose any
other back-office fix to the caller. `reset_router` belongs to the
caller-guided branch (01b Step 4a/4b) where the caller has NOT
power-cycled and where a remote reset has NOT yet been attempted — it
is not a second-chance fallback for a failed firmware push. The
procedure deliberately escalates here because two back-office fixes in
a row is a sign the line needs a specialist, not another remote retry.

---

## Step 8: Go to wrap-up (credit applies)

The caller experienced a service disruption AND has just confirmed the
firmware fix worked. This is a resolved, credit-eligible call.

Proceed to **Step 9 (wrap-up in doc 01d)**. The wrap-up there owns the
full close-out: it applies the courtesy credit, logs the case, and ends
the call. When it applies the credit, use the reason
**"firmware mismatch caused service disruption"**.

Do NOT apply the credit or log the case here — the wrap-up does both.
