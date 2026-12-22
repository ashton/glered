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
-module(glered_ered_client_sup).

%% This is the supervisor for the glered_ered_client processes of a custer client instance.

-export([start_link/0, start_link/1, start_client/5, stop_client/2]).

-behaviour(supervisor).
-export([init/1]).

-type host() :: inet:socket_address() | inet:hostname().

start_link() ->
    %% Used for the clients owned by a cluster instance.
    supervisor:start_link(?MODULE, []).

start_link(Name) ->
    %% Used for standalone client connections.
    supervisor:start_link(Name, ?MODULE, []).

-spec start_client(supervisor:sup_ref(), host(), inet:port_number(), [glered_ered_client:opt()], pid()) -> any().
start_client(Sup, Host, Port, ClientOpts, User) ->
    supervisor:start_child(Sup, [Host, Port, ClientOpts, User]).

-spec stop_client(supervisor:sup_ref(), pid()) -> ok.
stop_client(Sup, Pid) ->
    _ = supervisor:terminate_child(Sup, Pid),
    ok.

init([]) ->
    {ok, {#{strategy => simple_one_for_one},
          [#{id => undefined,
             start => {glered_ered_client, start_link, []},
             restart => temporary,
             modules => [glered_ered_client]}]}}.
