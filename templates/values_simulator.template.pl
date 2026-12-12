%% ============================================================
%% VALUES_SIMULATOR - blocco singleton
%% ============================================================
%% Generates randomised vital signs and sends them to every patient in
%% round-robin, with two separate internal events (one per vital sign) and a
%% single message per firing, on staggered periods.
%%
%% PLACEHOLDER:
%%   {{TARGETS}} -> for each patient:
%%                  believes(sim_hr_target(<patient>, health_sensor_<ward>_<patient>)).
%%                  believes(sim_oo_target(<patient>, health_sensor_<ward>_<patient>)).
%%
%% Ranges: HR 60..200, SpO2 84..93. An emergency fires only beyond the sensor
%% thresholds (HR>=180 or SpO2<89).
%% ============================================================
%%===BODY===
:- agent(values_simulator, [cycle(1)]).

{{TARGETS}}

%% --- HR: one message per firing, round-robin ---
send_random_hrI :>
    believes(sim_hr_target(P, S)),                             % first target
    helper(random_hr(HR)),
    log("Random HR for ~w: ~w", [P, HR]),
    send(S, new_hr(P, HR)),
    retract_belief(sim_hr_target(P, S)),                       % re-queue -> round-robin
    assert_belief(sim_hr_target(P, S)).
internal_event(send_random_hr, 3, forever, true, forever).

%% --- SpO2: one message per firing, independent rotation ---
send_random_ooI :>
    believes(sim_oo_target(P, S)),                             % first target
    helper(random_oo(OO)),
    log("Random SpO2 for ~w: ~w", [P, OO]),
    send(S, new_oo(P, OO)),
    retract_belief(sim_oo_target(P, S)),                       % re-queue -> round-robin
    assert_belief(sim_oo_target(P, S)).
internal_event(send_random_oo, 4, forever, true, forever).

%% randomiser helpers
helper(random_hr(HR)) :- random(NUM), HR is 60 + integer(NUM * 141).
helper(random_oo(OO)) :- random(NUM), OO is 84 + integer(NUM * 10).
