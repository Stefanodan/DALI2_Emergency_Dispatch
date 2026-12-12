# Multi-Agent System for Emergency Handling and Human-Resource Dispatching in a Smart Hospital

A multi-agent system built on [**DALI2**](https://github.com/AAAI-DISIM-UnivAQ/DALI2) (SWI-Prolog + Redis) that simulates
emergency dispatching in a hospital. Bedside sensors detect out-of-range vital signs; each ward builds a **Rapid Rescue
Team (RRT)** from its own staff, and when the internal staff is not enough a hospital-wide
coordinator brokers the **loan of personnel between wards**, to be returned once the emergency is
over.

> **System goal (GAIA):** minimize the latency between the onset of an emergency and its being
> taken in charge, without ever leaving a ward below its minimum operational staff.

The whole multi-agent system is **generated** from two configuration files and five templates:
adding a ward or a patient is one line plus one command.

---

## Documentation map

| Document | Content | 
| ----- | ----- | 
| **`README.md`** (this file) | Project overview, GAIA design (Roles, Event/Action tables, Acquaintance model), diagrams, configuration, design notes | 
| **`docs/GAIA.md`** | Full GAIA v2 analysis: Environmental model, **Organizational Rules**, **Interactions model** (protocol definitions), Agent model, Services model, model→code traceability | 
| **`docs/ARCHITECTURE.md`** | What the code does, step by step — file by file, agent by agent | 
| **`docs/USAGE.md`** | Generate / start / stop / monitor / troubleshoot | 
| [**DALI2 (official repo)**](https://github.com/AAAI-DISIM-UnivAQ/DALI2) | The **DALI2 framework** this project runs on (external dependency, not included in this repository) | 
| [**DALI2 `RULES.md`**](https://github.com/AAAI-DISIM-UnivAQ/DALI2/blob/main/RULES.md) | DALI2 language reference (framework documentation) | 

---

## 1. What the system does

Five agent **types** cooperate; the running system is generated from the configuration:

| Agent type | Role(s) played | Cardinality | Generated instances (default config) | 
| ----- | ----- | ----- | ----- | 
| `values_simulator` | VitalSignGenerator | 1 | `values_simulator` | 
| `health_sensor` | HealthMonitor | 1 per patient | one per row of `config/patients` (7 with the default config) | 
| `ward` | **RRTManager + HRLender** | 1 per ward | `ward_cardiology`, `ward_surgery`, `ward_icu`, `ward_pediatrics` | 
| `hr_coordinator` | HRBroker | 1 (singleton) | `hr_coordinator` | 
| `logger` | EventRecorder | 1 (singleton) | `logger` | 

The `ward` agent deliberately plays **two roles in tension**: as **RRTManager** it wants resources
for its own patients, as **HRLender** it protects those same resources when asked to lend them.
Documented in `docs/GAIA.md §3`.

### Emergency detection

The `values_simulator` streams random vital signs; each `health_sensor` compares them against two
thresholds and raises one of **two** emergency types:

| Vital sign | Generated range | Threshold in code | Emergency type | 
| ----- | ----- | ----- | ----- | 
| Heart rate | 60 – 200 | `HR ≥ 180` | `high_hr` | 
| O₂ saturation | 84 – 93 | `SpO₂ < 89` | `low_o2` | 

> A sensor keeps re-alarming (at-least-once) until the ward answers with
> `taking_charge_emergency`, and resumes monitoring only after `emergency_handled`. This
> de-duplication is the ward's responsibility (`\+ believes(urgency(_,_,P))`).

## 2. GAIA design

### 2.1 Roles

| Role | Main responsibility | 
| ----- | ----- | 
| **HealthMonitor** (`health_sensor`) | Detect out-of-range vital signs and alarm the ward; suppress duplicate alarms while taken in charge. | 
| **RRTManager** (`ward`) | Build the Rapid Rescue Team for the ward's own patients; obtain external staff via the broker when the internal staff is insufficient. | 
| **HRLender** (`ward`) | Evaluate loan requests from other wards and, when compatible with its own operations, lend staff and get it back at closure. | 
| **HRBroker** (`hr_coordinator`) | Mediate every inter-ward loan; wards never talk to each other directly. | 
| **EventRecorder** (`logger`) | Record every relevant event. | 

Full role schemas (permissions, liveness, safety responsibilities) in `docs/GAIA.md §6`.

### 2.2 Event Table

#### health_sensor

| Event | Type | Source | 
| ----- | ----- | ----- | 
| `new_hr(Patient, Value)` / `new_oo(Patient, Value)` | external | values_simulator | 
| `taking_charge_emergency` | external | ward | 
| `emergency_handled` | external | ward | 

> Ward, patient and thresholds are injected as beliefs by the generator: the sensor has no
> configuration phase of its own.

#### ward

| Event | Type | Source | 
| ----- | ----- | ----- | 
| `alarm(Type, Ward, Patient)` | external | health_sensor | 
| `human_resource_reply(N,D,R,Receiver_Ward,Sender_Ward,Patient)` | external | hr_coordinator | 
| `human_resource_restore_ward(N,D,R)` | external | hr_coordinator | 
| `propose(lend(Patient,Rec_Ward,N,D,R))` | external (FIPA) | hr_coordinator | 
| `accept_proposal(lend(...))` | external (FIPA) | hr_coordinator | 
| `reject_proposal(lend(...))` | external (FIPA) | hr_coordinator | 
| `shutdown` | external | — | 
| `assign_rrt`, `taking_charge_emergency`, `tick` | internal | ward | 

#### hr_coordinator

| Event | Type | Source | 
| ----- | ----- | ----- | 
| `human_resource_request(Nurses,N,Doctors,D,Resuscitators,R,From,Patient)` | external | ward | 
| `propose(bid(Patient,Ward,Cost))` | external (FIPA) | ward | 
| `refuse(lend(Patient,Ward))` | external (FIPA) | ward | 
| `human_resource_lending(Patient,Receiver_Ward,Sender_Ward)` | external | ward | 
| `agree(hr_received(Patient))` | external (FIPA) | ward | 
| `human_resource_restitution(N,D,R,Patient,Receiver_Ward,Sender_Ward)` | external | ward | 
| `stop_send_req(Ward,Patient)` | external | ward | 
| `cfp_deadline`, `award_timeout`, `reply_timeout`, `timeout_tick` | internal | hr_coordinator | 

#### values_simulator

| Event | Type | Source | 
| ----- | ----- | ----- | 
| `send_random_hr`, `send_random_oo` | internal | values_simulator | 

#### logger

| Event | Type | Source | 
| ----- | ----- | ----- | 
| `log_event(Type, Source, Data)` | external | ward, hr_coordinator | 

### 2.3 Action Table

#### ward

| Action / Rule | Description | 
| ----- | ----- | 
| `def_urgencyA(TP,WR,PT)` | Register a new open emergency (`urgency/3`) | 
| `assign_rrtI` | Build the RRT; if internal staff is insufficient, request external HR | 
| `helper(checkRRT(RRT,Staff,Needy))` | Compute the staff deficit for the RRT | 
| `helper(load_rrt(...))` | Subtract the RRT from the available staff | 
| `helper(add_external_staff(List))` | Add borrowed staff to the ward staff | 
| `taking_charge_emergencyI` | Notify the sensor and start the emergency timer | 
| `tickI` | Decrement the emergency timer; trigger closure at zero | 
| `end_emergencyA(Patient)` | Release the RRT, notify sensor/logger, restitute borrowed staff if any | 
| `on_proposal(lend(...))` | As lender: bid with the residual capacity, or `refuse` — **commits no staff** | 
| `accept_proposalE(lend(...))` | On award: **now** deduct the staff and confirm the lending | 
| `reject_proposalE(lend(...))` | On rejection: nothing to undo (bidding committed nothing) | 

#### hr_coordinator

| Action / Rule | Description | 
| ----- | ----- | 
| `open_cfpA(Patient,...)` | Open the contract: reset previous bids and `broadcast(propose(lend(...)))` | 
| `on_proposal(bid(...))` | Record a ward's bid for the open contract | 
| `cfp_deadlineI` | At deadline: rank the bids, `accept_proposal` to the winner, `reject_proposal` to the others | 
| `refuseE(lend(...))` | Log a ward's explicit refusal | 
| `human_resource_lendingE` | On lending: **remove the served entry** from `hr_requests`, forward the reply, await the ack | 
| `agreeE(hr_received(...))` | The requester's ack: staff arrived, stop the resend timer | 
| `reply_timeoutI` | No ack: resend the reply; after N tries, restitute the staff (no loss, no stuck patient) | 
| `human_resource_restitutionE` | Forward the restitution to the lender, cleaning only that `(ward,patient)` entry | 
| `stop_send_reqE(Ward,Patient)` | Cancel the pending request for that specific `(ward,patient)` | 

### 2.4 Acquaintance Model

```
values_simulator --> health_sensor <--> ward --> hr_coordinator --> ward
                                         |             |             |
                                         +-------------+-------------+--> logger

```

There is **no `ward → ward` edge**: all inter-ward communication is mediated by the broker
(decoupling, at the cost of latency). Details in `docs/GAIA.md §7.3`.

### 2.5 Organizational Rules (summary)

Full table with status in `docs/GAIA.md §4`.

| ID | Rule | Status | 
| ----- | ----- | ----- | 
| **OR-S1** | Staff conservation: every ward returns to its full staff after each restitution | ✅ verified on the log | 
| **OR-S2** | Guaranteed restitution of borrowed staff by emergency closure | ✅ | 
| **OR-S3** | At most one RRT per patient | ✅ | 
| **OR-L1** | Coverage: every emergency is eventually taken in charge | ⚠️ probabilistic | 
| **OR-L2** | Every loan request ends in a loan **or an explicit refuse** | ✅ verified at runtime | 
| **OR-L3** | Observability: every relevant transition is logged | ✅ | 
| **OR-L4** | Latency minimization | ⚠️ measured externally (`scripts/compare_metrics.py`) | 

### 2.6 Interaction protocols

`MonitorVitals`, `EmergencyAlarm`, `TakeInCharge`, `EmergencyClosure`, `HRRequest`,
**`CallForProposals`**, `HRLending`, `HRRestitution`, `CancelRequest`, `LogEvent`. Each is fully
specified (purpose / initiator / responder / inputs / outputs / processing) in `docs/GAIA.md §5`.

> **`CallForProposals` implements the FIPA Contract Net Protocol.** The broker `broadcast`s a call
> to **all** wards at once; each replies with a `propose` (bid = residual capacity if it lent) or a
> `refuse`; at the deadline the broker awards to the best bidder with `accept_proposal` and rejects
> the others with `reject_proposal`. Bidding **commits no staff** — only the winner deducts it on
> award. Because the solicitation is a broadcast, the number of rounds does not grow with the number
> of wards.

---

## 3. Diagrams

```mermaid
classDiagram
    class health_sensor {
        +believes my_ward
        +believes my_patient
        +believes alarm_to
        +believes trashold_hr = 180
        +believes trashold_o = 89
        +believes patient_taken_in_charge
        +new_hrE(Patient, HR)
        +new_ooE(Patient, OO)
        +taking_charge_emergencyE()
        +emergency_handledE()
    }

    class ward {
        +believes my_ward
        +believes my_name
        +believes ward_staff
        +believes rrt_format
        +believes urgency
        +believes rrt_assigned
        +believes waiting_hr
        +believes external_hr_request
        +believes emergency_timer
        +believes to_restore
        +believes lended_hr
        +alarmE(TP, WR, PT)
        +def_urgencyA(TP, WR, PT)
        +assign_rrtI()
        +taking_charge_emergencyI()
        +tickI()
        +end_emergencyA(Patient)
        +on_proposal(lend)
        +accept_proposalE(lend)
        +reject_proposalE(lend)
        +human_resource_replyE(...)
        +human_resource_restore_wardE(N, D, R)
        +helper checkRRT() load_rrt() residual_capacity() map_diff() map_sum()
    }

    class hr_coordinator {
        +believes known_wards
        +believes hr_requests
        +believes cfp_open
        +believes bid
        +believes awaiting_lending
        +believes awaiting_reply
        +believes emergency_timer
        +believes sended_req
        +human_resource_requestE(...)
        +open_cfpA(Patient, ReqWard, N, D, R)
        +on_proposal(bid)
        +cfp_deadlineI()
        +award_timeoutI()
        +reply_timeoutI()
        +timeout_tickI()
        +refuseE(lend)
        +human_resource_lendingE(Patient, Receiver, Sender)
        +agreeE(hr_received)
        +human_resource_restitutionE(...)
        +stop_send_reqE(Receiver_Ward, Patient)
        +helper select_needy() get_value() reject_losers()
    }

    class values_simulator {
        +believes sim_hr_target
        +believes sim_oo_target
        +send_random_hrI()
        +send_random_ooI()
        +helper random_hr(HR)
        +helper random_oo(OO)
    }

    class logger {
        +log_eventE(Type, Source, Data)
    }

    class Message {
        <<enumeration>>
        alarm(Type, Ward, Patient)
        new_hr(Patient, HR)
        new_oo(Patient, OO)
        human_resource_request(Role1, N, Role2, D, Role3, R, From, Patient)
        propose_lend(Patient, Rec_Ward, N, D, R)
        propose_bid(Patient, Ward, Cost)
        refuse_lend(Patient, Ward)
        accept_proposal_lend(...)
        reject_proposal_lend(...)
        human_resource_lending(Patient, Receiver, Sender)
        agree_hr_received(Patient)
        human_resource_reply(N, D, R, Receiver, Sender, Patient)
        human_resource_restitution(N, D, R, Patient, Receiver, Sender)
        human_resource_restore_ward(N, D, R)
        stop_send_req(Ward, Patient)
        taking_charge_emergency
        emergency_handled
        log_event(Type, Source, Data)
    }

    class DataRecord {
        <<record>>
        ward(Name, StaffList)
        patient(Name, Ward)
    }

    class generate_py {
        <<generator>>
        +parse_config()
        +expand(template, placeholders)
        +emergency_hospital.pl
    }

    health_sensor --> Message : sends/receives
    hr_coordinator --> Message : sends/receives
    logger --> Message : receives
    values_simulator --> Message : sends
    ward --> Message : sends/receives

    generate_py --> DataRecord : reads wards + patients
    generate_py --> ward : generates 1 per ward
    generate_py --> health_sensor : generates 1 per patient
    generate_py --> hr_coordinator : injects known_wards
    generate_py --> values_simulator : injects targets

```

```mermaid
sequenceDiagram
    autonumber
    participant health_sensor
    participant ward
    participant wardLender
    participant hr_coordinator
    participant logger

    %% Detection
    health_sensor->>ward: alarm(Type, Ward, Patient)
    ward->>logger: log_event(def_urgency, W, [...])

    %% Resource assessment — FIPA Contract Net
    alt insufficient internal staff
        ward->>hr_coordinator: human_resource_request(N,D,R, Me, Patient)
        hr_coordinator->>logger: inform(log_event(human_resource_request, ...))
        hr_coordinator-)wardLender: broadcast propose(lend(Patient, ReqWard, N,D,R))
        Note over wardLender: each ward evaluates, bidding commits no staff
        alt a ward can lend
            wardLender-->>hr_coordinator: propose(bid(Patient, Ward, Cost))
        else a ward cannot
            wardLender-->>hr_coordinator: refuse(lend(Patient, Ward))
        end
        Note right of hr_coordinator: at deadline: rank bids
        hr_coordinator-->>wardLender: accept_proposal (winner) / reject_proposal (others)
        wardLender-->>hr_coordinator: human_resource_lending(Patient, Rec_Ward, Send_Ward)
        Note right of hr_coordinator: entry removed from hr_requests AT LENDING
        hr_coordinator-->>ward: human_resource_reply(N,D,R, Receiver, Sender, Patient)
        ward-->>hr_coordinator: agree(hr_received(Patient))
    end

    %% Local response
    ward->>ward: assign_rrt / load_rrt
    ward->>health_sensor: taking_charge_emergency
    Note right of health_sensor: stops repeated alarms
    ward->>logger: log_event(taking_charge_emergency, ...)

    %% Resolution
    ward->>hr_coordinator: stop_send_req(My_name, Patient)
    ward->>health_sensor: emergency_handled
    ward->>logger: log_event(emergency_handled, ...)

    alt borrowed staff was used
        ward->>hr_coordinator: human_resource_restitution(N,D,R,Patient,Receiver,Sender)
        hr_coordinator-->>wardLender: human_resource_restore_ward(N,D,R)
        wardLender->>logger: log_event(human_resource_restore_ward, ...)
    end

```

---

## 4. Configuration and the generator

The system dimension is defined by **two files**, read by the **generator** (not by the agents):

* **`config/wards`** — `ward(Ward, [Nurses, Doctors, Resuscitators]).`

  ```prolog
  ward(cardiology, [4, 2, 2]).   % capacious: typical lender
  ward(surgery,    [2, 1, 1]).   % exact staff for one RRT: typical requester
  ward(icu,        [4, 2, 2]).   % second lender: creates competition in the contest
  ward(pediatrics, [2, 1, 1]).   % second requester: concurrent contests
  
  ```

* **`config/patients`** — `patient(Patient, Ward).`

  ```prolog
  patient(p1, cardiology).   patient(p3, cardiology).
  patient(p2, surgery).      patient(p5, surgery).
  patient(p4, icu).
  patient(p6, pediatrics).   patient(p7, pediatrics).
  
  ```

The RRT is fixed at `['Nurses'-2, 'Doctors'-1, 'Resuscitators'-1]` for every emergency.

### Templates → generator → single file

```
config/wards    ---+
config/patients ---+---> generate.py ---> examples/emergency_hospital.pl
templates/*.pl  ---+                      (all agents in one file; 14 with the default config)

```

| Template | Placeholders | 
| ----- | ----- | 
| `templates/ward.template.pl` | `{{AGENT_NAME}}`, `{{WARD}}`, `{{STAFF}}` | 
| `templates/health_sensor.template.pl` | `{{AGENT_NAME}}`, `{{WARD}}`, `{{PATIENT}}` | 
| `templates/hr_coordinator.block.pl` | `{{WARDS}}` | 
| `templates/values_simulator.template.pl` | `{{TARGETS}}` | 
| `templates/logger.block.pl` | — (fixed block) | 

**Adding a ward or a patient is one line plus one command** — no instance files, no runtime name
parsing. `generate.py` contains **no DALI logic**: it only parses, substitutes and concatenates, and
is deterministic (same input → byte-identical output). To change agent behaviour you edit the
**template**, never the generated file.

---

## 5. Running the system

```sh
# pull the official DALI2 Docker image
docker pull lollix91/dali2:latest

# (optional) regenerate the agents file
python generate.py

# start Redis + DALI2
docker compose up

```

Web UI: <http://localhost:8080> — dashboard, log viewer, message sender, agent inspector.
Stop with `docker compose down`. Full details in `docs/USAGE.md`.

### Test / reproduce the reference run

The system is asynchronous and non-deterministic, so there are no unit tests: testing is
**observational on the log**, plus manual interaction through the Web UI.

```sh
# 1. pull the official image, regenerate (optional) and start
docker pull lollix91/dali2:latest
python generate.py
docker compose up

# 2. open the Web UI and watch the agents run
#    http://localhost:8080   ->  dashboard, log viewer (filter by agent), message sender, inspector

# 3. let it run ~10 min, then capture the log and compute the metrics
docker compose logs > run.log
python scripts/compare_metrics.py baseline_dali2.log run.log         # side-by-side with the reference

# 4. inject a message by hand (Web UI "message sender"), e.g. shutdown to an agent
#    or force a scenario by editing config/wards and re-running generate.py (see docs/USAGE.md §8)

```

A healthy run shows, in the log: `New urgency` → `RRT regularly assigned` → `taking_charge_emergency`
→ `[END EMERGENCY]`, and for the loan path a full Contract Net contest
`[CFP]` → `[BID]` (from several wards) → `[AWARD]` → `HR lended` → `HR restitution` → `after restore`.
The metrics must report **conservation OR-S1 = OK** and **0 patients stuck in `waiting_hr`**.

### Screenshots

**The running system — Web UI**

The dashboard at <http://localhost:8080> lists the 14 agents generated from the default
configuration, with the unified live log and the panel to inject events by hand.

![Dashboard — 14 agents running](docs/img/01-dashboard.png)

**Manual test through the Web UI**

Any event can be injected into any agent from the *Send Event* panel — here a critical
SpO₂ reading is pushed straight into a patient's sensor:

![Send Event — injecting new_oo(p1,80)](docs/img/02-send-event.png)

The injected reading triggers the full local cycle: the sensor detects the value below the
threshold, alarms its ward, the ward registers the urgency, assigns the RRT and takes the
emergency in charge; at timer expiry the RRT is released and the sensor resumes monitoring.

![Emergency life cycle from an injected event](docs/img/03-emergency-cycle.png)

**Contract Net — a contest with real competition**

When a ward cannot cover an emergency with its own staff it asks the broker, which
`broadcast`s a call for proposals to **all** wards at once:

![Call for proposals broadcast to every ward](docs/img/04-contract-net-cfp.png)

Every ward answers with a bid (its residual capacity if it lent) or a refuse; at the deadline
the broker awards to the best bidder with `accept_proposal` and rejects the others with
`reject_proposal`. Here `ward_icu` wins with residual capacity 4 against two wards bidding 0:

![Bids, award and rejections](docs/img/05-contract-net-award.png)

**Metrics on the reference run**

![Metrics — compare_metrics.py on baseline_dali2.log](docs/img/06-metrics.png)

---

## 6. Design notes and known limitations

**State is held as beliefs.** Because `assert_belief` appends without deduplicating, every belief
that represents a **single mutable structure** (`ward_staff`, `external_hr_request`, `lended_hr`,
`hr_requests`) is always written as `retract_belief` immediately followed by `assert_belief`.
Skipping the retract would leave two beliefs, and `believes/1` would return the stale one — a
silent corruption. Set-like beliefs (`urgency/3`, `emergency_timer/2`, `to_send/3`) are exempt:
multiple instances are intended there.

**Helpers must be wrapped.** Pure utility predicates are declared as `helper(Head) :- Body` and
invoked as `helper(...)`, recursion included: bare Prolog clauses are not picked up by the loader.

### Known limitations

* **Internal events fire once per cycle.** The engine resolves each internal event's guard to its
  first solution, so RRT allocation and timer decrements are **serial** under concurrent
  emergencies in the same ward (timers advance round-robin). No leak, freeze or starvation: it is
  a throughput limit, not a correctness one. Discussed in `docs/GAIA.md §10`.

* **The logger is minimal**: it records events but does not produce a formatted, human-readable
  diary file.

* **Log timestamps have 1-second granularity**, so internal latency sits at the resolution floor
  and improvements there would not be measurable with this instrument.

## 7. Verification and metrics

The system is asynchronous and non-deterministic: verification is **observational on the log**.

```sh
python scripts/compare_metrics.py baseline_dali2.log                  # one log
python scripts/compare_metrics.py baseline_dali2.log new_run.log      # side-by-side

```

Reference run — `baseline_dali2.log`, 15.6 minutes, default configuration (4 wards, 7 patients,
14 agents):

```
  run duration                 934s (15.6 min)
  emergencies opened / closed  144 / 144
  (a) latency INTERNAL         0.0s mean  (n=134)    [at the 1s resolution floor]
  (a) latency with LOAN        4.0s mean  (n=10)
  (c) completed loan cycles    10  (lended=10, restit=10)
      explicit refusals        1
      contract net cfp/bids/awards   10 / 29 / 10
  (b) conservation OR-S1       OK  (all four wards return to baseline)
  (d) stuck in waiting_hr      0
  (e) emergency mix            high_hr=42 (28%)  low_o2=106 (72%)

```

> With four wards each contest collects bids from **all** potential lenders in a single round
> (29 bids over 10 contests) and awards to the least-impacted one: the cost function genuinely
> decides. Because the solicitation is a broadcast, the number of rounds does not grow with the
> number of wards — the structural advantage of the Contract Net over sequential forwarding.

## 8. Installation

This project runs on the official [**DALI2**](https://github.com/AAAI-DISIM-UnivAQ/DALI2) framework
via its pre-built Docker image ([`lollix91/dali2`](https://hub.docker.com/r/lollix91/dali2)). No
local SWI-Prolog or Redis installation is needed — Docker Compose starts everything.

```sh
git clone https://github.com/Stefanodan/DALI2_Emergency_dispatch.git
cd DALI2_Emergency_dispatch

docker pull lollix91/dali2:latest
python generate.py
docker compose up

```

Requirements: **Docker Desktop** and **Python 3.8+** (for the generator and the metrics script).
See the official [DALI2 repository](https://github.com/AAAI-DISIM-UnivAQ/DALI2) for running DALI2
without Docker.

## 9. Credits

* **DALI2** — the multi-agent framework this project runs on (SWI-Prolog + Redis):
  [AAAI-DISIM-UnivAQ/DALI2](https://github.com/AAAI-DISIM-UnivAQ/DALI2) and Docker image
  [`lollix91/dali2`](https://hub.docker.com/r/lollix91/dali2).

* **DALI** — the original meta-interpreter on SICStus Prolog,
  [AAAI-DISIM-UnivAQ/DALI](https://github.com/AAAI-DISIM-UnivAQ/DALI).

* Methodology: M. Wooldridge, N. R. Jennings, D. Kinny, *The Gaia Methodology for Agent-Oriented
  Analysis and Design* (2000); F. Zambonelli, N. R. Jennings, M. Wooldridge, *Developing Multiagent
  Systems: The Gaia Methodology* (2003).