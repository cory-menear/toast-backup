# Topic: Broadband Light Blinking Red — Wrap-up and Escalation (Steps 9–10)

Enter Step 9 when the issue has been resolved by any branch (caller-guided
power cycle, cable reseat, remote reset, or remote firmware update). Enter
Step 10 when no branch resolved the issue.

Step 9 is the single source of truth for the resolved wrap-up. Every
resolved branch ends here — whether or not a back-office fix ran, and
whether or not a credit applies. Do NOT apply credit or log the case in
the upstream branch docs; this is where both happen.

---

## Step 9: Wrap up and end the call

This is **two turns**:
- **Step 9a** — apply credit (if eligible), log the case, ask "anything
  else?" — all on ONE turn.
- **Step 9b** — the warm close, on the next turn after the caller says
  there's nothing else.

### Step 9a: Credit (if eligible), log the case, ask if there's anything else

Do these on ONE turn, in this order:

1. **Credit — only on a back-office-fix path.** If the call was resolved
   by a remote reset (01b Step 4d) or a firmware push (01c Step 8), apply
   the courtesy credit now:
   `apply_account_credit(customer_id=<active customer>, reason=<the reason
   the branch handed you — "service disruption resolved by remote reset"
   or "firmware mismatch caused service disruption">)`.
   The tool returns a `say_to_caller` credit line that is delivered to the
   caller automatically — do NOT speak or restate the credit amount
   yourself.
   **Skip this step entirely** on paths that resolved with no back-office
   fix (caller-side power cycle in 01b Step 2, cable reseat in 01b Step 3,
   or an outage with no on-device fix) — those get no credit.

2. **Log the case (always).**
   `create_case(customer_id=<active customer>, summary=<one-line summary>,
   details=<short narrative of how it was resolved>)`.
   Examples:
   - summary="internet down, blinking red light",
     details="resolved by remote firmware update"
   - summary="internet down, blinking red light",
     details="resolved by remote router reset"
   - summary="internet down, blinking red light",
     details="resolved by guided power cycle"

3. **Speak ONE wrap-up line and end the turn.** After the tools have
   fired, say: "I've made a note on your account. Is there anything else I
   can help you with?" (On a credit path the credit line is already shown
   above it; this line stands on its own and reads naturally either way.)

Then wait for the caller's response.

**Why the order matters.** `create_case` must fire BEFORE you ask
"anything else?" — `return_to_control(outcome="resolved")` is gated and
will refuse with `{"error": "case_logging_required", ...}` if the case
was never logged. Logging first means the question is just the close-out
flourish, not a step that can be skipped.

Branching on the caller's response:
- If caller has nothing else → Step 9b.
- If caller has another in-scope question → handle it; return to 9b when
  done.
- If caller asks for a human → on the SAME turn, fire all three in
  order: (a) `request_human_transfer(reason=<short reason>)`, (b)
  `speak_closing_line(text="No problem, let me get you over to one of
  our specialists right now. Hold on just a sec.")` (or a close
  paraphrase that fits the moment), (c)
  `return_to_control(outcome="caller_requested_human")`.

### Step 9b: End the call

This turn has two tool calls in order, on the same turn:

1. `speak_closing_line(text="Great, glad we got you back online. Take
   care!")` (or a close paraphrase that fits the moment). This is the
   warm short close. The tool delivers the line to the caller AND sets the
   structural marker that permits `return_to_control` to fire.
2. `return_to_control(outcome="resolved")`.

**Two structural gates on `return_to_control(outcome="resolved")`:**
- **Case-logging gate** — refuses with
  `{"error": "case_logging_required", ...}` unless `create_case` logged
  the case earlier on this call (Step 9a). Recovery: fire `create_case`,
  then retry.
- **Closing-line gate** — refuses with
  `{"error": "closing_line_required", "say_to_caller": "...", ...}` unless
  `speak_closing_line` fired first on this turn. Recovery: fire
  `speak_closing_line` with the suggested text, then retry on the same
  turn.

---

## Step 10: Escalation

Enter Step 10 when the procedure cannot resolve the issue on this call —
typically because a back-office fix (reset or firmware push) ran but the
caller reports it did not work.

This step is ONE conversational beat — record-then-speak-then-transfer
all on the same turn. On this turn, do all of these in this order, then
end your turn:

1. **If you got here from a failed back-office fix** (caller said the
   reset or firmware push did not work), call:
   `report_fix_did_not_work(detail=<what the caller said is still
   wrong>)`. Skip this sub-step if you're escalating for some other
   reason (e.g. diagnostics all clean but caller still has no internet).

2. **Speak the handoff line via `speak_closing_line`.** Fire:
   `speak_closing_line(text="I've tried what I can do remotely, but it's
   not coming back up. Let me get you to one of our specialists who can
   take it from here — they might schedule a technician to come out.
   Hold on just a sec.")` (or a close paraphrase that fits the moment).
   This tool emits the text to the caller AND sets the structural
   marker that permits `return_to_control` to fire.

3. **Then call:** `return_to_control(outcome="escalated")`.

**On this turn, in order:** (a) `report_fix_did_not_work` if applicable
→ (b) `speak_closing_line` with the handoff text → (c)
`return_to_control`. All on the same turn. The `speak_closing_line`
call is REQUIRED — `return_to_control` refuses without it and the
session does not end. This is the structural guarantee against the
"caller left hanging" failure mode.

**Do NOT call `create_case` on the escalation path.** `create_case` is
Step 9a, which is the resolved-issue path. On escalation, the
downstream specialist takes responsibility for any case record; you do
not log one yourself. If you find yourself about to call `create_case`
in Step 10, stop — that means you have confused the resolved path with
the escalation path.

Do NOT promise a specific fix, a specific timeframe, or an appointment —
those are decided by the specialist. Do NOT tell the caller to call back
or dial another number; you are routing them to the next stage of
support.
