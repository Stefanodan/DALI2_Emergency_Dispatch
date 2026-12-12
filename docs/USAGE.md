# Usage guide — start, stop, monitor, debug

Day-to-day operational guide for the system.

> To understand **what** the code does: `docs/ARCHITECTURE.md`.
> For the **why** behind the design: `docs/GAIA.md`.

---

## 1. The mental model

There are **two worlds** sharing the same files:

```
HOST (Windows/macOS/Linux)              CONTAINER (Docker)
DALI2\                       <──────>   /dali2/
  templates\ward.template.pl              (not mounted: regenerated instead)
  examples\emergency_hospital.pl          /dali2/examples/emergency_hospital.pl
  src\                                    /dali2/src/
```

- **You edit on the host** (the templates, not the generated file)
- **You run in the container** (SWI-Prolog + Redis, via Docker Compose)
- `examples/`, `src/` and `web/` are **mounted as volumes**: changing the agent file
  **does not require a rebuild**, a restart is enough.

And above all, the fundamental cycle:

```
templates/*.pl  ──[ python generate.py ]──►  examples/emergency_hospital.pl  ──►  docker compose up
```

> ⚠️ **Never edit `examples/emergency_hospital.pl` by hand**: it is generated, and the next
> regeneration overwrites everything. Edit the **templates**.

---

## 2. Prerequisites

- **Docker Desktop** running — <https://www.docker.com/products/docker-desktop>
  (Docker Compose starts Redis automatically: no separate installation)
- **Python 3.8+** on the host, for the generator and the metrics script

No SWI-Prolog or Redis installation is needed when using Docker.

---

## 3. Generate the system

```sh
python generate.py
```

Expected output:

```
[generate.py] wrote examples\emergency_hospital.pl: 4 ward, 7 health_sensor, +values_simulator +logger
```

The generator reads `config/wards` and `config/patients` and expands the templates. It is
**deterministic**: same input → byte-identical output.

---

## 4. Start the system

```powershell
# PowerShell (Windows)
$env:AGENT_FILE="examples/emergency_hospital.pl"; docker compose up --build
```

```sh
# bash (Linux/macOS/Git Bash)
AGENT_FILE=examples/emergency_hospital.pl docker compose up --build
```

`--build` is only needed the **first time** (or after changes to the `Dockerfile`). After that
`docker compose up` is enough.

**Web UI:** <http://localhost:8080> — dashboard, log viewer, message sender, agent inspector.

With the default configuration **14 agents** start:

```
ward_cardiology · ward_surgery · ward_icu · ward_pediatrics
health_sensor_<ward>_<patient>   (7 instances)
hr_coordinator · values_simulator · logger
```

> ⚠️ **If you see `soil_sensor`, `crop_advisor`, `farmer_agent`… you started the wrong example.**
> Those are the agents of `examples/agriculture.pl`, the **default** in `docker-compose.yml`. It
> means `AGENT_FILE` was not read. See §9 Troubleshooting.

---

## 5. Stop the system

```sh
docker compose down
```

This stops **and removes** the containers (DALI2 + Redis) and the network.

> ⚠️ `Ctrl-C` on the console detaches, but `docker-compose.yml` sets
> `restart: unless-stopped`: containers **may come back up on their own**. To really stop them
> always use `docker compose down`.

Check:

```sh
docker ps        # nothing named dali2-* should be left
```

---

## 6. The typical work cycle

```
1. Edit templates/<agent>.pl                   (the only thing you write)
2. python generate.py                          (regenerate the agent file)
3. docker compose down                         (stop the previous run)
4. AGENT_FILE=... docker compose up            (restart with the changes)
5. Watch the :8080 dashboard or the logs
6. python scripts/compare_metrics.py <log>     (measure)
```

To change the **size of the system** (wards, patients) you do not touch the code: you edit
`config/wards` / `config/patients` and regenerate.

---

## 7. Monitoring what happens

### 7.1 The web dashboard (`:8080`)

Overview: active agents, unified real-time log with per-agent filtering, manual message
injection, inspection of an agent's beliefs.

### 7.2 The container logs

```sh
docker compose logs -f              # follow the stream
docker compose logs > run.log       # save to file for analysis
```

The lines that mark the important events:

| Log line | Meaning |
|---|---|
| `p2 has a high hr: 195` / `p2 has a low SpO2: 86` | the sensor detected an out-of-threshold value |
| `====== New urgency from: surgery by patient: p2 ======` | the ward opened the urgency |
| `[OK] RRT regularly assigned to patient: p2` | internal staff sufficient → no external help |
| `[WARN] Insufficient HR: [need(Nurses,2),...]` | ⚠️ **the interesting case**: the external request starts |
| `====== Request for HR for patient: p2 from ward: ward_surgery ======` | the coordinator received the request |
| `[CFP] call for proposals for patient p2` | the coordinator opens the contest (broadcast to all wards) |
| `[BID] ward_icu offers residual capacity 4 for patient p2` | a ward makes an offer |
| `[REFUSE] ward_X cannot lend for patient p2` | a ward **explicitly refuses** |
| `[AWARD] ward_cardiology wins the contest for patient p2` | award to the best bid |
| `===== HR lended by Ward: ward_cardiology to ward_surgery =====` | the winner lends its staff |
| `=== taking_charge_emergency START === patient: p2` | emergency taken in charge (the sensor stops alarming) |
| `[TICK] Patient p2 remaining: 5` | countdown of the emergency duration |
| `[END EMERGENCY] Releasing RRT for patient p2` | emergency closed, RRT released |
| `===== HR restitution to Ward ward_cardiology from ward_surgery =====` | borrowed staff returned |
| `after restore [Nurses-4,Doctors-2,Resuscitators-2]` | the lender got its staff back (**invariant OR-S1**) |

### 7.3 The metrics (the main verification tool)

```sh
python scripts/compare_metrics.py baseline_dali2.log
python scripts/compare_metrics.py baseline_dali2.log new_run.log   # side-by-side comparison
```

It computes latency (internal vs with loan), resource conservation, completed loan cycles,
patients hanging in `waiting_hr` (must be **0**) and the emergency mix.

`baseline_dali2.log` is the reference run (standard configuration); it lives **outside**
`examples/` precisely so regenerations never touch it.

> ⚠️ The metrics are **coupled to the text of the log messages**: the regexes in
> `scripts/compare_metrics.py` match specific strings. If you change a `log(...)` message in a
> template, update the corresponding regex, otherwise the metric silently drops to zero.

### 7.4 What a healthy run must show

1. the full cycle: `New urgency` → `RRT regularly assigned` → `taking_charge_emergency` → `[END EMERGENCY]`
2. when a loan is needed: `Insufficient HR` → `Request for HR` → `[CFP]` → `[BID]` → `[AWARD]` →
   `HR lended` → `HR restitution` → `after restore`
3. **critical invariant**: every ward returns to its initial staff after each restitution
   (`cardiology` → 4/2/2, `surgery` → 2/1/1). If it does not, resources are leaking.
4. **no patient** is left hanging in `waiting_hr` at the end of the run

---

## 8. Provoking the interesting scenarios

With the default configuration `cardiology` **will almost never ask for help**:

| Ward | Staff (N/D/R) | Patients | Typical role in the contest |
|---|---|---|---|
| `cardiology` | **4 / 2 / 2** | p1, p3 | bidder |
| `surgery` | **2 / 1 / 1** | p2, p5 | requester |
| `icu` | **4 / 2 / 2** | p4 | bidder |
| `pediatrics` | **2 / 1 / 1** | p6, p7 | requester |

The roomy wards (4/2/2) are the typical bidders; those with exactly enough staff for a single RRT
(2/1/1) become requesters as soon as they have two emergencies at once. With two independent
requesters you also get **concurrent contests** on different patients.

### Force a loan

```prolog
% config/wards
ward(surgery, [2, 1, 0]).   % zero resuscitators -> every emergency needs external help
```

### Force a refusal and an empty contest

A ward below the RRT threshold cannot lend: it answers the contest with an **explicit refusal**.

```prolog
% config/wards — push ALL potential lenders below the 2/1/1 RRT
ward(cardiology, [1, 1, 1]).
ward(icu,        [1, 1, 1]).
```

The log will show `[REFUSE] <ward> cannot lend for patient pX` (**OR-L2**: the answer is
explicit, not silence). If **no** ward bids, the contest closes empty
(`[CFP CLOSED] no bids`) and the backoff starts (`timeout_tick`), which after a few ticks
**reopens the contest** — never leaving the patient hanging.

### Add patients or wards

**One line** in the configuration file, then `python generate.py`:

```prolog
% config/wards
ward(icu, [3, 2, 1]).

% config/patients
patient(p7, icu).
```

> The generator takes care of everything: no instance file to create, no naming scheme to follow
> by hand. That is the main advantage of the template architecture.

**Remember to restore the standard configuration** after a targeted test, and regenerate.

---

## 9. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `soil_sensor`, `crop_advisor`, `farmer_agent` start | `AGENT_FILE` not read → the default `examples/agriculture.pl` started | `docker compose down`, then restart setting `AGENT_FILE` **in the same command**; add `--force-recreate` if an old container came back up because of `restart: unless-stopped` |
| `failed to connect to the docker API ... daemon is running?` | Docker Desktop is not running | start Docker Desktop and wait for the daemon to answer (`docker info`) |
| An agent never appears or stays silent | syntax error in its block | check the dashboard log viewer: an agent with an error **does not start** |
| `ignoring unrecognized term` in the log | a helper clause was written **bare** instead of as `helper(...)` | wrap the helper (and its recursion) in `helper(...)` — see `docs/ARCHITECTURE.md §0` |
| `Unknown helper: ...` | the helper is invoked but not defined for **that agent** | helpers are per-agent: define them in the block of the agent that uses them |
| Changes have no effect | you edited `examples/emergency_hospital.pl` instead of the templates | the file is **generated**: edit `templates/` and run `python generate.py` |
| `[generate.py] expected exactly 1 marker '%%===BODY===' ... found 0/2` | template without the marker, or with a duplicated marker | every template must have **exactly one** `%%===BODY===` line |
| `[generate.py] patient pX: ward 'Y' not declared in config/wards` | `patients` references an undeclared ward | add the ward to `wards` or fix the patient |
| Bursts of duplicated alarms in the log | an agent publishes two messages back-to-back to the same recipient | it is a transport-layer artefact; the ward deduplicates (`\+ believes(urgency(...))`) and correctness is not compromised |

---

## 10. Files NOT to version

```
__pycache__/
*.pyc
```

`examples/emergency_hospital.pl` is **generated**, but it makes sense to version it anyway: it
makes the repository immediately runnable without having to run the generator first.
`baseline_dali2.log` should be kept: it is the reference the later runs are measured against.
