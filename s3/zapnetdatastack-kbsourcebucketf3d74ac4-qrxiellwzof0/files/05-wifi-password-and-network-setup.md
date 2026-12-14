# Topic: WiFi Password and Network Setup

Use this procedure when a caller wants to change their WiFi password or
set up their wireless network name. Applies to ZapNet-supported Arris
router and modem models.

Each step is one conversational beat. Wait between steps for the caller
to report back.

---

## Step 1: Connect to the router

Say: "First, make sure the device you're using is connected to your
ZapNet router — either over WiFi or with an Ethernet cable straight into
the router. Are you connected?"

Wait for the caller's response.

Branching:
- If yes → Step 2.
- If no → help them connect, then ask again.

Tool to call: none.

---

## Step 2: Open the router settings page

Say: "Open a web browser and type 192.168.0.1 into the address bar. You
should see a login screen asking for a username and password — those are
printed on the label on the bottom of the router itself."

Wait for the caller's response.

Branching:
- If caller reached the login screen and signed in → Step 3.
- If caller cannot reach the login screen → ask them to confirm they're
  on the correct network, then have them try again. If still no luck →
  Step 5 (escalation).
- If caller cannot sign in with the label credentials → the admin
  password may have been changed. Go to Step 5 (escalation) so a
  specialist can reset it.

Tool to call: none.

---

## Step 3: Open the wireless settings

Say: "Once you're signed in, look for the Connection section, then the
WiFi section inside it. You'll see two networks — a 2.4 GHz one and a
5 GHz one. 2.4 GHz is for older devices, 5 GHz is for newer ones."

Wait for the caller's response. Proceed to Step 4 once they're in.

Tool to call: none.

---

## Step 4: Change the password

Say: "Click the edit option for the network you want to change. In the
password field, type the new WiFi password. There might be a CAPTCHA to
complete, then hit save."

Then add: "Heads up — once you change the password, every device that
was connected to that WiFi will be disconnected, and you'll need to
reconnect each one with the new password. And if you have ZapNet
Security, that panel may also need to be reconnected separately."

Wait for the caller's response.

Branching:
- If password changed successfully → Step 4b.
- If caller hit a problem (couldn't save, didn't work) → Step 5
  (escalation).

Tool to call: none.

---

## Step 4b: Confirm

Say: "Nice, that should be all set. Anything else you need?"

Wait for the caller's response.

Branching:
- If caller has nothing else → Step 4c.
- If caller has another in-scope question → handle it.

### Step 4c: Log the case and close

This turn closes the call. In order:

1. Say: "Let me log this on your account."
2. Call: create_case(customer_id=<active customer>, summary="wifi
   password change", details="caller updated wifi password via router
   admin")
3. `speak_closing_line(text="All set. Take care.")` (or a close paraphrase).
   This delivers the close to the caller AND sets the marker that permits
   `return_to_control` to fire.
4. `return_to_control(outcome="resolved")`.

`return_to_control(outcome="resolved")` is gated: it refuses unless
`create_case` logged the case AND `speak_closing_line` fired first. If you
get `case_logging_required` fire `create_case`; if you get
`closing_line_required` fire `speak_closing_line`; then retry.

---

## Step 5: Escalation

This step is ONE beat — speak-then-transfer on the same turn. In order:

1. `speak_closing_line(text="Looks like the admin side of this needs a
   specialist — let me get you over to someone who can reset it for you.
   Hold on just a sec.")` (or a close paraphrase). This delivers the
   handoff line AND sets the marker that permits `return_to_control` to
   fire.
2. `return_to_control(outcome="escalated")`.

`return_to_control` refuses without the `speak_closing_line` marker
(`closing_line_required`). Do NOT call `create_case` on the escalation
path — the downstream specialist owns the record.
