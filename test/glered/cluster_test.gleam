import gleam/bit_array
import gleam/dict
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{Some}
import gleam/otp/static_supervisor
import glered
import glered/address.{Tcp}
import glered/cluster.{type Cluster}
import glered/command.{type Command}
import glered/config
import glered/error
import glered/event.{type ClusterEvent}
import glered/push
import glered/value.{BulkString, Integer, Null}

const node = Tcp("127.0.0.1", 7100)

fn cmd(name: String, arguments: List(String)) -> Command {
  command.new(name) |> command.args(arguments)
}

fn wait_until(
  events: Subject(ClusterEvent),
  predicate: fn(ClusterEvent) -> Bool,
) -> ClusterEvent {
  let assert Ok(event) = process.receive(events, 5000)
    as "the event did not arrive"
  case predicate(event) {
    True -> event
    False -> wait_until(events, predicate)
  }
}

fn is_ok(event: ClusterEvent) -> Bool {
  event == event.ClusterOk
}

fn connect() -> Cluster {
  let events = process.new_subject()
  let assert Ok(cluster) =
    cluster.new([node])
    |> cluster.min_replicas(1)
    |> cluster.events(to: events)
    |> cluster.connect
  wait_until(events, is_ok)
  cluster
}

pub fn slot_test() {
  assert cluster.slot(cluster.key("123456789")) == 12_739
  assert cluster.slot(cluster.key_bits(<<"123456789">>)) == 12_739
  assert cluster.slot(cluster.key("{user}:name"))
    == cluster.slot(cluster.key("user"))
  assert cluster.slot(cluster.key("a{user}{x}"))
    == cluster.slot(cluster.key("user"))
  // Empty and unterminated tags are not tags. These are the slots according to
  // `CLUSTER KEYSLOT`.
  let cluster = connect()
  list.each(["{}user", "{user", "user}", "a{b}c", "{{a}}", ""], fn(name) {
    let key = cluster.key(name)
    let keyslot = cmd("CLUSTER", ["KEYSLOT", name])
    assert cluster.command(cluster, keyslot, key)
      == Ok(Integer(cluster.slot(key)))
  })
  cluster.close(cluster)
}

pub fn no_addresses_test() {
  assert cluster.connect(cluster.new([])) == Error(error.NoAddresses)
}

pub fn unmapped_slot_test() {
  let assert Ok(cluster) = cluster.new([Tcp("127.0.0.1", 1)]) |> cluster.connect
  assert cluster.command(cluster, cmd("GET", ["a"]), cluster.key("a"))
    == Error(error.UnmappedSlot)
  cluster.close(cluster)
  assert cluster.command(cluster, cmd("GET", ["a"]), cluster.key("a"))
    == Error(error.ClientNotRunning)
  assert cluster.primaries(cluster) == Error(error.ClientNotRunning)
}

pub fn command_test() {
  let cluster = connect()
  list.each(list.repeat(Nil, 50), fn(_) {
    let name = "command:" <> int.to_string(int.random(1_000_000))
    let key = cluster.key(name)
    assert cluster.command(cluster, cmd("SET", [name, "a"]), key)
      == Ok(BulkString(<<"OK">>))
    assert cluster.command(cluster, cmd("GET", [name]), key)
      == Ok(BulkString(<<"a">>))
  })
  cluster.close(cluster)
}

pub fn redirect_test() {
  let cluster = connect()
  // The slots of these keys belong to different nodes.
  let assert Ok(_) =
    cluster.command(cluster, cmd("SET", ["foo", "a"]), cluster.key("bar"))
  assert cluster.command(cluster, cmd("GET", ["foo"]), cluster.key("foo"))
    == Ok(BulkString(<<"a">>))
  cluster.close(cluster)
}

pub fn pipeline_test() {
  let cluster = connect()
  let commands = [
    cmd("SET", ["{pipeline}:a", "1"]),
    cmd("INCR", ["{pipeline}:a"]),
  ]
  let expected = Ok([Ok(BulkString(<<"OK">>)), Ok(Integer(2))])
  let key = cluster.key("{pipeline}")
  assert cluster.pipeline(cluster, commands, key) == expected
  assert cluster.pipeline(cluster, [], key) == Ok([])

  let replies = process.new_subject()
  cluster.pipeline_async(cluster, commands, key, process.send(replies, _))
  assert process.receive(replies, 1000) == Ok(expected)
  cluster.close(cluster)
}

pub fn command_async_test() {
  let cluster = connect()
  let replies = process.new_subject()
  cluster.command_async(
    cluster,
    cmd("ECHO", ["a"]),
    cluster.key("a"),
    process.send(replies, _),
  )
  assert process.receive(replies, 1000) == Ok(Ok(BulkString(<<"a">>)))
  cluster.close(cluster)
}

pub fn replica_test() {
  let cluster = connect()
  let key = cluster.key("replica")
  let role = fn(reply) {
    let assert Ok(value.Array([BulkString(role), ..])) = reply
    role
  }
  assert role(cluster.command(cluster, cmd("ROLE", []), key)) == <<"master">>

  // The connections to replicas may still be in progress.
  process.sleep(500)
  assert role(cluster.command_replica(cluster, cmd("ROLE", []), key))
    == <<"slave">>

  let assert Ok(_) = cluster.command(cluster, cmd("SET", ["replica", "a"]), key)
  process.sleep(200)
  assert cluster.command_replica(cluster, cmd("GET", ["replica"]), key)
    == Ok(BulkString(<<"a">>))
  assert cluster.pipeline_replica(cluster, [cmd("GET", ["replica"])], key)
    == Ok([Ok(BulkString(<<"a">>))])
  cluster.close(cluster)
}

pub fn all_nodes_test() {
  let cluster = connect() |> cluster.with_timeout(1000)
  let pong = BulkString(<<"PONG">>)
  assert cluster.command_all(cluster, cmd("PING", []))
    == Ok([Ok(pong), Ok(pong), Ok(pong)])
  assert cluster.pipeline_all(cluster, [cmd("PING", [])])
    == Ok([Ok([Ok(pong)]), Ok([Ok(pong)]), Ok([Ok(pong)])])

  let assert Ok(primaries) = cluster.primaries(cluster)
  assert list.length(primaries) == 3
  let assert Ok(nodes) = cluster.nodes(cluster)
  assert dict.size(nodes) == 6
  let assert Ok(client) = dict.get(nodes, node)
  assert glered.command(client, cmd("PING", [])) == Ok(pong)
  assert cluster.connect_node(cluster, node) == Ok(client)

  cluster.update_slots(cluster)
  cluster.update_slots_from(cluster, client)
  assert cluster.command(cluster, cmd("PING", []), cluster.key("a")) == Ok(pong)
  cluster.close(cluster)
}

pub fn events_test() {
  let events = process.new_subject()
  let assert Ok(cluster) =
    cluster.new([node]) |> cluster.events(to: events) |> cluster.connect

  let assert event.NodeEvent(_, connected) =
    wait_until(events, fn(event) {
      case event {
        event.NodeEvent(..) -> True
        _ -> False
      }
    })
  assert connected.status == event.Connected
  assert connected.address == node
  let assert Some(id) = connected.node_id

  let assert event.SlotMapUpdated(slots:, version: 1, from:) =
    wait_until(events, fn(event) {
      case event {
        event.SlotMapUpdated(..) -> True
        _ -> False
      }
    })
  assert from == node
  let assert [first, _, last] = slots
  assert first.first == 0
  assert last.last == 16_383
  assert list.any(slots, fn(range) { range.primary == event.Node(node, id) })
  assert list.all(slots, fn(range) { list.length(range.replicas) == 1 })

  wait_until(events, is_ok)
  cluster.close(cluster)
  wait_until(events, fn(event) {
    case event {
      event.ClusterStopped(_) -> True
      _ -> False
    }
  })
}

pub fn options_test() {
  let events = process.new_subject()
  let assert Ok(cluster) =
    cluster.new([node])
    |> cluster.try_again_delay(10)
    |> cluster.redirect_attempts(0)
    |> cluster.update_slot_wait(100)
    |> cluster.convergence_check_timeout(0)
    |> cluster.convergence_check_delay(0)
    |> cluster.close_wait(100)
    |> cluster.events(to: events)
    |> cluster.connect
  wait_until(events, is_ok)
  let assert Error(error.CommandFailed(error.ServerError(code: "MOVED", ..))) =
    cluster.command(cluster, cmd("GET", ["foo"]), cluster.key("bar"))
  cluster.close(cluster)
}

pub fn too_few_replicas_test() {
  let events = process.new_subject()
  let assert Ok(cluster) =
    cluster.new([node])
    |> cluster.min_replicas(2)
    |> cluster.events(to: events)
    |> cluster.connect
  process.sleep(1000)
  assert !contains_ok(events)
  cluster.close(cluster)
}

fn contains_ok(events: Subject(ClusterEvent)) -> Bool {
  case process.receive(events, 0) {
    Ok(event.ClusterOk) -> True
    Ok(_) -> contains_ok(events)
    Error(Nil) -> False
  }
}

pub fn sharded_pubsub_test() {
  let messages = process.new_subject()
  let events = process.new_subject()
  let assert Ok(cluster) =
    cluster.new([node])
    |> cluster.with_config(
      config.new() |> config.on_push(process.send(messages, _)),
    )
    |> cluster.events(to: events)
    |> cluster.connect
  wait_until(events, is_ok)
  let key = cluster.key("news")
  assert cluster.command(cluster, cmd("SSUBSCRIBE", ["news"]), key) == Ok(Null)
  assert process.receive(messages, 1000)
    == Ok(push.Subscribed(push.ShardChannel("news"), 1))
  let assert Ok(Integer(1)) =
    cluster.command(cluster, cmd("SPUBLISH", ["news", "hi"]), key)
  assert process.receive(messages, 1000)
    == Ok(push.ShardMessage("news", bit_array.from_string("hi")))
  cluster.close(cluster)
}

pub fn supervised_test() {
  let name = process.new_name("glered_cluster_test")
  let events = process.new_subject()
  let assert Ok(supervisor) =
    static_supervisor.new(static_supervisor.OneForOne)
    |> static_supervisor.add(
      cluster.new([node])
      |> cluster.named(name)
      |> cluster.events(to: events)
      |> cluster.supervised,
    )
    |> static_supervisor.start
  wait_until(events, is_ok)
  let cluster = cluster.from_name(name)
  let ping = cmd("PING", [])
  let pong = Ok(BulkString(<<"PONG">>))
  assert cluster.command(cluster, ping, cluster.key("a")) == pong

  let assert Ok(pid) = cluster.pid(cluster)
  process.kill(pid)
  wait_until(events, is_ok)
  let assert Ok(new_pid) = cluster.pid(cluster)
  assert new_pid != pid
  assert cluster.command(cluster, ping, cluster.key("a")) == pong

  process.unlink(supervisor.pid)
  process.send_abnormal_exit(supervisor.pid, "stop")
  process.sleep(200)
  assert !process.is_alive(new_pid)
}
