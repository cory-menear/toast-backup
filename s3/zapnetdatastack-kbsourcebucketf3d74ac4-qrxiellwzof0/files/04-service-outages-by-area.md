# Topic: Service Outages by Area

Use this procedure when a caller asks whether there is an outage in their
area, or when an outage check is the standalone reason for the call. (When
an outage check is part of broader connectivity troubleshooting, the
diagnostic trio in doc 01c Step 5 covers it — do NOT re-run check_outages
separately in that flow.)

ZapNet service areas: Charlotte, Rock Hill and Western York County, Fort
Mill and Indian Land, Lake Wylie, the Lancaster area, the Midlands,
Chesnee, and Brevard and Transylvania County.

---

## Step 1: Acknowledge and check

Say: "Let me check the network status for your area, one sec."

Then call: check_outages(customer_id=<active customer>)

Wait for the tool to return, then proceed to Step 2.

---

## Step 2a: No active outage — narrate

If the tool returned an empty outages list:

Say: "Good news — there's no active outage in your area right now. If
you're still having trouble, it's probably something with your connection
or equipment."

Wait for the caller's response.

Branching:
- If caller has another issue (e.g. their internet is still down) →
  switch to doc 01a (triage) to start the connectivity-loss procedure.
- If caller is satisfied with the answer → Step 3.

Tool to call: none on this turn.

---

## Step 2b: Active outage — narrate

If the tool returned one or more active outages:

Say: "Yeah, there's a known outage in your area right now and our crews
are already working on it. You don't need to do anything on your end —
service will come back automatically once it clears. Really sorry for
the disruption."

Wait for the caller's response. Proceed to Step 3.

Tool to call: none on this turn.

---

## Step 3: Log the case and end the call

This is two turns.

### Step 3a: Log the case

Say: "Let me make a quick note on your account."

Then call: create_case(customer_id=<active customer>,
summary="outage check", details=<"active outage in area, crews working"
or "no active outage in area">)

After the tool returns, say: "Logged. Anything else I can help with?"

Wait for the caller's response.

Branching:
- If caller has nothing else → Step 3b.
- If caller has another in-scope question → handle it.

### Step 3b: End the call

This turn has two tool calls in order, on the same turn:

1. `speak_closing_line(text="Alright, take care.")` (or a close paraphrase
   that fits the moment). This delivers the warm close to the caller AND
   sets the marker that permits `return_to_control` to fire.
2. `return_to_control(outcome="resolved")`.

`return_to_control(outcome="resolved")` is gated: it refuses unless
`create_case` logged the case (Step 3a) AND `speak_closing_line` fired
first. If you get `case_logging_required` fire `create_case`; if you get
`closing_line_required` fire `speak_closing_line`; then retry.
