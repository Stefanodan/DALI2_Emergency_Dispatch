%% ============================================================
%% LOGGER - blocco singleton
%% ============================================================
%% Centralised event log. Receives events through the FIPA inform primitive.
%% ============================================================
%%===BODY===
:- agent(logger, [cycle(1)]).

informE(log_event(Type, Source, Data)) :>
    log("LOG [~w] from ~w: ~w", [Type, Source, Data]).
