-module(glered_ffi).

-export([identity/1, inet6/0, tls_file_option/1, values/1,
         ref_to_pid/1, connect/5, close/1,
         command/3, pipeline/3, command_async/4, pipeline_async/4,
         deactivate/1, reactivate/1, set_read_only/2,
         cluster_connect/5, cluster_command/5, cluster_pipeline/5,
         cluster_command_async/5, cluster_pipeline_async/5,
         cluster_primaries/1, cluster_nodes/1, cluster_connect_node/2,
         cluster_update_slots/2, slot/1]).

identity(X) -> X.

inet6() -> inet6.

tls_file_option({Name, Value}) ->
    {Name, unicode:characters_to_list(Value)}.

ref_to_pid(Pid) when is_pid(Pid) ->
    {ok, Pid};
ref_to_pid(Name) when is_atom(Name) ->
    case whereis(Name) of
        Pid when is_pid(Pid) -> {ok, Pid};
        _ -> {error, nil}
    end.

%% Starting and stopping

connect(Address, Config, FetchNodeId, Subjects, Name) ->
    start(Name, Subjects, fun connection_event/1, fun(InfoPid) ->
        {Host, Port} = encode_address(Address),
        Opts = [{info_pid, InfoPid}, {use_cluster_id, FetchNodeId}
                | client_options(Config, [Host])],
        glered_ered:connect(Host, Port, Opts)
    end).

cluster_connect(Addresses, Config, Options, Subjects, Name) ->
    start(Name, Subjects, fun cluster_event/1, fun(InfoPid) ->
        Addrs = [encode_address(A) || A <- Addresses],
        ClientOpts = client_options(Config, [Host || {Host, _} <- Addrs]),
        InfoPids = [InfoPid || InfoPid =/= none],
        glered_ered_cluster:connect(Addrs, [{info_pid, InfoPids},
                                     {client_opts, ClientOpts} | Options])
    end).

start(Name, Subjects, Decode, Connect) ->
    Forwarder = start_forwarder(Subjects, Decode),
    Result = try Connect(Forwarder) of
                 {ok, Pid} -> register_name(Name, Pid);
                 {error, glered_ered_not_started} -> {error, application_not_started};
                 {error, Reason} -> {error, {start_failed, Reason}}
             catch
                 throw:{certificates_unavailable, _} = Error -> {error, Error};
                 %% ered doesn't handle errors from its supervisors.
                 error:{try_clause, {error, Reason}} -> {error, {start_failed, Reason}};
                 error:{badmatch, {error, Reason}} -> {error, {start_failed, Reason}};
                 _:Reason -> {error, {start_failed, Reason}}
             end,
    case {Forwarder, Result} of
        {none, _} -> ok;
        {_, {ok, Client}} -> Forwarder ! {glered_watch, Client};
        {_, {error, _}} -> Forwarder ! glered_stop
    end,
    Result.

register_name(none, Pid) ->
    {ok, Pid};
register_name({some, Name}, Pid) ->
    try register(Name, Pid) of
        true -> {ok, Pid}
    catch
        error:badarg ->
            close(Pid),
            case whereis(Name) of
                undefined -> {error, {start_failed, client_stopped}};
                _ -> {error, name_already_registered}
            end
    end.

close(Ref) ->
    try gen_server:stop(Ref) of
        ok -> nil
    catch
        exit:_ -> nil
    end.

%% Info messages are untyped and sent to a pid. This process converts them and
%% sends them to subjects, until the client is gone.
start_forwarder([], _Decode) ->
    none;
start_forwarder(Subjects, Decode) ->
    Parent = self(),
    spawn(fun() -> forward(lists:reverse(Subjects), Decode, monitor(process, Parent)) end).

forward(Subjects, Decode, Monitor) ->
    receive
        {glered_watch, Pid} ->
            demonitor(Monitor, [flush]),
            forward(Subjects, Decode, monitor(process, Pid));
        {'DOWN', Monitor, process, _, _} ->
            ok;
        glered_stop ->
            ok;
        #{msg_type := _} = Msg ->
            Event = Decode(Msg),
            [send(Subject, Event) || Subject <- Subjects],
            forward(Subjects, Decode, Monitor);
        _ ->
            forward(Subjects, Decode, Monitor)
    end.

%% Sending to a named subject fails if the name is not registered.
send(Subject, Event) ->
    try gleam@erlang@process:send(Subject, Event)
    catch _:_ -> nil
    end.

%% Options

%% ered uses the last one of the client options, but the first one of the
%% connection options.
client_options({config, Client, Connection, Socket0, Tls}, Hosts) ->
    Socket = case lists:any(fun is_ipv6/1, Hosts) of
                 true -> [inet6 | lists:delete(inet6, Socket0)];
                 false -> Socket0
             end,
    Transport = case Tls of
                    none -> [{tcp_options, Socket}];
                    %% The TCP options are ignored by ered when using TLS.
                    {some, T} -> [{tls_options, tls_options(T) ++ Socket}]
                end,
    lists:reverse(Client) ++ [{connection_opts, Transport ++ Connection}].

tls_options({tls, Verification, ServerName, Custom}) ->
    Verify = case Verification of
                 no_verification ->
                     [{verify, verify_none}];
                 system_certificates ->
                     [{cacerts, system_certificates()} | verify_peer()];
                 {ca_certificate_file, Path} ->
                     [{cacertfile, unicode:characters_to_list(Path)} | verify_peer()]
             end,
    Name = case ServerName of
               none -> [];
               {some, N} -> [{server_name_indication, unicode:characters_to_list(N)}]
           end,
    Custom ++ [Opt || {Key, _} = Opt <- Verify ++ Name,
                      not lists:keymember(Key, 1, Custom)].

verify_peer() ->
    Match = public_key:pkix_verify_hostname_match_fun(https),
    [{verify, verify_peer}, {customize_hostname_check, [{match_fun, Match}]}].

system_certificates() ->
    try public_key:cacerts_get()
    catch _:Reason -> throw({certificates_unavailable, Reason})
    end.

is_ipv6(Host) when is_list(Host) ->
    case inet:parse_ipv6strict_address(Host) of
        {ok, _} -> true;
        {error, _} -> false
    end;
is_ipv6(_) ->
    false.

%% Commands

command(Ref, Command, Options) ->
    call(fun() ->
        reply(glered_ered:command(Ref, encode(Command), request_options(Options)))
    end).

pipeline(_Ref, [], _Options) ->
    {ok, []};
pipeline(Ref, Commands, Options) ->
    call(fun() ->
        replies(glered_ered:command(Ref, encode_all(Commands), request_options(Options)))
    end).

command_async(Ref, Command, Callback, Options) ->
    glered_ered:command_async(Ref, encode(Command),
                       fun(Reply) -> Callback(reply(Reply)) end,
                       request_options(Options)),
    nil.

pipeline_async(_Ref, [], Callback, _Options) ->
    Callback({ok, []}),
    nil;
pipeline_async(Ref, Commands, Callback, Options) ->
    glered_ered:command_async(Ref, encode_all(Commands),
                       fun(Reply) -> Callback(replies(Reply)) end,
                       request_options(Options)),
    nil.

deactivate(Ref) ->
    glered_ered_client:deactivate(Ref),
    nil.

reactivate(Ref) ->
    glered_ered_client:reactivate(Ref),
    nil.

set_read_only(Ref, true) ->
    glered_ered_client:set_readonly_mode(Ref),
    nil;
set_read_only(Ref, false) ->
    glered_ered_client:set_readwrite_mode(Ref),
    nil.

cluster_command(Ref, Target, Command, Key, Options) ->
    call(fun() ->
        reply(cluster_call(Ref, Target, encode(Command), Key, Options))
    end).

cluster_pipeline(_Ref, _Target, [], _Key, _Options) ->
    {ok, []};
cluster_pipeline(Ref, Target, Commands, Key, Options) ->
    call(fun() ->
        replies(cluster_call(Ref, Target, encode_all(Commands), Key, Options))
    end).

cluster_call(Ref, primary_node, Command, Key, Options) ->
    glered_ered_cluster:command(Ref, Command, hash_tag(Key), request_options(Options));
cluster_call(Ref, replica_node, Command, Key, Options) ->
    glered_ered_cluster:command_replica(Ref, Command, hash_tag(Key), request_options(Options)).

cluster_command_async(Ref, Command, Key, Callback, Options) ->
    glered_ered_cluster:command_async(Ref, encode(Command), hash_tag(Key),
                               fun(Reply) -> Callback(reply(Reply)) end,
                               request_options(Options)),
    nil.

cluster_pipeline_async(_Ref, [], _Key, Callback, _Options) ->
    Callback({ok, []}),
    nil;
cluster_pipeline_async(Ref, Commands, Key, Callback, Options) ->
    glered_ered_cluster:command_async(Ref, encode_all(Commands), hash_tag(Key),
                               fun(Reply) -> Callback(replies(Reply)) end,
                               request_options(Options)),
    nil.

cluster_primaries(Ref) ->
    call(fun() -> {ok, glered_ered_cluster:get_clients(Ref)} end).

cluster_nodes(Ref) ->
    call(fun() ->
        {ok, [{decode_address(Addr), Pid}
              || {Addr, Pid} <- maps:to_list(glered_ered_cluster:get_addr_to_client_map(Ref))]}
    end).

cluster_connect_node(Ref, Address) ->
    call(fun() -> {ok, glered_ered_cluster:connect_node(Ref, encode_address(Address))} end).

cluster_update_slots(Ref, none) ->
    glered_ered_cluster:update_slots(Ref),
    nil;
cluster_update_slots(Ref, {some, Pid}) ->
    glered_ered_cluster:update_slots(Ref, Pid),
    nil.

slot(Key) ->
    glered_ered_lib:hash(hash_tag(Key)).

%% ered hashes the key it is given as is, so the hash tag has to be extracted.
hash_tag(Key) ->
    case binary:split(Key, <<"{">>) of
        [_, Rest] ->
            case binary:split(Rest, <<"}">>) of
                [Tag, _] when Tag =/= <<>> -> Tag;
                _ -> Key
            end;
        [_] ->
            Key
    end.

encode(Command) ->
    glered@command:to_list(Command).

encode_all(Commands) ->
    [encode(Command) || Command <- Commands].

request_options({request_options, Timeout, BufferTime}) ->
    T = case Timeout of
            none -> infinity;
            {some, Ms} -> Ms
        end,
    #{timeout => T, buffer_time => BufferTime}.

%% Failures of gen_server calls are exits.
call(Fun) ->
    try Fun()
    catch
        exit:{timeout, {gen_server, call, _}} -> {error, request_timeout};
        exit:{noproc, {gen_server, call, _}} -> {error, client_not_running};
        exit:{Reason, {gen_server, call, _}} -> {error, {client_stopped, Reason}}
    end.

%% Replies

reply({ok, {error, Error}}) ->
    {error, {command_failed, server_error(Error)}};
reply({ok, {attribute, {error, Error}, _}}) ->
    {error, {command_failed, server_error(Error)}};
reply({ok, Value}) ->
    {ok, value(Value)};
reply({error, Reason}) ->
    {error, request_error(Reason)}.

replies({ok, Values}) ->
    {ok, [pipeline_reply(Value) || Value <- Values]};
replies({error, Reason}) ->
    {error, request_error(Reason)}.

pipeline_reply({error, Error}) -> {error, server_error(Error)};
pipeline_reply({attribute, {error, Error}, _}) -> {error, server_error(Error)};
pipeline_reply(Value) -> {ok, value(Value)}.

request_error(Reason)
  when Reason =:= queue_overflow; Reason =:= node_down;
       Reason =:= node_deactivated; Reason =:= unmapped_slot;
       Reason =:= no_replica; Reason =:= client_down ->
    Reason;
request_error({client_stopped, _} = Error) ->
    Error;
request_error(Reason) ->
    %% The exit reason of a client that crashed.
    {client_stopped, Reason}.

server_error(Error) ->
    Text = to_string(Error),
    case binary:split(Text, <<" ">>) of
        [Code, Message] -> {server_error, Code, Message};
        [Code] -> {server_error, Code, <<>>}
    end.

values(List) ->
    [value(Value) || Value <- List].

value(undefined) -> null;
value(inf) -> infinity;
value(neg_inf) -> negative_infinity;
value(nan) -> not_a_number;
value(Bool) when is_boolean(Bool) -> {boolean, Bool};
value(Bin) when is_binary(Bin) -> {bulk_string, Bin};
value(Int) when is_integer(Int) -> {integer, Int};
value(Float) when is_float(Float) -> {double, Float};
value({error, Error}) -> {error_value, server_error(Error)};
value({attribute, Value, Attributes}) -> {attributed, value(Value), map(Attributes)};
value({push, Values}) -> {pushed, values(Values)};
value(List) when is_list(List) -> {array, values(List)};
value({set, Set}) ->
    {set, gleam@set:from_list(values(sets:to_list(Set)))};
value(Map) when is_map(Map) ->
    {map, map(Map)}.

map(Map) ->
    maps:from_list([{value(K), value(V)} || {K, V} <- maps:to_list(Map)]).

%% Events

connection_event(#{msg_type := Type, reason := Reason, addr := Addr, client_id := Pid} = Msg) ->
    NodeId = case Msg of
                 #{cluster_id := Id} -> {some, Id};
                 _ -> none
             end,
    {connection_event, connection_status(Type, Reason), decode_address(Addr), Pid, NodeId}.

connection_status(init_error, Errors) when is_list(Errors) ->
    {init_rejected, [server_error(Error) || Error <- Errors]};
connection_status(init_error, Reason) ->
    {init_interrupted, Reason};
connection_status(Type, Reason)
  when Type =:= connect_error; Type =:= socket_closed; Type =:= client_stopped ->
    {Type, Reason};
connection_status(Type, none) ->
    Type.

cluster_event(#{msg_type := cluster_ok}) ->
    cluster_ok;
cluster_event(#{msg_type := cluster_not_ok, reason := Reason}) ->
    {cluster_not_ok, case Reason of
                         master_down -> primary_down;
                         master_queue_full -> primary_queue_full;
                         _ -> Reason
                     end};
cluster_event(#{msg_type := slot_map_updated, slot_map := Map, map_version := Version, addr := Addr}) ->
    {slot_map_updated, [slot_range(Range) || Range <- glered_ered_lib:slotmap_sort(Map)],
     Version, decode_address(Addr)};
cluster_event(#{msg_type := cluster_slots_error_response, response := empty, addr := Addr}) ->
    {slot_map_empty, decode_address(Addr)};
cluster_event(#{msg_type := cluster_slots_error_response, response := Error, addr := Addr}) ->
    {slot_map_rejected, server_error(Error), decode_address(Addr)};
cluster_event(#{msg_type := cluster_stopped, reason := Reason}) ->
    {cluster_stopped, Reason};
cluster_event(#{master := IsPrimary} = Msg) ->
    Role = case IsPrimary of
               true -> primary;
               false -> replica
           end,
    {node_event, Role, connection_event(Msg)}.

slot_range([First, Last, Primary | Replicas]) ->
    {slot_range, First, Last, slot_node(Primary), [slot_node(R) || R <- Replicas]}.

slot_node([Host, Port | Rest]) ->
    Id = case Rest of
             [I | _] when is_binary(I) -> I;
             _ -> <<>>
         end,
    {node, decode_address({Host, Port}), Id}.

%% Addresses

encode_address({tcp, Host, Port}) ->
    {unicode:characters_to_list(Host), Port};
encode_address({unix_socket, Path}) ->
    {{local, Path}, 0}.

decode_address({{local, Path}, _}) ->
    {unix_socket, to_string(Path)};
decode_address({undefined, Port}) ->
    {tcp, <<>>, Port};
decode_address({Host, Port}) ->
    {tcp, to_string(Host), Port}.

to_string(Data) ->
    case unicode:characters_to_binary(Data) of
        Bin when is_binary(Bin) -> Bin;
        _ -> unicode:characters_to_binary(Data, latin1)
    end.
