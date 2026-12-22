# glered

[![Package Version](https://img.shields.io/hexpm/v/glered)](https://hex.pm/packages/glered)
[![Hex Docs](https://img.shields.io/badge/hex-docs-ffaff3)](https://hexdocs.pm/glered/)

A [Valkey](https://valkey.io) and Redis client for Gleam on Erlang, built on
Ericsson's [ered](https://github.com/Ericsson/ered).

- Standalone servers and clusters, including reads from replicas
- One connection per node, shared by any number of processes, with automatic
  pipelining
- Automatic reconnects, queuing and load shedding
- Pub/sub, sharded pub/sub and client-side caching notifications
- RESP3, TLS, authentication and Unix domain sockets
- Typed values, errors and events

```sh
gleam add glered
```

## Usage

```gleam
import gleam/dynamic/decode
import glered
import glered/address.{Tcp}
import glered/command
import glered/value

pub fn main() {
  let assert Ok(client) = glered.new(Tcp("localhost", 6379)) |> glered.connect

  let set = command.new("SET") |> command.args(["name", "Lucy"])
  let assert Ok(_) = glered.command(client, set)

  let get = command.new("GET") |> command.arg("name")
  let assert Ok(reply) = glered.command(client, get)
  let assert Ok("Lucy") = value.decode(reply, decode.string)

  // Send several commands at once. Each of them can fail individually.
  let assert Ok([Ok(_), Error(_wrong_type)]) =
    glered.pipeline(client, [
      get,
      command.new("LPUSH") |> command.args(["name", "a"]),
    ])

  glered.close(client)
}
```

A reply is a `Value`, which can be pattern matched on or decoded using
`gleam/dynamic/decode`. Errors from the server are returned as
`Error(error.CommandFailed(_))`.

### Configuration

```gleam
let config =
  config.new()
  |> config.auth(username: "default", password: "secret")
  |> config.tls(tls.new())
  |> config.database(1)

glered.new(Tcp("valkey.example.com", 6379))
|> glered.with_config(config)
|> glered.connect
```

Timeouts are set on the client, and only affect commands sent using the returned
one:

```gleam
client |> glered.with_timeout(500) |> glered.command(get)
```

### Supervision

A client started using `connect` stops along with the process that started it. In
applications, add clients to your supervision tree and access them by name:

```gleam
pub fn start(name: process.Name(glered.Message)) {
  static_supervisor.new(static_supervisor.OneForOne)
  |> static_supervisor.add(
    glered.new(Tcp("localhost", 6379))
    |> glered.named(name)
    |> glered.supervised,
  )
  |> static_supervisor.start
}

pub fn ping(name: process.Name(glered.Message)) {
  glered.from_name(name) |> glered.command(command.new("PING"))
}
```

### Pub/sub

```gleam
let messages = process.new_subject()
let config = config.new() |> config.on_push(process.send(messages, _))

let assert Ok(client) =
  glered.new(Tcp("localhost", 6379))
  |> glered.with_config(config)
  |> glered.connect

let subscribe = command.new("SUBSCRIBE") |> command.arg("news")
let assert Ok(value.Null) = glered.command(client, subscribe)

let assert Ok(push.Subscribed(push.Channel("news"), 1)) =
  process.receive(messages, 1000)
let assert push.Message(channel: "news", payload: _) =
  process.receive_forever(messages)
```

Subscriptions are lost when the connection is. Use `glered.events` to subscribe
again whenever an `event.Connected` event arrives.

### Clusters

Commands are routed using a key. Hash tags, such as `{user:1}:name`, are
supported.

```gleam
let events = process.new_subject()
let assert Ok(cluster) =
  cluster.new([Tcp("localhost", 7000), Tcp("localhost", 7001)])
  |> cluster.events(to: events)
  |> cluster.connect

// Commands can be sent once the `event.ClusterOk` event has arrived.

let get = command.new("GET") |> command.arg("user:1")
cluster.command(cluster, get, for: cluster.key("user:1"))
cluster.command_replica(cluster, get, for: cluster.key("user:1"))
cluster.command_all(cluster, command.new("DBSIZE"))
```

## Things to know

- Commands that were sent but not replied to when a connection is lost are sent
  again after reconnecting. They may be executed twice.
- Callbacks run in the client process. They must not block or crash.
- The Erlang application of this package has to be running, which is the case
  when using `gleam run`, `gleam test` or a release.

## Relation to ered

Hex packages can't depend on packages that aren't on Hex, which is the case for
ered. This package therefore includes a copy of it, with prefixed module names so
that it doesn't clash with ered itself. `scripts/vendor_ered.sh` creates the copy
and documents the changes.

Everything in the API of ered is available, apart from its deprecated options.
What differs is:

- Timeouts and stopped clients result in an `Error`, instead of an exit.
- Info messages are typed events sent to a `Subject`.
- Sets and maps in replies can be told apart when they are empty.
- The hash tag of a routing key is respected. In ered this is up to the caller.
- TLS connections verify the server using the certificates of the operating
  system by default, including wildcard certificates.

## Development

The tests need a number of servers, which are started using Podman or Docker.

```sh
scripts/test_servers.sh start
gleam test
scripts/test_servers.sh stop
```

To release a new version, update `gleam.toml` and `CHANGELOG.md`, then push a
matching tag such as `v0.1.0`. GitHub Actions uploads the package using the
`HEXPM_API_KEY` repository secret. Then approve it, along with its documentation,
under [staged releases](https://hex.pm/dashboard/staged-releases) on Hex.
