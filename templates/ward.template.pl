%% ============================================================
%% WARD - template
%% ============================================================
%% Expanded by the generator once per ward listed in config/wards.
%%
%% PLACEHOLDER:
%%   {{AGENT_NAME}} -> agent name, routing identity        e.g. ward_cardiology
%%   {{WARD}}       -> semantic attribute (logs, triage)   e.g. cardiology
%%   {{STAFF}}      -> the ward's staff establishment      e.g. ['Nurses'-4,'Doctors'-2,'Resuscitators'-2]
%%
%% NOTE: helpers are declared as helper(Head):-Body and invoked with
%%       helper(...), recursion included: bare clauses are not loaded.
%% ============================================================
%%===BODY===
:- agent({{AGENT_NAME}}, [cycle(1)]).

%% --- Beliefs injected by the generator + constants (same for every ward) ---
believes(my_ward({{WARD}})).                                         % placeholder {{WARD}}
believes(my_name({{AGENT_NAME}})).                                   % placeholder {{AGENT_NAME}} (routing)
believes(ward_staff({{STAFF}})).                                   % placeholder {{STAFF}}
believes(rrt_format(['Nurses'-2,'Doctors'-1,'Resuscitators'-1])).
believes(external_hr_request([])).
believes(lended_hr([])).

%% ---------------- EXTERNAL EVENTS (E) ----------------

shutdownE :>
    log("Shutting down agent...", []),
    believes(my_ward(Name)),
    send(logger, inform(log_event(shutdown, Name, []))),
    halt.

alarmE(TP, WR, PT) :>
    \+ believes(urgency(_,_,PT)),
    log("====== New urgency from: ~w by patient: ~w ======", [WR, PT]),
    do(def_urgency(TP, WR, PT)),
    believes(my_ward(W)),
    send(logger, inform(log_event(def_urgency, W, [TP, WR, PT]))).

%% --- Contract Net: evaluate the call for proposals, then bid or refuse ---
%% Does NOT deduct staff here, only on award (otherwise several bidders
%% would commit the same resources at the same time).
on_proposal(lend(Patient, Rec_Ward, N, D, R)) :-
    believes(my_name(Me)),
    Rec_Ward \== Me,
    helper(select_needy(['Nurses'-N, 'Doctors'-D, 'Resuscitators'-R], Requested)),
    believes(ward_staff(Staff)),
    helper(checkRRT(Requested, Staff, Needy)),
    (   Needy == []
    ->  helper(residual_capacity(Requested, Staff, Cost)),
        log("[BID] bidding for patient ~w: residual capacity ~w", [Patient, Cost]),
        send(hr_coordinator, propose(bid(Patient, Me, Cost)))
    ;   log("[REFUSE] cannot lend for patient ~w", [Patient]),
        send(hr_coordinator, refuse(lend(Patient, Me)))
    ).

%% Contest won: NOW deduct the staff and confirm to the broker
accept_proposalE(lend(Patient, Rec_Ward, N, D, R)) :>
    believes(my_name(Me)),
    helper(select_needy(['Nurses'-N, 'Doctors'-D, 'Resuscitators'-R], Requested)),
    believes(ward_staff(Staff)),
    helper(checkRRT(Requested, Staff, Needy)),
    (   Needy == []
    ->  helper(load_rrt(Requested, Staff, NewStaff)),
        retract_belief(ward_staff(Staff)),
        assert_belief(ward_staff(NewStaff)),
        believes(lended_hr(Old)),
        (   \+ member(Rec_Ward, Old)
        ->  append(Old, [Rec_Ward], New),
            retract_belief(lended_hr(Old)),
            assert_belief(lended_hr(New))
        ;   true
        ),
        log("[AWARD] contest won: lending for patient ~w to ~w", [Patient, Rec_Ward]),
        send(hr_coordinator, human_resource_lending(Patient, Rec_Ward, Me))
    ;   log("[AWARD] resources no longer available for patient ~w", [Patient]),
        send(hr_coordinator, refuse(lend(Patient, Me)))
    ).

%% Contest lost: no resource was committed, nothing to undo
reject_proposalE(lend(Patient, _Rec_Ward, _N, _D, _R)) :>
    log("[REJECTED] bid not selected for patient ~w", [Patient]).

human_resource_replyE(N,D,R,Receiver_Ward,Sender_Ward,Patient) :>
    log("====== External HR received from ward: ~w ======", [Sender_Ward]),
    believes(waiting_hr(Patient)),
    assert_belief(hr_req_received(Patient)),
    retract_belief(waiting_hr(Patient)),
    believes(external_hr_request(Help_req_list)),
    NeedyMap = ['Nurses'-N,'Doctors'-D,'Resuscitators'-R],
    log("HR received: ~w", [NeedyMap]),
    member(Patient-List, Help_req_list),
    believes(ward_staff(Staff)),
    log("before: ~w", [Staff]),
    helper(add_external_staff(List)),
    believes(ward_staff(StaffNew)),
    log("after: ~w", [StaffNew]),
    believes(rrt_format(Requested)),
    assert_belief(to_restore(N,D,R,Patient,Receiver_Ward,Sender_Ward)),
    helper(map_diff(StaffNew, Requested, Temp)),
    retract_belief(ward_staff(StaffNew)),
    assert_belief(ward_staff(Temp)),
    assert_belief(rrt_assigned(Patient)),
    %% acknowledge receipt: without the ack the broker resends (FIPA agree)
    send(hr_coordinator, agree(hr_received(Patient))).

human_resource_restore_wardE(N,D,R) :>
    log("====== Restoring ======", []),
    To_restore = ['Nurses'-N,'Doctors'-D,'Resuscitators'-R],
    believes(ward_staff(Old_staff)),
    log("before restore ~w", [Old_staff]),
    helper(map_sum(To_restore, Old_staff, Staff)),
    log("after restore ~w", [Staff]),
    retract_belief(ward_staff(Old_staff)),
    assert_belief(ward_staff(Staff)),
    member('Nurses'-Old_N, Old_staff),
    member('Doctors'-Old_D, Old_staff),
    member('Resuscitators'-Old_R, Old_staff),
    member('Nurses'-New_N, Staff),
    member('Doctors'-New_D, Staff),
    member('Resuscitators'-New_R, Staff),
    believes(my_ward(Ward_instance)),
    send(logger, inform(log_event(human_resource_restore_ward, Ward_instance,
                           [Old_N,Old_D,Old_R,New_N,New_D,New_R]))).

%% ---------------- INTERNAL EVENTS (I) ----------------
%% Argument-less head. The guard sits at the top of the body.

assign_rrtI :>
    believes(urgency(Type, Ward, Patient)),
    \+ believes(rrt_assigned(Patient)),
    \+ believes(waiting_hr(Patient)),
    log("===== Setting rapid rescue team for patient: ~w =====", [Patient]),
    believes(rrt_format(RRT)),
    believes(ward_staff(Staff)),
    believes(my_name(Me)),
    believes(external_hr_request(Help_req_list)),
    helper(checkRRT(RRT, Staff, NeedyMap)),
    \+ member(Patient-NeedyMap, Help_req_list),
    (   NeedyMap == []
    ->  helper(load_rrt(RRT, Staff, NewStaff)),
        retract_belief(ward_staff(Staff)),
        assert_belief(ward_staff(NewStaff)),
        assert_belief(rrt_assigned(Patient)),
        log("[OK] RRT regularly assigned to patient: ~w", [Patient]),
        log("Available staff after RRT assignment: ~w", [NewStaff]),
        Result = 1
    ;   Result = 0,
        assert_belief(waiting_hr(Patient)),
        helper(kv_to_need(NeedyMap, NeedList)),
        log("[WARN] Insufficient HR: ~w", [NeedList]),
        append(Help_req_list, [Patient-NeedyMap], New_help_req_list),
        retract_belief(external_hr_request(Help_req_list)),
        assert_belief(external_hr_request(New_help_req_list)),
        helper(get_value('Nurses', NeedyMap, 0, N)),
        helper(get_value('Doctors', NeedyMap, 0, D)),
        helper(get_value('Resuscitators', NeedyMap, 0, R)),
        send(hr_coordinator,
             human_resource_request('Nurses',N,'Doctors',D,'Resuscitators',R, Me, Patient))
    ),
    believes(my_ward(Wlog)),                                   % log source = my_ward
    send(logger, inform(log_event(assign_rrt, Wlog, [Result, Patient]))).
internal_event(assign_rrt, 0, forever, true, forever).
taking_charge_emergencyI :>
    believes(rrt_assigned(Patient)),
    \+ believes(waiting_hr(Patient)),
    \+ believes(emergency_timer(Patient, _)),
    helper(make_healthsensor_name(Patient, Sensor)),
    believes(my_ward(Instance)),
    log("=== taking_charge_emergency START === patient: ~w", [Patient]),
    send(Sensor, taking_charge_emergency),
    helper(random_time(T)),
    assert_belief(emergency_timer(Patient, T)),
    log("[TIMER STARTED] ~w ticks for patient: ~w", [T, Patient]),
    send(logger, inform(log_event(taking_charge_emergency, Instance, [Patient]))).
internal_event(taking_charge_emergency, 0, forever, true, forever).
tickI :>
    believes(emergency_timer(Patient, T)),
    ground(Patient), ground(T),
    log("[TICK] Patient ~w remaining: ~w", [Patient, T]),
    (   T > 1
    ->  T1 is T - 1,
        retract_belief(emergency_timer(Patient, T)),
        assert_belief(emergency_timer(Patient, T1))
    ;   retract_belief(emergency_timer(Patient, T)),
        log("[END EMERGENCY TRIGGER] Patient ~w", [Patient]),
        believes(rrt_assigned(Patient)),
        do(end_emergency(Patient))
    ).
internal_event(tick, 0, forever, true, forever).
%% ---------------- ACTIONS (A) ---------------- (invoked with do/1)

def_urgencyA(TP, WR, PT) :-
    ( retract_belief(urgency(TP,WR,PT)) -> true ; true ),
    assert_belief(urgency(TP,WR,PT)).

end_emergencyA(Patient) :-
    log("[END EMERGENCY] Releasing RRT for patient ~w", [Patient]),
    believes(my_name(My_name)),
    believes(external_hr_request(Help_req_list)),
    (   ( member(Patient-List, Help_req_list), believes(hr_req_received(Patient)) )
    ->  log("[RELEASE FROM EXTERNAL HR] external staff: ~w", [List]),
        believes(ward_staff(Staff)),
        believes(rrt_format(Format)),
        helper(map_diff(Format, List, Old_staff)),
        helper(map_sum(Staff, Old_staff, NewStaff)),
        retract_belief(ward_staff(Staff)),
        assert_belief(ward_staff(NewStaff)),
        log("staff after RRT release: ~w", [NewStaff]),
        select(Patient-List, Help_req_list, New_help_req_list),
        retract_belief(external_hr_request(Help_req_list)),
        assert_belief(external_hr_request(New_help_req_list)),
        retract_belief(hr_req_received(Patient)),
        retract_belief(waiting_hr(Patient))
    ;   log("[RELEASE INTERNAL RRT]", []),
        believes(rrt_format(Format)),
        believes(ward_staff(Staff)),
        helper(map_sum(Format, Staff, Old_staff)),
        retract_belief(ward_staff(Staff)),
        assert_belief(ward_staff(Old_staff)),
        log("staff after RRT release: ~w", [Old_staff])
    ),
    retract_belief(rrt_assigned(Patient)),
    helper(make_healthsensor_name(Patient, SensorName)),
    retract_belief(urgency(_,_,Patient)),
    believes(my_ward(Wlog)),                                    % log source = my_ward
    send(hr_coordinator, stop_send_req(My_name, Patient)),
    send(SensorName, emergency_handled),
    send(logger, inform(log_event(emergency_handled, Wlog, [Patient]))),
    (   believes(to_restore(N,D,R,Patient,Receiver_Ward,Sender_Ward))
    ->  retract_belief(to_restore(N,D,R,Patient,Receiver_Ward,Sender_Ward)),
        send(hr_coordinator,
             human_resource_restitution(N,D,R,Patient,Receiver_Ward,Sender_Ward))
    ;   true
    ).

%% ---------------- HELPER (forma helper(Head):-Body richiesta da DALI2) ----------------

helper(checkRRT(RRT, Staff, Needy)) :-
    helper(checkRRT(RRT, Staff, [], Needy)).
helper(checkRRT([], _, Acc, Acc)) :- !.
helper(checkRRT([Key-FVal | FT], Staff, Acc, Needy)) :-
    ( member(Key-EVal, Staff) -> true ; EVal = 0 ),
    ( EVal >= FVal -> NewAcc = Acc
    ; Missing is FVal - EVal, NewAcc = [Key-Missing | Acc] ),
    helper(checkRRT(FT, Staff, NewAcc, Needy)).

helper(kv_to_need([], [])).
helper(kv_to_need([K-V | T], [need(K,V) | NT])) :-
    helper(kv_to_need(T, NT)).

helper(get_value(Chiave, ListaCoppie, Default, Valore)) :-
    ( member(Chiave-Valore, ListaCoppie) -> true ; Valore = Default ).

helper(map_diff([], _, [])).
helper(map_diff([K-V1 | T], List2, [K-D | TD])) :-
    ( member(K-V2, List2) -> true ; V2 = 0 ),
    D is V1 - V2,
    helper(map_diff(T, List2, TD)).

helper(map_sum([], _, [])).
helper(map_sum([K-V1 | T], Staff, [K-D | TD])) :-
    ( member(K-V2, Staff) -> true ; V2 = 0 ),
    D is V1 + V2,
    helper(map_sum(T, Staff, TD)).

helper(load_rrt([], Staff, Staff)).
helper(load_rrt([Key-RRTVal | T], Staff, FinalStaff)) :-
    select(Key-StaffVal, Staff, Rest),
    NewVal is StaffVal - RRTVal,
    helper(load_rrt(T, [Key-NewVal | Rest], FinalStaff)).

%% the ward's residual capacity if it granted the loan: this is its bid.
%% Higher = less impacted ward = better bid.
helper(residual_capacity(Requested, Staff, Residual)) :-
    helper(load_rrt(Requested, Staff, After)),
    findall(V, member(_-V, After), Vs),
    sum_list(Vs, Residual).

helper(select_needy(List, Result)) :-
    findall(Key-Value, (member(Key-Value, List), Value > 0), Result).

helper(random_time(R)) :- random(NUM), R is integer(NUM * 10).

%% impuro (muta ward_staff): assert/retract -> assert_belief/retract_belief
helper(add_external_staff([])).
helper(add_external_staff([Hr-Num | Tail])) :-
    believes(ward_staff(Staff)),
    member(Hr-Val, Staff),
    NewVal is Val + Num,
    select(Hr-Val, Staff, Temp),
    append(Temp, [Hr-NewVal], NewStaff),
    retract_belief(ward_staff(Staff)),
    assert_belief(ward_staff(NewStaff)),
    helper(add_external_staff(Tail)).

%% naming scheme: health_sensor_<ward>_<patient>
helper(make_healthsensor_name(Patient, SensorName)) :-
    believes(my_ward(Ward)),
    atom_concat('health_sensor_', Ward, A1),
    atom_concat(A1, '_', A2),
    atom_concat(A2, Patient, SensorName).
