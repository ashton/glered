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
-module(glered_ered_sup).

%% This is the top-level supervisor of the glered_ered application. The tree has the
%% following structure. Triple lines indicate multiple children.
%%
%%                      glered_ered_app
%%                         |
%%                      glered_ered_sup
%%                      /       \
%%         glered_ered_client_sup     glered_ered_cluster_sup
%%               ///               \\\
%%       glered_ered_client             glered_ered_dyn_cluster_sup
%%                                 /         \
%%                        glered_ered_client_sup   glered_ered_cluster
%%                              ///         (significant)
%%                        glered_ered_client

-behaviour(supervisor).

%% API
-export([start_link/0]).

%% Supervisor callback
-export([init/1]).

start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

init([]) ->
    SupFlags = #{strategy => one_for_one},
    ChildSpecs = [#{id      => glered_ered_client_sup,
                    restart => permanent,
                    type    => supervisor,
                    start   => {glered_ered_client_sup, start_link, [{local, glered_ered_standalone_sup}]}},
                  #{id      => glered_ered_cluster_sup,
                    restart => permanent,
                    type    => supervisor,
                    start   => {glered_ered_cluster_sup, start_link, []}}],
    {ok, {SupFlags, ChildSpecs}}.
