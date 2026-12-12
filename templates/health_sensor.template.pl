%% ============================================================
%% HEALTH_SENSOR - template
%% ============================================================
%% Expanded by the generator once per patient listed in config/patients.
%% Compares vital signs against two thresholds and alarms its own ward.
%%
%% PLACEHOLDER:
%%   {{AGENT_NAME}} -> health_sensor_<ward>_<patient>
%%   {{WARD}}       -> ward of stay                        e.g. cardiology
%%   {{PATIENT}}    -> patient id                          e.g. p1
%% ============================================================
%%===BODY===
:- agent({{AGENT_NAME}}, [cycle(1)]).

believes(my_ward({{WARD}})).                                    % injected by the generator
believes(my_patient({{PATIENT}})).                              % injected by the generator
believes(alarm_to(ward_{{WARD}})).                              % ward agent receiving the alarm (routing)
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
