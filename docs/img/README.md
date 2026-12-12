# Screenshots

Images used in the project `README.md`. Save them here **with these exact names**, so the links
keep working.

| File | What it shows |
|---|---|
| `01-dashboard.png` | Web UI: dashboard with the **14 active agents**, unified real-time log, side panels. |
| `02-send-event.png` | Web UI: **Send Event** panel with the manual injection `new_oo(p1,80)` towards `health_sensor_cardiology_p1`. |
| `03-emergency-cycle.png` | Log: the **full cycle** triggered by the injected event — sensor below threshold → `alarm` → `def_urgency` → RRT assigned → `taking_charge_emergency` (and possibly `END EMERGENCY`). |
| `04-contract-net-cfp.png` | Log: insufficient internal staff → `human_resource_request` → the broker opens the contest with `broadcast(propose(lend(...)))` to **all** wards. |
| `05-contract-net-award.png` | Log: the wards' **bids** (`[BID]` with residual capacity), the `[AWARD]` to the best one, and the `reject_proposal` messages to the others. |
| `06-metrics.png` | Terminal: output of `python scripts/compare_metrics.py baseline_dali2.log`. |

## Notes

- `03` and `05` are the two most informative images: the first shows an emergency end-to-end, the
  second the **real competition** between bidders (that is what distinguishes the Contract Net
  from a plain forwarding scheme).
- To capture `04`/`05` a 2/1/1 ward must have **two emergencies at once**. If it does not happen
  on its own, force the loan by lowering the staff in `config/wards`
  (see `docs/USAGE.md §8`) and regenerate.
- Optional extras: the closing of the loan (`human_resource_lending` → `human_resource_reply` →
  `agree`), the agent list in the log filter, or the agent inspector showing a ward's beliefs.
