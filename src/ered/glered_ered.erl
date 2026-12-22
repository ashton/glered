%% From https://github.com/Ericsson/ered at commit 7d34e9f08116d3de4eab78ec7ba2ecc79dfea44a,
%% modified by scripts/vendor_ered.sh of glered.
%%
%% Copyright 2022 Ericsson AB
%%
%% Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:
%%
%% The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.
%%
%% THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
-module(glered_ered).

%% External API for using connecting and sending commands to a single server
%% node. For the cluster API, use the glered_ered_cluster module.

%% API
-export([connect/3,
         close/1,
         command/2, command/3,
         command_async/3, command_async/4]).

-export_type([opt/0,
              addr/0,
              host/0,
              command/0,
              reply/0,
              reply_fun/0,
              req_opts/0,
              client_ref/0]).

%%%===================================================================
%%% Definitions
%%%===================================================================

-type opt()         :: glered_ered_client:opt().
-type addr()        :: {host(), inet:port_number()}.
-type host()        :: inet:socket_address() | inet:hostname().
-type command()     :: glered_ered_command:command().
-type reply()       :: glered_ered_client:reply() | {error, unmapped_slot | client_down}.
-type reply_fun()   :: glered_ered_client:reply_fun().
-type req_opts()    :: #{timeout => timeout(), buffer_time => non_neg_integer()}.
-type client_ref()  :: gen_server:server_ref().

%%%===================================================================
%%% API
%%%===================================================================

%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
-spec connect(host(), inet:port_number(), [opt()]) -> {ok, pid()} | {error, term()}.
%%
%% Open a single client connection to a node.
%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
connect(Host, Port, Opts) ->
    glered_ered_client:connect(Host, Port, Opts).

%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
-spec close(client_ref()) -> ok.
%%
%% Closes the connection to a single node.
%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
close(Pid) ->
    glered_ered_client:close(Pid).

%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
-spec command(client_ref(), command()) -> reply().
-spec command(client_ref(), command(), timeout() | req_opts()) -> reply().
%%
%% Send a command.
%% If the command is a single command then it is represented as a
%% list of binaries where the first binary is the command name
%% to execute and the rest of the binaries are the arguments.
%% If the command is a pipeline, e.g. multiple commands to executed
%% then, it's represented as a list of lists of binaries.
%% Omitting timeout is the same as setting the timeout to infinity.
%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
command(Pid, Command) ->
    glered_ered_client:command(Pid, Command, infinity).
command(Pid, Command, Timeout) when is_integer(Timeout); Timeout =:= infinity ->
    glered_ered_client:command(Pid, Command, Timeout);
command(Pid, Command, Opts) when is_map(Opts) ->
    glered_ered_client:command(Pid, Command, Opts).

%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
-spec command_async(client_ref(), command(), fun((reply()) -> any())) -> ok.
-spec command_async(client_ref(), command(), fun((reply()) -> any()), req_opts()) -> ok.
%%
%% Like command/2,3 but asynchronous. Instead of returning the reply,
%% the reply function is applied to the reply when it is available.
%% The reply function runs in an unspecified process and should not
%% hang or perform any lengthy task.
%% - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
command_async(Pid, Command, ReplyFun) when is_function(ReplyFun, 1) ->
    glered_ered_client:command_async(Pid, Command, ReplyFun).

command_async(Pid, Command, ReplyFun, Opts) when is_function(ReplyFun, 1), is_map(Opts) ->
    glered_ered_client:command_async(Pid, Command, ReplyFun, Opts).
