%% ============================================================
%% HR_COORDINATOR - blocco singleton
%% ============================================================
%% Human-resource broker. Mediates every staff loan between wards
%% through the FIPA Contract Net Protocol:
%%
%%   1. broadcast(propose(lend(...)))       call for proposals to every ward
%%   2. propose(bid(Patient,Ward,Cost))     bid from an available ward
%%      refuse(lend(Patient,Ward))          refusal from an unavailable ward
%%   3. accept_proposal(winner, ...)        award to the best bid
%%      reject_proposal(losers, ...)        rejection of the other bids
%%
%% Wards never communicate directly with each other.
%%
%% PLACEHOLDER:
%%   {{WARDS}} -> list of ward agent names, e.g. [ward_cardiology, ward_surgery]
%%
%% hr_requests/1 is a single mutable structure: every assert_belief must be
%% preceded by the matching retract_belief.
%% ============================================================
%%===BODY===
:- agent(hr_coordinator, [cycle(1)]).

%% --- injected configuration + initial state ---
believes(known_wards({{WARDS}})).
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
