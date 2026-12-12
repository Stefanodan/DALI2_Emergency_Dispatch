%% ============================================================
%% GENERATED FILE - produced by generate.py - DO NOT EDIT BY HAND
%% To change the logic: edit the templates in templates/ and regenerate:
%%     python generate.py
%% Configuration sources: config/wards, config/patients
%% ============================================================

:- agent(ward_cardiology, [cycle(1)]).

%% --- Beliefs injected by the generator + constants (same for every ward) ---
believes(my_ward(cardiology)).                                         % placeholder cardiology
believes(my_name(ward_cardiology)).                                   % placeholder ward_cardiology (routing)
believes(ward_staff(['Nurses'-4,'Doctors'-2,'Resuscitators'-2])).                                   % placeholder ['Nurses'-4,'Doctors'-2,'Resuscitators'-2]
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

:- agent(ward_surgery, [cycle(1)]).

%% --- Beliefs injected by the generator + constants (same for every ward) ---
believes(my_ward(surgery)).                                         % placeholder surgery
believes(my_name(ward_surgery)).                                   % placeholder ward_surgery (routing)
believes(ward_staff(['Nurses'-0,'Doctors'-1,'Resuscitators'-1])).                                   % placeholder ['Nurses'-0,'Doctors'-1,'Resuscitators'-1]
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

:- agent(ward_icu, [cycle(1)]).

%% --- Beliefs injected by the generator + constants (same for every ward) ---
believes(my_ward(icu)).                                         % placeholder icu
believes(my_name(ward_icu)).                                   % placeholder ward_icu (routing)
believes(ward_staff(['Nurses'-4,'Doctors'-2,'Resuscitators'-2])).                                   % placeholder ['Nurses'-4,'Doctors'-2,'Resuscitators'-2]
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

:- agent(ward_pediatrics, [cycle(1)]).

%% --- Beliefs injected by the generator + constants (same for every ward) ---
believes(my_ward(pediatrics)).                                         % placeholder pediatrics
believes(my_name(ward_pediatrics)).                                   % placeholder ward_pediatrics (routing)
believes(ward_staff(['Nurses'-2,'Doctors'-1,'Resuscitators'-1])).                                   % placeholder ['Nurses'-2,'Doctors'-1,'Resuscitators'-1]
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

:- agent(health_sensor_cardiology_p1, [cycle(1)]).

believes(my_ward(cardiology)).                                    % injected by the generator
believes(my_patient(p1)).                              % injected by the generator
believes(alarm_to(ward_cardiology)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_cardiology_p3, [cycle(1)]).

believes(my_ward(cardiology)).                                    % injected by the generator
believes(my_patient(p3)).                              % injected by the generator
believes(alarm_to(ward_cardiology)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_surgery_p2, [cycle(1)]).

believes(my_ward(surgery)).                                    % injected by the generator
believes(my_patient(p2)).                              % injected by the generator
believes(alarm_to(ward_surgery)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_surgery_p5, [cycle(1)]).

believes(my_ward(surgery)).                                    % injected by the generator
believes(my_patient(p5)).                              % injected by the generator
believes(alarm_to(ward_surgery)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_icu_p4, [cycle(1)]).

believes(my_ward(icu)).                                    % injected by the generator
believes(my_patient(p4)).                              % injected by the generator
believes(alarm_to(ward_icu)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_pediatrics_p6, [cycle(1)]).

believes(my_ward(pediatrics)).                                    % injected by the generator
believes(my_patient(p6)).                              % injected by the generator
believes(alarm_to(ward_pediatrics)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_pediatrics_p7, [cycle(1)]).

believes(my_ward(pediatrics)).                                    % injected by the generator
believes(my_patient(p7)).                              % injected by the generator
believes(alarm_to(ward_pediatrics)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(health_sensor_surgery_p8, [cycle(1)]).

believes(my_ward(surgery)).                                    % injected by the generator
believes(my_patient(p8)).                              % injected by the generator
believes(alarm_to(ward_surgery)).                              % ward agent receiving the alarm (routing)
believes(trashold_hr(180)).
believes(trashold_o(89)).
believes(patient_taken_in_charge(0)).

new_hrE(Patient, HR) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_hr(V)), HR >= V,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a high hr: ~w", [Patient, HR]),
    send(WardAgent, alarm(high_hr, WardName, Pname)).

new_ooE(Patient, OO) :>
    believes(patient_taken_in_charge(0)),
    believes(trashold_o(V)), V > OO,
    believes(my_ward(WardName)),
    believes(my_patient(Pname)),
    believes(alarm_to(WardAgent)),                             % destination = ward_<ward>
    log("~w has a low SpO2: ~w", [Patient, OO]),
    send(WardAgent, alarm(low_o2, WardName, Pname)).

taking_charge_emergencyE :>
    log("Stop sending: emergency handled", []),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(1)).

emergency_handledE :>
    believes(my_ward(Ward_name)),
    log("Emergency handled by ward ~w", [Ward_name]),
    believes(patient_taken_in_charge(Old)),
    retract_belief(patient_taken_in_charge(Old)),
    assert_belief(patient_taken_in_charge(0)).

:- agent(hr_coordinator, [cycle(1)]).

%% --- injected configuration + initial state ---
believes(known_wards([ward_cardiology, ward_surgery, ward_icu, ward_pediatrics])).
believes(hr_requests([])).

%% ---------------- COMMUNICATION FILTER (priority queue) ----------------
%% Rescue requests take precedence over bids, which in turn come before
%% restitutions and housekeeping.
told(_, human_resource_request(_,_,_,_,_,_,_,_), 100).
told(_, human_resource_lending(_,_,_), 90).
told(_, propose(_), 80).
told(_, agree(_), 85).
told(_, refuse(_), 80).
told(_, human_resource_restitution(_,_,_,_,_,_), 70).
told(_, stop_send_req(_,_), 60).
told(_, shutdown, 10).

%% ---------------- EXTERNAL EVENTS (E) ----------------

shutdownE :>
    log("Shutting down agent...", []),
    halt.

%% A ward asks for help -> record it and open the contest (Contract Net, phase 1)
human_resource_requestE(Nurses,N,Doctors,D,Resuscitators,R, From, Patient) :>
    log("====== Request for HR for patient: ~w from ward: ~w ======", [Patient, From]),
    List = ['Nurses'-N,'Doctors'-D,'Resuscitators'-R],
    believes(hr_requests(Old)),
    \+ member(From-[Patient-_Vals], Old),
    helper(select_needy(List, Result)),
    append(Old, [From-[Patient-Result]], Requests),
    retract_belief(hr_requests(_)),
    assert_belief(hr_requests(Requests)),
    do(open_cfp(Patient, From, N, D, R)),
    send(logger, inform(log_event(human_resource_request, hr_coordinator, [N,D,R,From,Patient]))).

%% Bid from an available ward (FIPA propose -> on_proposal)
on_proposal(bid(Patient, Ward, Cost)) :-
    believes(cfp_open(Patient, _, _)),
    retract_belief(bid(Patient, Ward, _)),
    assert_belief(bid(Patient, Ward, Cost)),
    log("[BID] ~w offers residual capacity ~w for patient ~w", [Ward, Cost, Patient]).

%% Explicit refusal from a ward (FIPA refuse)
refuseE(lend(Patient, Ward)) :>
    log("[REFUSE] ~w cannot lend for patient ~w", [Ward, Patient]),
    send(logger, inform(log_event(human_resource_refuse, hr_coordinator, [Ward, Patient]))).

%% The winner confirms it deducted the staff -> forward to the requester
human_resource_lendingE(Patient, Receiver_Ward, Sender_Ward) :>
    retract_belief(awaiting_lending(Patient, _, _)),
    retract_belief(emergency_timer(Receiver_Ward,Patient,_)),
    believes(hr_requests(Requests)),
    member(Receiver_Ward-Value, Requests),
    member(Patient-Requested_staff, Value),
    %% --- removes the served entry AT LENDING TIME ---
    select(Patient-Requested_staff, Value, Inner_remainder),
    (   Inner_remainder == []
    ->  select(Receiver_Ward-Value, Requests, New_global)
    ;   select(Receiver_Ward-Value, Requests, Temp_global),
        append(Temp_global, [Receiver_Ward-Inner_remainder], New_global)
    ),
    retract_belief(hr_requests(Requests)),
    assert_belief(hr_requests(New_global)),
    log("===== HR lended by Ward: ~w to ~w =====", [Sender_Ward, Receiver_Ward]),
    helper(get_value('Nurses',Requested_staff,0,N)),
    helper(get_value('Doctors',Requested_staff,0,D)),
    helper(get_value('Resuscitators',Requested_staff,0,R)),
    send(Receiver_Ward, human_resource_reply(N,D,R,Receiver_Ward,Sender_Ward,Patient)),
    %% the reply can be lost: wait for an ack, otherwise resend
    retract_belief(awaiting_reply(Patient,_,_,_,_,_,_,_)),
    assert_belief(awaiting_reply(Patient,Receiver_Ward,Sender_Ward,N,D,R,5,3)),
    send(logger, inform(log_event(human_resource_lending, hr_coordinator, [N,D,R,Receiver_Ward,Sender_Ward,Patient]))).

%% Requester's ack: the staff has arrived (FIPA agree)
agreeE(hr_received(Patient)) :>
    retract_belief(awaiting_reply(Patient,_,_,_,_,_,_,_)),
    log("[ACK] staff for patient ~w has been received", [Patient]).

human_resource_restitutionE(N,D,R,Patient,Receiver_Ward,Sender_Ward) :>
    log("===== HR restitution to Ward ~w from ~w =====", [Sender_Ward, Receiver_Ward]),
    believes(hr_requests(Req)),
    %% --- removes the entry at GLOBAL level, not from the inner map ---
    (   ( member(Receiver_Ward-Ward_receiver_map, Req),
          select(Patient-_List, Ward_receiver_map, Inner_remainder) )
    ->  (   Inner_remainder == []
        ->  select(Receiver_Ward-Ward_receiver_map, Req, New_global)
        ;   select(Receiver_Ward-Ward_receiver_map, Req, Temp_global),
            append(Temp_global, [Receiver_Ward-Inner_remainder], New_global)
        ),
        retract_belief(hr_requests(Req)),
        assert_belief(hr_requests(New_global)),
        log("====== NEW HR REQUESTS: ~w ======", [New_global])
    ;   log("[restitution] no pending entry for ~w patient ~w", [Receiver_Ward, Patient])
    ),
    log("====== RELEASED: N ~w D ~w R ~w", [N,D,R]),
    retract_belief(sended_req(Receiver_Ward,Patient)),
    send(Sender_Ward, human_resource_restore_ward(N,D,R)),
    send(logger, inform(log_event(human_resource_restitution, hr_coordinator, [N,D,R,Patient,Receiver_Ward,Sender_Ward]))).

stop_send_reqE(Receiver_Ward, Patient) :>
    believes(hr_requests(Req)),
    (   believes(sended_req(Receiver_Ward, Patient))
    ->  log("HR request for ~w patient ~w still in flight - not releasing", [Receiver_Ward, Patient])
    ;   (   ( member(Receiver_Ward-Ward_receiver_map, Req),
              select(Patient-_List, Ward_receiver_map, Inner_remainder) )
        ->  (   Inner_remainder == []
            ->  select(Receiver_Ward-Ward_receiver_map, Req, New_global)
            ;   select(Receiver_Ward-Ward_receiver_map, Req, Temp_global),
                append(Temp_global, [Receiver_Ward-Inner_remainder], New_global)
            ),
            retract_belief(hr_requests(Req)),
            assert_belief(hr_requests(New_global)),
            retract_belief(cfp_open(Patient,_,_)),
            retract_belief(bid(Patient,_,_)),
            retract_belief(awaiting_lending(Patient,_,_)),
            retract_belief(awaiting_reply(Patient,_,_,_,_,_,_,_)),
            retract_belief(emergency_timer(Receiver_Ward,Patient,_)),
            log("HR request for ~w patient ~w released", [Receiver_Ward, Patient])
        ;   log("No pending HR request for ~w patient ~w to release", [Receiver_Ward, Patient])
        )
    ).

%% ---------------- ACTIONS (A) ----------------

%% Opens the contest: clears previous state and issues the call for proposals
open_cfpA(Patient, ReqWard, N, D, R) :-
    retract_belief(cfp_open(Patient, _, _)),
    retract_belief(bid(Patient, _, _)),
    assert_belief(cfp_open(Patient, ReqWard, 3)),
    broadcast(propose(lend(Patient, ReqWard, N, D, R))),
    log("[CFP] call for proposals for patient ~w (requested by ~w): ~w/~w/~w",
        [Patient, ReqWard, N, D, R]).

%% ---------------- INTERNAL EVENTS (I) ----------------
%% Argument-less head; the guard sits at the head of the body.

%% Contest deadline: rank the bids and award (Contract Net, phase 3)
cfp_deadlineI :>
    believes(cfp_open(Patient, ReqWard, T)),
    ground(Patient), ground(T),
    (   T > 1
    ->  T1 is T - 1,
        retract_belief(cfp_open(Patient, ReqWard, T)),
        assert_belief(cfp_open(Patient, ReqWard, T1))
    ;   retract_belief(cfp_open(Patient, ReqWard, T)),
        believes(hr_requests(Requests)),
        member(ReqWard-Values, Requests),
        member(Patient-Req, Values),
        helper(get_value('Nurses',Req,0,N)),
        helper(get_value('Doctors',Req,0,D)),
        helper(get_value('Resuscitators',Req,0,R)),
        findall(C-W, believes(bid(Patient, W, C)), Bids),
        (   Bids == []
        ->  log("[CFP CLOSED] no bids for patient ~w -> backoff", [Patient]),
            retract_belief(emergency_timer(ReqWard,Patient,_)),
            assert_belief(emergency_timer(ReqWard,Patient,10))
        ;   sort(0, @>=, Bids, [BestCost-Winner | _]),
            log("[AWARD] ~w wins the contest for patient ~w (residual capacity ~w)",
                [Winner, Patient, BestCost]),
            accept_proposal(Winner, lend(Patient, ReqWard, N, D, R)),
            findall(W2, believes(bid(Patient, W2, _)), Bidders),
            helper(reject_losers(Bidders, Winner, lend(Patient, ReqWard, N, D, R))),
            retract_belief(bid(Patient, _, _)),
            retract_belief(awaiting_lending(Patient, _, _)),
            assert_belief(awaiting_lending(Patient, ReqWard, 5)),
            send(logger, inform(log_event(award, hr_coordinator, [Winner, Patient, BestCost])))
        )
    ).
internal_event(cfp_deadline, 0, forever, true, forever).

%% Safety net: if the winner does not confirm the loan, retry
award_timeoutI :>
    believes(awaiting_lending(Patient, ReqWard, T)),
    ground(Patient), ground(T),
    (   T > 1
    ->  T1 is T - 1,
        retract_belief(awaiting_lending(Patient, ReqWard, T)),
        assert_belief(awaiting_lending(Patient, ReqWard, T1))
    ;   retract_belief(awaiting_lending(Patient, ReqWard, T)),
        log("[AWARD TIMEOUT] winner did not confirm for ~w -> backoff", [Patient]),
        retract_belief(emergency_timer(ReqWard,Patient,_)),
        assert_belief(emergency_timer(ReqWard,Patient,5))
    ).
internal_event(award_timeout, 0, forever, true, forever).

%% Reply delivery: if the requester does not confirm, the reply is resent; once the
%% attempt budget is exhausted the staff is returned to the lender (no resources lost)
reply_timeoutI :>
    believes(awaiting_reply(Patient,ReqWard,Sender,N,D,R,T,Retries)),
    ground(Patient), ground(T),
    (   T > 1
    ->  T1 is T - 1,
        retract_belief(awaiting_reply(Patient,ReqWard,Sender,N,D,R,T,Retries)),
        assert_belief(awaiting_reply(Patient,ReqWard,Sender,N,D,R,T1,Retries))
    ;   retract_belief(awaiting_reply(Patient,ReqWard,Sender,N,D,R,T,Retries)),
        (   Retries > 0
        ->  R1 is Retries - 1,
            log("[REPLY TIMEOUT] ~w did not confirm for ~w: resending (attempts left ~w)",
                [ReqWard, Patient, R1]),
            send(ReqWard, human_resource_reply(N,D,R,ReqWard,Sender,Patient)),
            assert_belief(awaiting_reply(Patient,ReqWard,Sender,N,D,R,5,R1))
        ;   log("[REPLY GIVE UP] ~w not responding for ~w: returning staff to ~w",
                [ReqWard, Patient, Sender]),
            send(Sender, human_resource_restore_ward(N,D,R)),
            send(logger, inform(log_event(reply_giveup, hr_coordinator, [ReqWard,Patient,Sender])))
        )
    ).
internal_event(reply_timeout, 0, forever, true, forever).

%% Backoff: on expiry, reopen the contest for the still-pending request
timeout_tickI :>
    believes(emergency_timer(From,Patient,T)),
    believes(hr_requests(Requests)),
    member(From-Value, Requests),
    member(Patient-Req, Value),
    (   T > 1
    ->  T1 is T - 1,
        retract_belief(emergency_timer(From,Patient,_)),
        assert_belief(emergency_timer(From,Patient,T1))
    ;   retract_belief(emergency_timer(From,Patient,_)),
        log("[RETRY] reopening the contest for patient ~w", [Patient]),
        helper(get_value('Nurses',Req,0,N)),
        helper(get_value('Doctors',Req,0,D)),
        helper(get_value('Resuscitators',Req,0,R)),
        do(open_cfp(Patient, From, N, D, R))
    ).
internal_event(timeout_tick, 0, forever, true, forever).

%% ---------------- HELPERS ----------------

helper(select_needy(List, Result)) :-
    findall(Key-Value, (member(Key-Value, List), Value > 0), Result).

helper(get_value(Chiave, ListaCoppie, Default, Valore)) :-
    ( member(Chiave-Valore, ListaCoppie) -> true ; Valore = Default ).

%% Sends reject_proposal to every bidder except the winner
helper(reject_losers([], _, _)).
helper(reject_losers([W | Ws], Winner, Action)) :-
    ( W == Winner -> true ; reject_proposal(W, Action) ),
    helper(reject_losers(Ws, Winner, Action)).

:- agent(values_simulator, [cycle(1)]).

believes(sim_hr_target(p1, health_sensor_cardiology_p1)).
believes(sim_hr_target(p3, health_sensor_cardiology_p3)).
believes(sim_hr_target(p2, health_sensor_surgery_p2)).
believes(sim_hr_target(p5, health_sensor_surgery_p5)).
believes(sim_hr_target(p4, health_sensor_icu_p4)).
believes(sim_hr_target(p6, health_sensor_pediatrics_p6)).
believes(sim_hr_target(p7, health_sensor_pediatrics_p7)).
believes(sim_hr_target(p8, health_sensor_surgery_p8)).
believes(sim_oo_target(p1, health_sensor_cardiology_p1)).
believes(sim_oo_target(p3, health_sensor_cardiology_p3)).
believes(sim_oo_target(p2, health_sensor_surgery_p2)).
believes(sim_oo_target(p5, health_sensor_surgery_p5)).
believes(sim_oo_target(p4, health_sensor_icu_p4)).
believes(sim_oo_target(p6, health_sensor_pediatrics_p6)).
believes(sim_oo_target(p7, health_sensor_pediatrics_p7)).
believes(sim_oo_target(p8, health_sensor_surgery_p8)).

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

:- agent(logger, [cycle(1)]).

informE(log_event(Type, Source, Data)) :>
    log("LOG [~w] from ~w: ~w", [Type, Source, Data]).
