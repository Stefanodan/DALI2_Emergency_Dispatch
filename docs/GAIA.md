# docs/GAIA.md — GAIA analysis and design of the system

The methodological document of the system: **Environmental Model**, **Organizational Rules**,
**Interactions Model**, **Agent Model** and **Services Model**. `README.md` carries the summary
(Roles model, Event/Action table, Acquaintance model); the full analysis is here.

Reference: M. Wooldridge, N. R. Jennings, D. Kinny, *The Gaia Methodology for Agent-Oriented
Analysis and Design*, Autonomous Agents and Multi-Agent Systems 3(3), 2000; and the extension
F. Zambonelli, N. R. Jennings, M. Wooldridge, *Developing Multiagent Systems: The Gaia
Methodology*, TOSEM 12(3), 2003 (the source of the *Environmental Model* and the *Organizational
Rules*).

---

## 0. Preliminary methodological note

**Organizational Rules** are a construct of **GAIA v2** (Zambonelli et al., 2003), absent from the
2000 version of GAIA. This document therefore adopts GAIA v2, today's standard version, which
adds:

| | GAIA 2000 | GAIA v2 (2003) |
|---|---|---|
| **Analysis** | Roles model, Interactions model | + Environmental model, + Organizational rules, + *preliminary* models |
| **Design** | Agent model, Services model, Acquaintance model | + Organizational structure |

### Notational conventions

- **Protocols**: `ProtocolName` (monospace) — interactions between different roles
- *Activities*: *ActivityName* (italics) — computations internal to a role, no interaction
- **Liveness** expression operators:
  `x.y` sequence · `x|y` alternative · `x*` zero or more · `x+` one or more ·
  `xω` infinitely often · `[x]` optional · `x||y` parallel

---

## 1. Requirements statement

> In a hospital, the vital signs of admitted patients are monitored continuously.
> When a critical threshold is crossed, a **Rapid Rescue Team (RRT)** made of the ward's medical
> staff must be formed and sent to the patient's bed.
> If the ward does not have enough staff, it must be able to **borrow** it from another ward
> through a hospital coordinator, and give it back once the emergency is over.
> **System goal: minimise the latency between the onset of an emergency and its being taken in
> charge**, without ever leaving a ward below its minimum resources.

---

## 2. Environmental Model

GAIA v2 requires the environment to be modelled as a set of **abstract resources**, with the
access rights granted to the roles (`reads` / `changes`).

| Resource | Type | Description | Counterpart in the system |
|---|---|---|---|
| `vital_signs(Patient, Type, Value)` | perception | continuous stream of vital signs | messages `new_hr/2`, `new_oo/2` |
| `ward_registry(Ward, Staff)` | read | wards and their staffing | `config/wards` (injected as a belief) |
| `patient_registry(Patient, Ward)` | read | patients and their ward of stay | `config/patients` (injected as a belief) |
| `staff_pool(Ward)` | read/write | staff **currently available** in a ward | belief `ward_staff/1` |
| `event_log` | write | chronological register of system events | agent `logger` (`log_event/3`) |

**Critical note.** `staff_pool` is a **shared and consumable** resource: it is the only source of
conflict in the system. Inter-ward lending is, in GAIA terms, a **negotiation over access to a
scarce resource**. The organizational rules of section 4 follow from this observation.

---

## 3. Preliminary Roles Model — and the refinement of the `Ward` role

A one-to-one correspondence between roles and agent types would be a methodological weakness:
**it would conflate the role with the agent**.

In GAIA roles are identified from **responsibilities**, not from software entities. Applying that
criterion, the `ward` agent turns out to play **two distinct and potentially conflicting roles**:

| Role | Responsibility | Perspective |
|---|---|---|
| **RRTManager** | ensure that every emergency in *its own* ward receives an RRT as fast as possible | **requester**: wants resources |
| **HRLender** | hand staff over to other wards *without compromising its own operational safety* | **lender**: protects resources |

The two roles have **opposite goals** and compete over the same resource (`staff_pool`). The fact
that they are embodied in the same agent is a *design* choice (Agent Model), not an *analysis*
one. Keeping them separate makes the trade-off explicit and paves the way for more sophisticated
lending policies (cost, utility, reputation).

### List of roles

| Role | Agent playing it | Cardinality |
|---|---|---|
| **VitalSignGenerator** | `values_simulator` | 1 |
| **HealthMonitor** | `health_sensor` | 1 per patient (*n*) |
| **RRTManager** | `ward` | 1 per ward (*m*) |
| **HRLender** | `ward` | 1 per ward (*m*) |
| **HRBroker** | `hr_coordinator` | 1 |
| **EventRecorder** | `logger` | 1 |

---

## 4. Organizational Rules

Organizational rules are **global** constraints that no single role can guarantee on its own and
that the organisation as a whole must respect. They split into **safety** (invariants, "it must
never happen that…") and **liveness** (progress, "sooner or later it must happen that…").

### Safety rules

| ID | Rule | Current status |
|---|---|---|
| **OR-S1** | **Staff conservation.** The sum of the staff across all wards, including the staff on loan and the staff engaged in an RRT, is constant over time. No resource can be created or destroyed. | ✅ verified on the log (staff always returns to 4/2/2) — it stays **fragile**: a halfway failure of `end_emergencyA` would violate it silently |
| **OR-S2** | **Guaranteed restitution.** Borrowed staff must be returned to the lending ward by the time the emergency it was requested for is closed. | ✅ implemented (`to_restore/6` → `human_resource_restitution`) |
| **OR-S3** | **RRT uniqueness.** A patient cannot have more than one RRT assigned at the same time. | ✅ guaranteed by the `patient_taken_in_charge(1)` block in the `HealthMonitor` |

### Liveness rules

| ID | Rule | Current status |
|---|---|---|
| **OR-L1** | **Coverage.** Every detected emergency is sooner or later taken in charge. | ⚠️ guaranteed only *probabilistically*: if no ward has resources, `HRBroker` restarts the round indefinitely, with no escalation and no declared failure |
| **OR-L2** | **Loan termination.** Every lending request ends in a loan or in an explicit refusal. | ✅ **implemented**: in the Contract Net every ward is required to answer the `cfp` with `propose(bid(...))` or `refuse(...)`. If nobody bids, the broker arms a backoff and reopens the contest; if the winner does not confirm, `awaiting_lending` reopens it |
| **OR-L3** | **Observability.** Every relevant state transition is recorded in the `event_log`. | ✅ implemented |
| **OR-L4** | **Latency minimisation.** The time between detection and taking in charge must tend to the minimum compatible with the available resources. | ✅ **improved**: the Contract Net queries all wards in **a single round** instead of sequentially, so latency does not grow with the number of wards. Measured externally with `scripts/compare_metrics.py` |

> **OR-L1** is the formal justification of the extension proposed in §9: it is not a debatable
> "improvement", it is a **documented limit** that the GAIA analysis makes explicit. **OR-L2** and
> **OR-L4** were satisfied by the Contract Net (§5).

---

## 5. Interactions Model

Every protocol is described with the GAIA *protocol definition*:
**purpose · initiator · responder · inputs · outputs · processing**.

---

### `MonitorVitals`

| | |
|---|---|
| **Purpose** | Deliver a new vital-sign reading to the patient's monitor |
| **Initiator** | VitalSignGenerator |
| **Responder** | HealthMonitor |
| **Inputs** | `Patient`, `Type ∈ {hr, spo2}`, `Value` |
| **Outputs** | — |
| **Processing** | The generator picks a patient from the registry, produces a value, and routes it to the competent monitor deriving its name from the (ward, patient) pair. No answer expected. |

*Implementation*: `send(health_sensor_W_P, new_hr(P,HR))` → `new_hrE/2`

---

### `EmergencyAlarm`

| | |
|---|---|
| **Purpose** | Signal to the ward that a patient crossed a critical threshold and needs an RRT |
| **Initiator** | HealthMonitor |
| **Responder** | RRTManager |
| **Inputs** | `EmergencyType ∈ {high_hr, low_o2}`, `Ward`, `Patient` |
| **Outputs** | — (the outcome is communicated with `TakeInCharge`) |
| **Processing** | The monitor compares the value with the threshold (`hr ≥ 180`, `spo2 < 89`). It raises the alarm **only if** the patient is not already taken in charge. The ward records the urgency and notifies the EventRecorder. The alarm is **repeated** until `TakeInCharge` arrives: it is therefore *at-least-once*, and deduplication is the ward's responsibility. |

*Implementation*: `new_hrE/2` → `alarm(TP,WR,PT)` → `alarmE/3` → `def_urgencyA`

---

### `TakeInCharge`

| | |
|---|---|
| **Purpose** | Notify the monitor that the emergency has been taken in charge, suspending the alarms |
| **Initiator** | RRTManager |
| **Responder** | HealthMonitor |
| **Inputs** | `Patient`, `Ward` |
| **Outputs** | `patient_taken_in_charge = 1` at the monitor |
| **Processing** | Sent **after** the RRT has actually been assigned. The monitor stops alarming for that patient. It is the mechanism that prevents the avalanche of duplicated alarms. |

---

### `EmergencyClosure`

| | |
|---|---|
| **Purpose** | Declare the emergency over, release the RRT and re-enable monitoring |
| **Initiator** | RRTManager |
| **Responder** | HealthMonitor (+ EventRecorder) |
| **Inputs** | `Patient` |
| **Outputs** | `staff_pool` increased by the RRT; `patient_taken_in_charge = 0` |
| **Processing** | When the emergency timer expires the ward releases the RRT back into its staff, notifies the monitor and, **if the RRT included external staff**, starts `HRRestitution`. |

---

### `HRRequest`

| | |
|---|---|
| **Purpose** | Ask the hospital coordinator for the staff missing to form an RRT |
| **Initiator** | RRTManager |
| **Responder** | HRBroker |
| **Inputs** | `Nurses`, `Doctors`, `Resuscitators` (the **deficit**, not the whole RRT), `RequestingWard`, `Patient` |
| **Outputs** | Request recorded at the broker |
| **Processing** | The ward computes the deficit (`checkRRT`), puts the patient in `waiting_hr` and delegates. **The requester does not know the other wards**: mediation is total. |

---

### `CallForProposals` *(Contract Net Protocol, FIPA)*

| | |
|---|---|
| **Purpose** | Find, **among all wards simultaneously**, the one that can hand over the requested staff with the least impact on its own operations |
| **Initiator** | HRBroker |
| **Responder** | HRLender (*broadcast*, all wards) |
| **Inputs** | `Patient`, `RequestingWard`, `Nurses`, `Doctors`, `Resuscitators` |
| **Outputs** | a set of bids (`propose(bid(...))`) and refusals (`refuse(...)`); award to the best one |
| **Processing** | The broker emits `broadcast(propose(lend(Patient, ReqWard, N, D, R)))`: the FIPA primitive `propose` fires the `on_proposal` handler in **every** ward. Each ward evaluates with `checkRRT` and answers **mandatorily**: `propose(bid(Patient, Me, Cost))` if it can spare the staff, `refuse(lend(Patient, Me))` otherwise. **No resource is committed while bidding.** At the deadline (`cfp_open`, 3 ticks) the broker sorts the bids and sends `accept_proposal` to the winner and `reject_proposal` to all the others. Only the winner, having received the `accept_proposal`, re-checks availability and **deducts** the staff. |
| **Cost function** | The bid is the ward's **residual capacity** after the hypothetical loan (the sum of the staff it would have left). The highest bid wins: the least impacted ward — so the lender that would be emptied the most loses the contest. |
| **Guarantees** | **OR-L2**: every ward always answers, with a bid or an explicit refusal. If nobody bids, the broker arms a backoff and reopens the contest. If the winner does not confirm within `awaiting_lending` (5 ticks), the contest is reopened. |

*Implementation*: `open_cfpA` → `broadcast(propose(lend(...)))` → `on_proposal(lend(...))` in the
wards → `on_proposal(bid(...))` / `refuseE` in the broker → `cfp_deadlineI` → `accept_proposal` /
`reject_proposal` → `accept_proposalE` in the winner

---

### `HRRefuse`

| | |
|---|---|
| **Purpose** | Explicitly tell the broker that the ward **cannot** hand over the requested staff |
| **Initiator** | HRLender |
| **Responder** | HRBroker |
| **Inputs** | `Patient`, `LendingWard` |
| **Outputs** | the ward is excluded from the running contest; if nobody bids, the broker moves to the backoff |
| **Processing** | Emitted with the FIPA primitive `refuse(lend(Patient, Me))` from the `else` branch of the evaluation in `on_proposal`, and also by a winner that, at `accept_proposal` time, no longer has the resources (state changed in the meantime). It realises **OR-L2**. |

*Implementation*: `on_proposal(lend(...))` (else branch) → `refuseE` in the broker → `LogEvent`

---

### `HRLending`

| | |
|---|---|
| **Purpose** | Communicate the handover of the staff |
| **Initiator** | HRLender |
| **Responder** | HRBroker → (forwarding) → RRTManager |
| **Inputs** | `Nurses`, `Doctors`, `Resuscitators`, `RequestingWard`, `LendingWard`, `Patient` |
| **Outputs** | `staff_pool(LendingWard)` decreased; `staff_pool(RequestingWard)` increased |
| **Processing** | The lender checks availability (`checkRRT`), **immediately deducts** the staff from its own pool and answers. The broker cancels the pending timers and forwards `human_resource_reply` to the requester, which leaves `waiting_hr` and assigns the RRT. The transfer is **two-hop**, always mediated. |

---

### `HRRestitution`

| | |
|---|---|
| **Purpose** | Give back the borrowed staff once the emergency is over |
| **Initiator** | RRTManager (former requester) |
| **Responder** | HRBroker → (forwarding) → HRLender |
| **Inputs** | `Nurses`, `Doctors`, `Resuscitators`, `Patient`, `RequestingWard`, `LendingWard` |
| **Outputs** | `staff_pool(LendingWard)` restored |
| **Processing** | Triggered by `EmergencyClosure` when a `to_restore/6` exists for that patient. The lender reintegrates the staff (`map_sum`). It guarantees **OR-S2** and, with it, **OR-S1**. |

---

### `CancelRequest`

| | |
|---|---|
| **Purpose** | Cancel the pending requests when the ward no longer needs help |
| **Initiator** | RRTManager |
| **Responder** | HRBroker |
| **Inputs** | `Ward`, `Patient` |
| **Outputs** | The pending request for that `(Ward, Patient)` removed |
| **Processing** | Needed because the ward may solve the emergency on its own (e.g. internal resources free up) while the broker is still looking for a lender. `sended_req/2` is indexed by `(Ward, Patient)`, and `stop_send_reqE(Ward, Patient)` removes **only** that patient's entry — no risk of cancelling a concurrent request from the same ward. |

---

### `LogEvent`

| | |
|---|---|
| **Purpose** | Record a relevant state transition in the system register |
| **Initiator** | RRTManager, HRLender, HRBroker |
| **Responder** | EventRecorder |
| **Inputs** | event type + parameters |
| **Outputs** | a line in `event_log` with a timestamp |
| **Processing** | *Fire-and-forget* protocol, no answer. It realises **OR-L3**. |

---

## 6. Roles Model (full schemas of the refined roles)

The schemas of the two roles resulting from the refinement of §3 are given here; the summary of
the others is in `README.md`.

### Role Schema: **RRTManager**

| | |
|---|---|
| **Description** | Handles the emergencies of its own ward's patients: forms the RRT out of the available staff and, when that is not enough, obtains external staff through the broker. |
| **Protocols and Activities** | *ReadWardConfig*, *ComputeDeficit*, *AllocateRRT*, *ReleaseRRT*, *StartTimer*, `EmergencyAlarm`, `TakeInCharge`, `EmergencyClosure`, `HRRequest`, `HRRestitution`, `CancelRequest`, `LogEvent` |
| **Permissions** | reads `ward_registry`, `vital_signs` (via alarm) · **changes** `staff_pool(self)` · reads/changes `urgency`, `rrt_assigned`, `waiting_hr`, `emergency_timer`, `to_restore` |
| **Responsibilities — Liveness** | **RRTManager** = *ReadWardConfig* . (**HandleEmergency**)ω<br>**HandleEmergency** = `EmergencyAlarm` . *ComputeDeficit* . (**LocalAlloc** \| **RemoteAlloc**) . `TakeInCharge` . *StartTimer* . `EmergencyClosure` . [`HRRestitution`]<br>**LocalAlloc** = *AllocateRRT*<br>**RemoteAlloc** = `HRRequest` . (`HRRequest`)* . *AllocateRRT* |
| **Responsibilities — Safety** | • `staff_pool(self) ≥ 0` (no negative allocation)<br>• `rrt_assigned(P)` ⟹ ¬`waiting_hr(P)` (mutual exclusion of the states)<br>• `to_restore(P,…)` ⟹ sooner or later `HRRestitution(P)` **[OR-S2]** |

### Role Schema: **HRLender**

| | |
|---|---|
| **Description** | Evaluates the staff requests coming from other wards and, if compatible with its own operational safety, hands the requested staff over, to get it back once the emergency is closed. |
| **Protocols and Activities** | *EvaluateBid*, *DeductStaff*, *RestoreStaff*, `CallForProposals`, `HRLending`, `HRRefuse`, `HRRestitution`, `LogEvent` |
| **Permissions** | **changes** `staff_pool(self)` · reads `ward_registry` · reads/changes `lended_hr` |
| **Responsibilities — Liveness** | **HRLender** = (`CallForProposals` . *EvaluateBid* . (*Bid* . [`HRLending` . *DeductStaff* . `HRRestitution` . *RestoreStaff*] \| `HRRefuse`))ω |
| **Responsibilities — Safety** | • ✅ *EvaluateBid* **always** produces an answer, an acceptance (`HRLending`) or an explicit refusal (`HRRefuse`) **[OR-L2]**<br>• the handed-over staff is recorded in `lended_hr` ✅ |

> The cost function (`CallForProposals`, §5) already steers each loan towards the least impacted
> lender: among the bids, the ward that would be left roomiest wins, so the one that would empty
> itself the most loses the contest.

---

## 7. Design Models

### 7.1 Agent Model

| Agent Type | Roles played | Cardinality | Notes |
|---|---|---|---|
| `ValuesSimulator` | VitalSignGenerator | **1** | environment proxy, not a domain agent |
| `HealthSensor` | HealthMonitor | **n** (1 per patient) | instance `health_sensor_<ward>_<patient>` |
| `Ward` | **RRTManager + HRLender** | **m** (1 per ward) | ⚠️ **two roles in one agent**: the choice is efficient (shared staff state, no synchronisation) but it **embeds a conflict of interest** the code never arbitrates |
| `HRCoordinator` | HRBroker | **1** | singleton, **single point of failure** |
| `Logger` | EventRecorder | **1** | passive singleton |

**Organizational structure**: **mediated hierarchy**. All inter-ward interactions go through the
broker; wards **do not know one another**. Advantage: decoupling (adding a ward requires no change
to the others). Drawback: the broker is a bottleneck and a single point of failure, and the
mediation **doubles the hops** of every message.

### 7.2 Services Model

| Service | Role | Inputs | Outputs | Pre-condition | Post-condition |
|---|---|---|---|---|---|
| **GenerateVitalSign** | VitalSignGenerator | `patient_registry` | `vital_signs(P,T,V)` | patient registry loaded | `P`'s monitor received the value |
| **DetectCriticalValue** | HealthMonitor | `vital_signs(P,T,V)`, thresholds | `alarm(Type,W,P)` | `¬taken_in_charge(P)` ∧ value beyond the threshold | ward `W` knows about `P`'s emergency |
| **SuspendMonitoring** | HealthMonitor | `TakeInCharge(P)` | — | `P`'s emergency open | `taken_in_charge(P) = 1`; no further alarms for `P` |
| **RegisterEmergency** | RRTManager | `alarm(Type,W,P)` | `urgency(Type,W,P)` | `P` is a patient of `W` | the urgency is known and logged |
| **ComputeDeficit** | RRTManager | `staff_pool(self)`, `rrt_format` | `Deficit` (map) | urgency open | `Deficit = ∅` ⟺ internal resources are enough |
| **AllocateRRT** | RRTManager | `Deficit = ∅`, `staff_pool` | `rrt_assigned(P)` | `staff_pool ≥ rrt_format` | `staff_pool' = staff_pool − rrt_format`; `rrt_assigned(P)` |
| **RequestExternalStaff** | RRTManager | `Deficit ≠ ∅` | `HRRequest` to the broker | urgency open, RRT not assignable | `waiting_hr(P)`; the broker has the request |
| **ReleaseRRT** | RRTManager | `rrt_assigned(P)`, timer expired | `staff_pool` increased | emergency closed | `staff_pool' = staff_pool + rrt_format`; `¬rrt_assigned(P)` |
| **BrokerRequest** | HRBroker | `HRRequest`, `known_wards` | `CallForProposals` in broadcast | request recorded | **all** wards have been queried; contest open with a deadline |
| **EvaluateBid** | HRLender | `CallForProposals`, `staff_pool(self)` | `propose(bid(Cost))` **or** `refuse` | — | ✅ an answer is emitted in every case; **no resource committed** while bidding |
| **AwardContract** | HRBroker | bids collected at the deadline | `accept_proposal` to the best, `reject_proposal` to the others | at least one bid | the winner is the only one authorised to deduct staff |
| **DeductStaff** | HRLender | `HRLending` accepted | `staff_pool` decreased | `staff_pool ≥ request` | `staff_pool' = staff_pool − request`; `lended_hr` updated |
| **RestoreStaff** | HRLender | `HRRestitution` | `staff_pool` restored | a loan towards that ward exists | `staff_pool' = staff_pool + loan` **[OR-S1]** |
| **RecordEvent** | EventRecorder | event + parameters | line in `event_log` | — | event persisted with a timestamp **[OR-L3]** |

### 7.3 Acquaintance Model

```
ValuesSimulator ──► HealthSensor ◄──► Ward ──► HRCoordinator ──► Ward
                                       │             │             │
                                       └─────────────┴─────────────┴──► Logger
```

Observation: **there is no `Ward ──► Ward` edge at all**. All inter-ward communication is mediated
by the broker. It is a deliberate choice (decoupling) whose cost in latency must nonetheless be
accounted for.

---

## 8. Empirical evidence: measured behaviour and a known limit

**A fairness limit in local allocation.** The `AllocateRRT` service is triggered by an internal
event whose guard looks for *any* urgency with no RRT and not waiting:

```prolog
assign_rrtI :>
    believes(urgency(Type, Ward, Patient)),
    \+ believes(rrt_assigned(Patient)),
    \+ believes(waiting_hr(Patient)),
    ...
```

The guard **excludes** the patients already in `waiting_hr` instead of **giving them priority**:
when resources free up (because another emergency closed), the patient served is the one whose
urgency appears first among the beliefs, not the one who has been waiting longest. Consequences:

- a waiting patient can be overtaken by an emergency that arrived later (fairness);
- another ward is bothered while resources had just freed up at home (efficiency);
- the overtaken patient's latency grows (**OR-L4**).

There is no queue of waiting patients: allocation is by first available belief, not by wait time.
Correctness is never at risk — every patient is served — but the ordering is not fair. It is the
subject of extension **E1** (§9).

**Measured latencies** on `baseline_dali2.log` (4 wards, 7 patients, 144 emergencies):

| Case | Latency |
|---|---|
| Internal resources sufficient | **~0 s** (at the resolution floor: 1 s timestamps) |
| External loan needed | **~4 s** (n=10) |

> With four wards every contest collects bids from **all** potential lenders in a single round
> (29 bids over 10 contests) and awards to the least impacted one. The number of rounds does not
> grow with the number of wards: that is the structural advantage of the Contract Net over
> sequential forwarding.

---

## 9. Proposed extensions, and their methodological grounding

Every extension addresses a **documented limit** surfaced by the analysis, not an arbitrary
addition.

### E1 — Waiting-patient queue with priority *(improves fairness and OR-L4)*

Addresses the fairness limit of §8.

**Changes to the models:**
- *Roles model*: `RRTManager` acquires the responsibility "∃ `waiting_hr(P)` ∧ resources
  freed ⟹ serve `P` before any new urgency"
- *Services model*: new service **SelectNextPatient** (input: `waiting_queue`, `urgency`;
  output: the patient to serve; pre: sufficient resources; post: the patient **with the highest
  priority among those waiting** receives the RRT)
- *Environmental model*: new resource `waiting_queue(Ward)`

**Metric**: overtaking cases disappear; fewer useless `HRRequest`s (one external request less for
every case that is mishandled today).

### E2 — Contract Net Protocol ✅ *implemented (fixes OR-L2, improves OR-L4)*

It replaced sequential forwarding with the standard FIPA protocol. See `CallForProposals` in §5.

**New Interactions Model:**

| | `CallForProposals` |
|---|---|
| **Purpose** | Solicit **all wards simultaneously** to formulate a lending bid |
| **Initiator** | HRBroker |
| **Responder** | HRLender (*broadcast*, all) |
| **Inputs** | deficit, requesting ward, patient, *deadline* |
| **Outputs** | a set of `Propose(Cost)` and `Refuse` |
| **Processing** | The broker sends a `cfp` in broadcast. Every lender evaluates and answers **mandatorily**: `propose(Cost)` if it can hand the staff over, `refuse` otherwise. At the deadline the broker selects the **best-cost** bid and sends `accept-proposal` to the winner and `reject-proposal` to the others. |

**Lender cost function** (connects to *self-interested decision making*):
`Cost = f(staff left after the loan, number of patients at risk, loans already in flight)`

**Expected effects:** (a) latency → a single round instead of *k* sequential timeouts; (b) OR-L2
satisfied (an answer is always emitted); (c) **selection of the best lender**, not of the first
one queried.

**Measured outcome**: with only **two** wards the latency of the loan cases does not improve
significantly (it was already ~3 s: only one ward could be queried, so a single round even
before). The structural gain is in the **number of wards**: sequential forwarding grows linearly
with *m*, broadcast does not. Verified with four wards: a contest collects bids from every
potential lender in the same round (29 bids over 10 contests) and awards to the least impacted
one.

### E3 — Lender safety reserve *(strengthens the cost function)* — optional, minimum cost

Today the cost function already discourages a lender from emptying itself. E3 turns that
preference into a hard floor: `EvaluateBid` hands staff over only if
`staff_pool − request ≥ rrt_format`, i.e. only if the ward remains able to cover at least one
emergency of its own. A few lines, and no ward can ever bid itself below its own reserve.

---

## 10. Traceability: GAIA models → code

> This is the only framework-dependent section: the GAIA models (roles, protocols, organizational
> rules) are implementation-independent; here we show how they are realised in the code (DALI2 on
> SWI-Prolog + Redis, **a single generated `.pl` file**).

| GAIA element | DALI2 realisation |
|---|---|
| Role | a set of clauses under a `:- agent(Name, [cycle(1)]).` directive, up to the next `:- agent(...)`, inside the single generated `.pl` file |
| Agent | the `:- agent(<name>, ...)` declaration in the single file; uniform lowercase naming (`ward_<ward>`, `health_sensor_<ward>_<patient>`, `hr_coordinator`, `logger`) |
| Routing identity | belief `my_name(<agent_name>)` (e.g. `ward_cardiology`), used as the identity in messages towards other agents — **distinct** from the semantic belief `my_ward(<ward>)` (e.g. `cardiology`), reserved for logging and future triage logic |
| Protocol | `send(Dest, content)` → `contentE(...)` in the recipient (the `E` suffix is stripped during the match) |
| FIPA protocol | framework primitives instead of generic messages: `propose(A)` (fires `on_proposal(A)` in the recipient), `refuse(C)`, `accept_proposal(To,A)`, `reject_proposal(To,A)`, `inform(C)`; `broadcast(C)` for the solicitation to everyone |
| Communication filter | `told(_, Pattern, Priority)` — admits only the expected messages and **sorts them by priority** on arrival (help requests before bids, bids before restitutions) |
| Activity (internal) | internal event `eventI :> Body.` with the **guard at the head of the body** (via `believes/1`) + the `internal_event(Ev, Period, Repetition, StartCond, StopCond)` configuration |
| Permission (*changes*) | `assert_belief(Fact)` / `retract_belief(Fact)`; state queries via `believes/1` (ontology-aware) |
| Helper (pure activity) | `helper(Head) :- Body.`, invoked as `helper(...)` from the bodies, with the recursion wrapped too. ⚠️ Bare Prolog clauses (`foo(...) :- Body.`) are **not loaded** by the loader (they end up in the *"ignoring unrecognized term"* catch-all; base-case facts are mis-registered as beliefs). The `helper/1` form is mandatory. |
| Environment resource | config injected as a **belief** by the generator (`ward_staff/1`, thresholds, `my_ward`, `my_name`) instead of being read from a file; `event_log` realised by the `logger` agent through the `log_event/3` protocol (no more direct writing to `log.txt`) |
| Safety responsibility | The `:~ Cond.` construct (a constraint, evaluated every cycle) **logs a warning** when `Cond` is false. Safety rules therefore become *observable*; but a warning **is not prevention**: the constraint stays un-*enforced*. |

> **Concluding observation.** The `:~ Cond.` construct makes a safety rule *executable as a
> violation detector* (a warning on every cycle where the condition is false) — e.g. OR-S1 (staff
> conservation) or the `staff_pool(self) ≥ 0` invariant become monitorable constraints. What
> remains is the distinction between **observing** and **preventing** a violation: the engine
> reports, it does not block. Really closing the gap requires explicit logic (the extensions of
> §9). This is the methodologically most interesting point: GAIA expresses constraints that the
> framework only partly enforces, and the distance between model and implementation is exactly
> where the defects live.


### Traceability of the HRBroker role (`hr_coordinator`)

| Element | DALI2 realisation |
|---|---|
| External events (E) | `human_resource_requestE/8`, `refuseE/1` (FIPA), `human_resource_lendingE/3`, `human_resource_restitutionE/6`, `stop_send_reqE/2`, `shutdownE` |
| Internal events (I) | `cfp_deadlineI` (contest deadline and award), `award_timeoutI` (the winner does not confirm), `timeout_tickI` (backoff and reopening) — all with the **guard at the head of the body** + `internal_event/5` |
| Proposal handler | `on_proposal(bid(Patient, Ward, Cost))` — collects the contest bids |
| Actions (A) | `open_cfpA/5` — clears the previous contest state and fires the `broadcast(propose(lend(...)))` |
| Helpers | `helper(select_needy/2)`, `helper(get_value/4)`, `helper(reject_losers/3)` |
| **`hr_requests/1`** — central data structure | **Single-mutable-structure belief**: the list `[Ward-[Patient-Deficit, ...], ...]`, with `Ward` = **agent name**. Read by every event; **only 4 write sites**: `requestE`, `lendingE`, `restitutionE`, `stop_send_reqE`. |
| ⚠️ retract-before-assert constraint | On **all 4** sites: `retract_belief(hr_requests(...))` immediately followed by `assert_belief(hr_requests(...))`. Since `assert_belief` is `assertz` (appends, does not deduplicate), skipping a retract would leave two beliefs and `believes/1` would return the **stale** one → silent corruption of the data structure. |
| Ward registry | `believes(known_wards([ward_<name>, ...]))` **injected by the generator**. It holds **agent names** (routing identities), not ward names: consistent with the wards' `my_name`, and it avoids building recipients through string manipulation. |
| Contest state | `cfp_open(Patient, ReqWard, Deadline)`, `bid(Patient, Ward, Cost)`, `awaiting_lending(Patient, ReqWard, Deadline)` — set-beliefs, cleared at the opening of every new contest |
| **OR-L2** (guaranteed answer) | **Verified at runtime**: every ward answers the `cfp` with `propose(bid(...))` or `refuse(...)`; if nobody bids the broker moves to the backoff, if the winner does not confirm `award_timeoutI` steps in. No silent waiting. |

### Known limit — internal events 1/cycle (serialisation under concurrent load)

The engine runs the body of **every internal event only once per cycle**, stopping at the first
solution of the guard (`agent_process.pl`, `process_single_internal_local/5`). Consequences when
**N emergencies are concurrent in the same ward**:

- `assign_rrtI` assigns **one RRT per cycle** → the internally serviceable patients are taken in
  rotation over successive cycles (the ward is **serial**, not parallel, in its allocation);
- `tickI` decrements **one timer per cycle**; since `retract_belief`+`assert_belief` re-queues the
  fact, timers advance **round-robin** (each patient ~1 tick every N cycles) → emergency duration
  stretched ~N× for a given number of active emergencies.

No leak, freeze or starvation: the per-patient state is correct and every timer does reach zero;
it is a **throughput/latency** limit, not a correctness one. Documented as a **known limit**,
a candidate for revision in a later phase (where triage would rework emergency duration and
priority anyway).
