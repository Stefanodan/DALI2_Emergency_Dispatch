# Project anatomy — what the code does, step by step

An explanation of **every file and every piece of logic**: what it does, why it is written that
way, and how it fits with the rest.

> Companion document to `docs/GAIA.md` (which explains the **why** in analysis and design terms)
> and `docs/USAGE.md` (which explains **how to run it**).

---

## 0. First of all: how DALI2 works

Without this, the agent code is unreadable.

DALI2 is a multi-agent framework on **SWI-Prolog**: agents are separate processes communicating
through Redis, and the language recognises **conventional suffixes** on predicate names.

| Suffix | Name | Meaning |
|---|---|---|
| `eventE(Args) :> Body.` | **External Event** | reacts to a received message. `alarmE(T,W,P)` fires when `alarm(T,W,P)` arrives: the `E` is stripped during the match. |
| `eventI :> Body.` + `internal_event/5` | **Internal Event** | the **proactive** mechanism: the engine runs the body every cycle (or every N seconds). |
| `actionA(Args) :- Body.` | **Action** | an agent action, invoked with `do(action(Args))`; recorded in past memory as `did(...)`. |
| `helper(Head) :- Body.` | **Helper** | utility predicate, invoked with `helper(...)`. |

**Sending a message:** `send(Recipient, Content)` → the recipient fires `ContentE`.
**Logging:** `log("format ~w", [Args])`.

### Three things to know before writing an agent

**1. The guard of an internal event lives at the head of the body.**
The handler takes **no arguments**; variables are bound in the first part of the body, which acts
as the guard: if it fails, the reaction does not fire. Timing configuration lives in
`internal_event/5`.

```prolog
assign_rrtI :>
    believes(urgency(Type, Ward, Patient)),      % <- guard: if it fails, no firing
    \+ believes(rrt_assigned(Patient)),
    \+ believes(waiting_hr(Patient)),
    ...body...
internal_event(assign_rrt, 0, forever, true, forever).
```

`internal_event(Event, Period, Repetition, InitialCond, StopCond)` — `Period` 0 = every cycle,
`N` = every N seconds.

**2. State is made of *beliefs*, and there is a binding rule about writing them.**

```prolog
assert_belief(ward_staff(S))     % adds
retract_belief(ward_staff(_))    % removes
believes(ward_staff(S))          % queries
```

> ⚠️ `assert_belief` **appends and does not deduplicate**; `retract_belief` behaves like
> `retractall`. For every belief representing **a single mutable structure** (`ward_staff/1`,
> `external_hr_request/1`, `lended_hr/1`, `hr_requests/1`), every `assert_belief` **must** be
> preceded by the matching `retract_belief`. Skipping it leaves two beliefs: `believes/1` returns
> the **first (stale)** one → silent corruption. This does not apply to *set*-beliefs
> (`urgency/3`, `emergency_timer/2`, `to_send/3`), where multiple instances are intended.

**3. Helpers must be wrapped in `helper(...)`.**
A bare Prolog clause (`checkRRT(...) :- ...`) is **not loaded** by the loader: it falls into a
catch-all that ignores it (`ignoring unrecognized term`), and base-case facts get mis-registered
as beliefs. The correct form is:

```prolog
helper(checkRRT(RRT, Staff, Needy)) :- helper(checkRRT(RRT, Staff, [], Needy)).
helper(checkRRT([], _, Acc, Acc)) :- !.
helper(checkRRT([K-F | T], Staff, Acc, Needy)) :- ... , helper(checkRRT(T, Staff, NewAcc, Needy)).
```

**Recursion must be wrapped too.** The call from a body is `helper(checkRRT(...))`.

---

## 1. Repository map

```
.
│
├── DALI2 FRAMEWORK (dependency — not modified)
│   ├── src/                     engine: loader.pl, engine.pl, agent_process.pl,
│   │                            redis_comm.pl, communication.pl, blackboard.pl, ai_oracle.pl
│   ├── web/                     web interface (dashboard, log viewer, inspector)
│   ├── RULES.md                 complete DALI2 syntax reference
│   ├── DALI2_FRAMEWORK.md, EXAMPLES.md   framework documentation
│   ├── Dockerfile, docker-compose.yml
│   └── examples/agriculture.pl, emergency.pl, showcase.pl, ...   framework examples
│
├── THIS PROJECT
│   ├── templates/               ← THE AGENT CODE (the only thing you write)
│   │   ├── ward.template.pl
│   │   ├── health_sensor.template.pl
│   │   ├── hr_coordinator.block.pl
│   │   ├── values_simulator.template.pl
│   │   └── logger.block.pl
│   ├── config/wards             ← wards and their staffing
│   ├── config/patients          ← patients and their ward of stay
│   ├── generate.py              ← expands the templates into the final file
│   ├── examples/emergency_hospital.pl   ← GENERATED (do not edit by hand)
│   ├── scripts/compare_metrics.py       ← observational metrics over the logs
│   ├── baseline_dali2.log       ← reference run
│   ├── README.md                ← cover page (GAIA design, configuration, metrics)
│   ├── docs/GAIA.md             ← GAIA analysis and design
│   ├── docs/ARCHITECTURE.md     ← this file
│   └── docs/USAGE.md            ← operational guide
```

---

## 2. The architecture: generator + templates

In DALI2 every agent is declared individually with `:- agent(name, [cycle(1)]).`: there is no
notion of "two instances of the same type". Without a workaround, a ward's logic would have to be
duplicated by hand for every ward, and a sensor's for every patient.

The generator solves that: **the logic is written once in the template**, and only the injected
`believes(...)` lines change.

```
config/wards    ─┐
config/patients ─┼─►  generate.py  ──►  examples/emergency_hospital.pl
templates/*.pl  ─┘                       (all agents, one single file)
```

Practical consequence: **adding a ward = one line in `config/wards` + rerunning the generator**.
No instance file to create, no naming scheme to follow by hand.

### The `%%===BODY===` marker

Every template has a documentation header followed by the `%%===BODY===` line. The generator
emits **only what is below it**. The marker is matched as a **whole line** (exact match) and must
appear **exactly once**: this way a `%%===BODY===` inside a string or a comment can never be
mistaken for the delimiter, and a malformed template fails with an explicit error instead of
producing badly truncated output.

### The placeholders

| Template | Placeholder | Expanded into |
|---|---|---|
| `ward.template.pl` | `{{AGENT_NAME}}`, `{{WARD}}`, `{{STAFF}}` | `ward_cardiology`, `cardiology`, `['Nurses'-4,'Doctors'-2,'Resuscitators'-2]` |
| `health_sensor.template.pl` | `{{AGENT_NAME}}`, `{{WARD}}`, `{{PATIENT}}` | `health_sensor_cardiology_p1`, `cardiology`, `p1` |
| `hr_coordinator.block.pl` | `{{WARDS}}` | `[ward_cardiology, ward_surgery, ...]` |
| `values_simulator.template.pl` | `{{TARGETS}}` | the `believes(sim_hr_target(...))` / `sim_oo_target(...)` facts, one per patient |
| `logger.block.pl` | — | fixed block |

### A ward's two identities

The system explicitly distinguishes two things that are easy to conflate:

```prolog
believes(my_ward(cardiology)).          % SEMANTIC attribute — logging, future triage logic
believes(my_name(ward_cardiology)).     % ROUTING identity — sender/recipient in messages
```

The coordinator's `known_wards` holds **agent names** (`[ward_cardiology, ward_surgery]`), not
ward names: it is a list of recipients. This avoids building names by string manipulation to go
from the semantic attribute to the recipient.

---

## 3. The agents, one by one

With the default configuration the system has **14 agents**: 4 wards, 7 sensors, the coordinator,
the simulator, the logger.

### 3.1 `ward.template.pl` — the ward, the heart of the system

The most complex agent. It plays **two roles in tension**: the one that **asks** for help
(RRTManager) and the one that **lends** it (HRLender).

**State (beliefs):**

| Belief | Content | Kind |
|---|---|---|
| `ward_staff/1` | available staff: `['Nurses'-4,'Doctors'-2,'Resuscitators'-2]` | single mutable structure |
| `rrt_format/1` | constant: `['Nurses'-2,'Doctors'-1,'Resuscitators'-1]` | constant |
| `urgency/3` | open emergencies: `urgency(Type, Ward, Patient)` | set |
| `rrt_assigned/1` | patients with an assigned team | set |
| `waiting_hr/1` | patients **waiting** for external staff | set |
| `external_hr_request/1` | list of the external requests in flight | single mutable structure |
| `emergency_timer/2` | countdown of the emergency duration | set (per patient) |
| `to_restore/6` | external staff to give back | set |
| `lended_hr/1` | wards this ward lent staff to | single mutable structure |

**Main flow:**

```
alarmE(Type, Ward, Patient)                  ← from health_sensor
  └─ \+ believes(urgency(_,_,P))             dedup: only one urgency per patient
     do(def_urgency(...))                    records the urgency
     send(logger, log_event(def_urgency,...))

assign_rrtI                                  ← INTERNAL (guard: urgency with no RRT and not waiting)
  ├─ helper(checkRRT(...))                   is the staff enough?
  ├─ YES → helper(load_rrt(...))             deducts the staff
  │        assert_belief(rrt_assigned(P))    Result = 1
  └─ NO  → assert_belief(waiting_hr(P))      Result = 0
           send(hr_coordinator, human_resource_request(...))

taking_charge_emergencyI                     ← INTERNAL (guard: RRT assigned, no timer)
  ├─ helper(make_healthsensor_name(P, S))    derives health_sensor_<ward>_<patient>
  ├─ send(S, taking_charge_emergency)        the sensor stops alarming
  └─ helper(random_time(T))                  random timer, 0..9 ticks

tickI                                        ← INTERNAL: decrements the timer
  └─ at 0 → do(end_emergency(P))

end_emergencyA(Patient)                      ← ACTION
  ├─ RRT release: EXTERNAL branch (borrowed staff was involved) or INTERNAL
  │     helper(map_diff/map_sum)             arithmetic over key-value maps
  ├─ retract_belief(urgency(_,_,P))          total retract (never fails)
  ├─ send(hr_coordinator, stop_send_req(...))
  ├─ send(Sensor, emergency_handled)         the sensor resumes monitoring
  └─ if to_restore(...) → send(hr_coordinator, human_resource_restitution(...))
```

**The "lender" side** (same agent, different role):

| Event | What it does |
|---|---|
| `on_proposal(lend(...))` | the *call for proposals* arrives: if `checkRRT` says the resources are there, it bids with `propose(bid(Patient, Me, ResidualCapacity))`; otherwise it answers with the FIPA primitive `refuse(...)`. **It commits nothing while bidding** |
| `accept_proposalE(lend(...))` | contest won: **now** it re-checks, deducts the staff and confirms with `human_resource_lending` |
| `reject_proposalE(lend(...))` | contest lost: no resource was committed, nothing to undo |
| `human_resource_replyE/6` | the borrowed staff arrives: `add_external_staff`, leaves `waiting_hr`, assigns the RRT, records `to_restore` |
| `human_resource_restore_wardE/3` | the lent staff comes home: `map_sum` back into the ward staff |

**Helpers (all in `helper/1` form):** `checkRRT/3,4` (deficit), `load_rrt/3` (subtracts the RRT),
`map_diff/3`, `map_sum/3` (map arithmetic), `get_value/4`, `select_needy/2`, `kv_to_need/2`,
`random_time/1`, `add_external_staff/1`, `make_healthsensor_name/2`.

### 3.2 `health_sensor.template.pl` — the detector

One instance per patient. Ward, patient, thresholds and target ward-agent arrive as injected
beliefs: the sensor has no configuration phase of its own.

| Belief / Event | What it does |
|---|---|
| `trashold_hr(180)`, `trashold_o(89)` | the two thresholds |
| `alarm_to(ward_<ward>)` | who to send the alarm to (routing) |
| `patient_taken_in_charge(0/1)` | anti-flooding flag |
| `new_hrE(P, HR)` | if `HR >= 180` **and** not taken in charge → `send(WardAgent, alarm(high_hr, W, P))` |
| `new_ooE(P, OO)` | if `SpO2 < 89` **and** not taken in charge → `send(WardAgent, alarm(low_o2, W, P))` |
| `taking_charge_emergencyE` | the ward took charge → `patient_taken_in_charge(1)` → **stops alarming** |
| `emergency_handledE` | emergency closed → `patient_taken_in_charge(0)` → resumes monitoring |

Alarms are **at-least-once**: the sensor keeps alarming until `taking_charge_emergency` arrives.
Deduplication is the ward's responsibility (`\+ believes(urgency(...))`).

### 3.3 `hr_coordinator.block.pl` — the hospital broker

A singleton. It owns no staff: it **mediates every inter-ward loan** through the **Contract Net
Protocol** (FIPA). Wards do not know one another.

```
1. broadcast(propose(lend(...)))      call for proposals to ALL wards, single round
2. propose(bid(Patient,Ward,Cost))    bid from those who can spare staff      } mandatory
   refuse(lend(Patient,Ward))         refusal from those who cannot           } answer
3. accept_proposal(winner, ...)       award to the best bid
   reject_proposal(losers, ...)       rejection of the others
```

**The correctness point**: a ward **does not deduct staff when it bids**, only when it receives
`accept_proposal`. Otherwise several bidders would commit the same resources at the same time.
The winner re-checks availability before deducting, and if the state changed in the meantime it
answers `refuse` instead of failing silently.

**The cost function** is the ward's **residual capacity** after the hypothetical loan (the sum of
the staff it would have left). The highest bid wins: the least impacted ward.

**Central data structure:**

```prolog
believes(hr_requests([ ward_surgery-[p2-['Nurses'-2,'Doctors'-1]], ... ])).
```

A list of `Ward-[Patient-Deficit, ...]`, where `Ward` is an **agent name**. It is a **single
mutable structure belief** with **only 4 write sites** (`requestE`, `lendingE`, `restitutionE`,
`stop_send_reqE`), all of them with `retract_belief` immediately before `assert_belief`.

| Event | What it does |
|---|---|
| `human_resource_requestE/8` | records the request in `hr_requests`, then `do(open_cfp(...))` |
| `open_cfpA/5` | **ACTION**: clears the previous contest state and fires the `broadcast(propose(lend(...)))` |
| `on_proposal(bid(...))` | collects a ward's bid (belief `bid/3`) |
| `refuseE/1` | explicit refusal from a ward: recorded, the ward is out of the contest |
| `cfp_deadlineI` | **INTERNAL**: decrements `cfp_open`; at expiry it sorts the bids, sends `accept_proposal` to the best and `reject_proposal` to the others. If there are no bids → backoff |
| `award_timeoutI` | **INTERNAL**: if the winner does not confirm the loan within 5 ticks, it reopens the contest |
| `timeout_tickI` | **INTERNAL**: backoff; at expiry it **reopens the contest** for the still-pending request |
| `human_resource_lendingE/3` | the winner confirmed → **removes the entry from `hr_requests`**, forwards `human_resource_reply` to the requester and waits for the ack |
| `agreeE/1` | ack from the requester (`agree(hr_received(P))`): the staff arrived, stop the resend timer |
| `reply_timeoutI` | **INTERNAL**: if the ack never arrives, it resends the reply; once the attempts are exhausted it gives the staff back (no loss, no hanging patient) |
| `human_resource_restitutionE/6` | the requester gives back → forwards `human_resource_restore_ward` to the lender |
| `stop_send_reqE/2` | the ward no longer needs help → cancels the pending request for **that** `(ward, patient)` |

**Communication filter.** The coordinator declares `told/3` rules with **priorities**: help
requests (100) come before loan confirmations (90), then bids and refusals (80), then
restitutions (70) and administration (60). The engine sorts the inbound queue accordingly.

**Helpers:** `select_needy/2`, `get_value/4`, `reject_losers/3` (sends `reject_proposal` to every
bidder except the winner).

### 3.4 `values_simulator.template.pl` — the event generator

A singleton. It is the "engine" keeping the system alive: **two separate internal events**, one
per vital sign, each with its own rotation and **a single message per firing**, on staggered
periods.

```prolog
send_random_hrI :>  ... send(S, new_hr(P, HR)) ...
internal_event(send_random_hr, 3, forever, true, forever).

send_random_ooI :>  ... send(S, new_oo(P, OO)) ...
internal_event(send_random_oo, 4, forever, true, forever).

helper(random_hr(HR)) :- random(NUM), HR is 60 + integer(NUM * 141).   % 60..200
helper(random_oo(OO)) :- random(NUM), OO is 84 + integer(NUM * 10).    % 84..93
```

**Round-robin**: the first `sim_hr_target` is served and then re-queued (`retract_belief` +
`assert_belief`), so the rotation covers all patients. It is the natural adaptation to the
"an internal event fires once per cycle" semantics (see §9).

**A note on probabilities** (it explains the emergency mix): an HR threshold of 180 over a 60–200
range → ~15% critical values; an SpO2 threshold of <89 over an 84–93 range → ~50%. The system
therefore sees many more desaturations than tachycardias (measured: ~72% `low_o2` / ~28%
`high_hr`).

### 3.5 `logger.block.pl` — the registry

A passive singleton with a single interface:

```prolog
informE(log_event(Type, Source, Data)) :>
    log("LOG [~w] from ~w: ~w", [Type, Source, Data]).
```

Events arrive through the FIPA primitive `inform`, not as generic messages.

> ⚠️ This is a **minimal** version: it records events into the framework's unified log, without
> producing a formatted, human-readable journal. Metrics are extracted from the *ward* logs (see
> `scripts/compare_metrics.py`).

---

## 4. Configuration files

They are read by the **generator**, not by the agents.

### `config/wards`
```prolog
ward(cardiology, [4, 2, 2]).    % nurses, doctors, resuscitators
ward(surgery,    [2, 1, 1]).
ward(icu,        [4, 2, 2]).
ward(pediatrics, [2, 1, 1]).
```
From this the generator derives: one ward block per line, each one's `{{STAFF}}` (converted into
`['Nurses'-4,'Doctors'-2,'Resuscitators'-2]`) and the coordinator's `{{WARDS}}` list.

### `config/patients`
```prolog
patient(p1, cardiology).   patient(p3, cardiology).
patient(p2, surgery).      patient(p5, surgery).
patient(p4, icu).
patient(p6, pediatrics).   patient(p7, pediatrics).
```
From this: one `health_sensor` block per line and the `values_simulator` targets.

The generator **validates** that every patient belongs to a declared ward, and fails with an
explicit error otherwise.

---

## 5. `generate.py` — the generator

It contains **no DALI logic**: only parsing, placeholder substitution and
expansion/concatenation. To change an agent's behaviour you edit the **template**, never the
generator.

Sequence:

1. reads `config/wards` and `config/patients` (skipping blank lines and `%` comments, one regex
   per line, **ordered lists** → determinism)
2. validates that every patient has an existing ward
3. emits the "GENERATED FILE — do not edit by hand" header
4. one **ward** block per line of `wards` (file order)
5. one **health_sensor** block per line of `patients` (file order)
6. the **hr_coordinator** block with `{{WARDS}}` expanded
7. the **values_simulator** block with every patient's targets
8. the **logger** block
9. writes `examples/emergency_hospital.pl`

**Deterministic**: same input → byte-identical output (no dictionary influences the emission
order).

---

## 6. `scripts/compare_metrics.py` — the metrics

The system is asynchronous and non-deterministic: there are no unit tests, verification is
**observational on the log**. The script extracts:

| Metric | How |
|---|---|
| (a) latency `New urgency` → `taken in charge` | pairs each urgency with the next taking-in-charge of the same patient; separates **internal** cases from those **with a loan** (is there an HR request for that patient inside the window?) |
| (b) OR-S1 conservation | per-ward baseline **inferred from the log** (max component by component); violated if negative components appear **or** if a ward never returns to its baseline |
| (c) loan cycles | counts `HR lended` and `HR restitution`; flags them if unbalanced |
| (d) patients hanging in `waiting_hr` | keeps a per-ward set (add/remove) and looks at what is left at the end of the run — **must be 0** |
| (e) emergency mix | type of each created urgency (`high_hr` / `low_o2`) |

Usage:
```sh
python scripts/compare_metrics.py baseline_dali2.log                  # a single log
python scripts/compare_metrics.py baseline_dali2.log new_run.log      # side-by-side comparison
```

> ⚠️ The regexes are **coupled to the text of the `log(...)` messages** in the templates.
> Changing a message without updating the matching regex makes the metric silently read zero.

---

## 7. The life cycle of an emergency (end-to-end)

```
values_simulator                      generates new_hr(p2, 195)
        │  send
        ▼
health_sensor_surgery_p2              195 >= 180 → alarm (if not already taken in charge)
        │  alarm(high_hr, surgery, p2)
        ▼
ward_surgery                          alarmE → def_urgency → logger
        │
        ├── checkRRT: is the staff enough?
        │
        ├── YES ─► load_rrt ─► taking_charge_emergency ─► timer ─► end_emergency
        │
        └── NO ─► waiting_hr(p2)
                  │  human_resource_request(2,1,1, ward_surgery, p2)
                  ▼
           hr_coordinator             broadcast(propose(lend(...))) to ALL wards (Contract Net)
                  │  propose(lend(p2, ward_surgery, 2,1,1))
                  ▼
           every ward                 propose(bid(p2, Me, residual_capacity))  or  refuse(lend(...))
                  │  (nobody deducts staff while bidding)
                  ▼
           hr_coordinator             at the deadline: accept_proposal to the best, reject_proposal to the others
                  │  accept_proposal(lend(p2, ward_surgery, 2,1,1))
                  ▼
           ward_cardiology (winner)   NOW it deducts its staff → human_resource_lending(p2, ...)
                  │  human_resource_lending(p2, ward_surgery, ward_cardiology)
                  ▼
           hr_coordinator             removes the entry from hr_requests (at the LOAN)
                  │  human_resource_reply(2,1,1, ...)
                  ▼
           ward_surgery               add_external_staff → agree(hr_received) → RRT assigned → timer → end_emergency
                  │  human_resource_restitution(...)
                  ▼
           hr_coordinator
                  │  human_resource_restore_ward(2,1,1)
                  ▼
           ward_cardiology            staff restored to 4/2/2

           (every transition is notified to the logger)
```

---

## 8. The invariants the code must respect

These are not niceties: they are the points where a mistake produces **silent corruption**,
because in Prolog a clause that fails halfway leaves the already-executed effects behind and does
not complain.

| Invariant | Where it lives | What it guarantees |
|---|---|---|
| **retract before assert** on single-structure beliefs | `ward_staff`, `external_hr_request`, `lended_hr` (ward); `hr_requests` (coordinator, 4 sites) | `believes/1` never returns a stale value |
| **an answer is always emitted** by the lender | `ward` → `on_proposal(lend(...))`, `else` branch | every ward answers the *cfp* with a bid or a refusal: the broker never waits on a pointless timeout (**OR-L2**) |
| **no resource committed while bidding** | `ward` → `on_proposal` vs `accept_proposalE` | several bidders cannot commit the same resources; only the winner deducts |
| **`New_global` at global level** | `coordinator` → `restitutionE`, `stop_send_reqE` | a restitution does not wipe the pending requests of other wards |
| **entry removed at the loan** | `coordinator` → `lendingE` | a served request does not linger among the pending ones |
| **contest state cleared at opening** | `coordinator` → `open_cfpA` | bids from earlier contests do not pollute the new one |
| **explicit guard** on `to_restore` | `ward` → `end_emergencyA` | no halfway failure after the `retract`s |
| **total retract** on `urgency(_,_,P)` | `ward` → `end_emergencyA` | closing does not depend on a query that might fail |
| **guaranteed reopening** | `coordinator` → `award_timeoutI`, `timeout_tickI` | neither an empty contest nor a winner who never confirms leaves the request hanging |

---

## 9. Known limits

**Internal events fire once per cycle → serialisation under concurrent load.** The engine runs
the body of every internal event **only once per cycle**, stopping at the first solution of the
guard. So `assign_rrt` assigns one RRT per cycle and `tickI` decrements one timer per cycle
(timers advance round-robin). No leak, freeze or starvation: it is a throughput limit, not a
correctness one. Discussed in `docs/GAIA.md §10`.

**Minimal logger** (see §3.5): events end up in the unified log, without a formatted journal.

**Internal latency at the resolution floor**: log timestamps have 1-second granularity, and
urgency → taking in charge happens within the same second. Improvements on *internal* latency
would not be measurable with this instrument.
