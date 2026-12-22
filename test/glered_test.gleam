import gleam/bit_array
import gleam/dict
import gleam/dynamic/decode
import gleam/erlang/process.{type Subject}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/otp/static_supervisor
import gleam/set
import gleam/string
import gleeunit
import glered.{type Client}
import glered/address.{Tcp, UnixSocket}
import glered/command.{type Command}
import glered/config
import glered/error.{ServerError}
import glered/event.{type ConnectionEvent, ConnectionEvent}
import glered/push
import glered/tls
import glered/value.{Array, BulkString, Integer, Null}

// These tests need the servers started by `scripts/test_servers.sh start`.
pub fn main() -> Nil {
  gleeunit.main()
}

const server = Tcp("127.0.0.1", 6399)

const tls_server = Tcp("localhost", 6400)

const password_server = Tcp("127.0.0.1", 6401)

fn connect() -> Client {
  let assert Ok(client) = glered.new(server) |> glered.connect
  client
}

fn cmd(name: String, arguments: List(String)) -> Command {
  command.new(name) |> command.args(arguments)
}

fn unique(prefix: String) -> String {
  prefix <> ":" <> int.to_string(int.random(1_000_000_000))
}

fn wait_for(events: Subject(ConnectionEvent), status: event.ConnectionStatus) {
  let assert Ok(event) = process.receive(events, 5000)
    as "the event did not arrive"
  case event.status == status {
    True -> event
    False -> wait_for(events, status)
  }
}

pub fn command_test() {
  let client = connect()
  let key = unique("command")
  assert glered.command(client, cmd("SET", [key, "hello"]))
    == Ok(BulkString(<<"OK">>))
  let assert Ok(reply) = glered.command(client, cmd("GET", [key]))
  assert value.decode(reply, decode.string) == Ok("hello")
  assert glered.command(client, cmd("DEL", [key])) == Ok(Integer(1))
  assert glered.command(client, cmd("GET", [key])) == Ok(Null)
  glered.close(client)
}

pub fn binary_argument_test() {
  let client = connect()
  let command = command.new("ECHO") |> command.bits(<<0, 255, 13, 10>>)
  assert glered.command(client, command) == Ok(BulkString(<<0, 255, 13, 10>>))
  glered.close(client)
}

pub fn server_error_test() {
  let client = connect()
  let key = unique("error")
  let assert Ok(_) = glered.command(client, cmd("SET", [key, "hello"]))
  assert glered.command(client, cmd("LPUSH", [key, "a"]))
    == Error(
      error.CommandFailed(ServerError(
        "WRONGTYPE",
        "Operation against a key holding the wrong kind of value",
      )),
    )
  glered.close(client)
}

pub fn pipeline_test() {
  let client = connect()
  let key = unique("pipeline")
  let commands = [
    cmd("SET", [key, "1"]),
    cmd("LPUSH", [key, "a"]),
    cmd("INCR", [key]),
  ]
  let assert Ok([Ok(_), Error(ServerError(code: "WRONGTYPE", ..)), Ok(two)]) =
    glered.pipeline(client, commands)
  assert two == Integer(2)
  assert glered.pipeline(client, [cmd("PING", [])])
    == Ok([Ok(BulkString(<<"PONG">>))])
  assert glered.pipeline(client, []) == Ok([])
  glered.close(client)
}

pub fn async_test() {
  let client = connect()
  let replies = process.new_subject()
  glered.command_async(client, cmd("ECHO", ["a"]), process.send(replies, _))
  assert process.receive(replies, 1000) == Ok(Ok(BulkString(<<"a">>)))

  let replies = process.new_subject()
  let commands = [cmd("ECHO", ["a"]), cmd("ECHO", ["b"])]
  glered.pipeline_async(client, commands, process.send(replies, _))
  assert process.receive(replies, 1000)
    == Ok(Ok([Ok(BulkString(<<"a">>)), Ok(BulkString(<<"b">>))]))
  glered.pipeline_async(client, [], process.send(replies, _))
  assert process.receive(replies, 1000) == Ok(Ok([]))
  glered.close(client)
}

pub fn values_test() {
  let client = connect()
  let debug = fn(name) {
    glered.command(client, cmd("DEBUG", ["PROTOCOL", name]))
  }
  assert debug("integer") == Ok(Integer(12_345))
  assert debug("double") == Ok(value.Double(3.141))
  assert debug("null") == Ok(Null)
  assert debug("true") == Ok(value.Boolean(True))
  assert debug("array") == Ok(Array([Integer(0), Integer(1), Integer(2)]))
  assert debug("set")
    == Ok(value.Set(set.from_list([Integer(0), Integer(1), Integer(2)])))
  assert debug("map")
    == Ok(
      value.Map(
        dict.from_list([
          #(Integer(0), value.Boolean(False)),
          #(Integer(1), value.Boolean(True)),
          #(Integer(2), value.Boolean(False)),
        ]),
      ),
    )
  let assert Ok(value.Attributed(value: BulkString(_), attributes:)) =
    debug("attrib")
  assert dict.size(attributes) == 1
  glered.close(client)
}

pub fn infinity_test() {
  let client = connect()
  let key = unique("infinity")
  let assert Ok(_) =
    glered.command(client, cmd("ZADD", [key, "inf", "a", "-inf", "b"]))
  assert glered.command(client, cmd("ZSCORE", [key, "a"])) == Ok(value.Infinity)
  assert glered.command(client, cmd("ZSCORE", [key, "b"]))
    == Ok(value.NegativeInfinity)
  glered.close(client)
}

// Erlang represents both of them as empty maps.
pub fn empty_set_and_map_test() {
  let client = connect()
  let key = unique("empty")
  assert glered.command(client, cmd("SMEMBERS", [key]))
    == Ok(value.Set(set.new()))
  assert glered.command(client, cmd("HGETALL", [key]))
    == Ok(value.Map(dict.new()))
  glered.close(client)
}

pub fn decode_test() {
  let client = connect()
  let key = unique("decode")
  let assert Ok(_) =
    glered.command(client, cmd("HSET", [key, "name", "Lucy", "age", "8"]))
  let assert Ok(reply) = glered.command(client, cmd("HGETALL", [key]))
  let decoder = {
    use name <- decode.field("name", decode.string)
    use age <- decode.field("age", decode.string)
    decode.success(#(name, age))
  }
  assert value.decode(reply, decoder) == Ok(#("Lucy", "8"))
  glered.close(client)
}

pub fn transaction_test() {
  let client = connect()
  let key = unique("transaction")
  let commands = [
    cmd("MULTI", []),
    cmd("SET", [key, "a"]),
    cmd("INCR", [key]),
    cmd("EXEC", []),
  ]
  let assert Ok([_, _, _, Ok(Array([BulkString(<<"OK">>), nested]))]) =
    glered.pipeline(client, commands)
  let assert value.ErrorValue(ServerError(code: "ERR", ..)) = nested
  glered.close(client)
}

pub fn resp2_test() {
  let assert Ok(client) =
    glered.new(server)
    |> glered.with_config(config.new() |> config.protocol(config.Resp2))
    |> glered.connect
  let key = unique("resp2")
  let assert Ok(_) = glered.command(client, cmd("HSET", [key, "a", "b"]))
  assert glered.command(client, cmd("HGETALL", [key]))
    == Ok(Array([BulkString(<<"a">>), BulkString(<<"b">>)]))
  glered.close(client)
}

pub fn timeout_test() {
  let client = connect()
  let key = unique("timeout")
  let blocking = cmd("BLPOP", [key, "0.3"])
  assert client |> glered.with_timeout(50) |> glered.command(blocking)
    == Error(error.RequestTimeout)
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))
  glered.close(client)
}

pub fn buffer_time_test() {
  let client = connect()
  let buffered = glered.with_buffer_time(client, 60_000)
  let replies = process.new_subject()
  let assert Ok(_) = glered.command(client, cmd("PING", []))
  glered.command_async(buffered, cmd("ECHO", ["a"]), process.send(replies, _))
  assert process.receive(replies, 100) == Error(Nil)
  let assert Ok(_) = glered.command(client, cmd("PING", []))
  assert process.receive(replies, 1000) == Ok(Ok(BulkString(<<"a">>)))
  glered.close(client)
}

pub fn closed_client_test() {
  let client = connect()
  glered.close(client)
  glered.close(client)
  assert glered.command(client, cmd("PING", []))
    == Error(error.ClientNotRunning)
}

pub fn close_while_waiting_test() {
  let client = connect()
  let replies = process.new_subject()
  let assert Ok(_) = glered.command(client, cmd("PING", []))
  let blocking = cmd("BLPOP", [unique("close"), "5"])
  glered.command_async(client, blocking, process.send(replies, _))
  glered.close(client)
  let assert Ok(Error(error.ClientStopped(_))) = process.receive(replies, 1000)
}

pub fn deactivate_test() {
  let client = connect()
  let assert Ok(_) = glered.command(client, cmd("PING", []))
  glered.deactivate(client)
  assert glered.command(client, cmd("PING", [])) == Error(error.NodeDeactivated)
  glered.reactivate(client)
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))
  glered.close(client)
}

pub fn events_test() {
  let events = process.new_subject()
  let more_events = process.new_subject()
  let assert Ok(client) =
    glered.new(server)
    |> glered.events(to: events)
    |> glered.events(to: more_events)
    |> glered.connect
  let assert Ok(pid) = glered.pid(client)
  let connected =
    ConnectionEvent(
      status: event.Connected,
      address: server,
      client: pid,
      node_id: None,
    )
  assert process.receive(events, 1000) == Ok(connected)
  assert process.receive(more_events, 1000) == Ok(connected)
  let from_event = glered.from_pid(connected.client)
  let assert Ok(_) = glered.command(from_event, cmd("PING", []))
  glered.close(client)
  let assert Ok(ConnectionEvent(status: event.ClientStopped(_), ..)) =
    process.receive(events, 1000)
}

pub fn node_down_test() {
  let events = process.new_subject()
  let assert Ok(client) =
    glered.new(Tcp("127.0.0.1", 1))
    |> glered.with_config(config.new() |> config.node_down_timeout(50))
    |> glered.events(to: events)
    |> glered.connect
  assert glered.command(client, cmd("PING", [])) == Error(error.NodeDown)
  let assert Ok(ConnectionEvent(status: event.ConnectError(_), ..)) =
    process.receive(events, 1000)
  wait_for(events, event.NodeDownTimeout)
  glered.close(client)
}

pub fn queue_overflow_test() {
  let events = process.new_subject()
  let config =
    config.new()
    |> config.max_pending(1)
    |> config.max_waiting(1)
    |> config.queue_ok_level(1)
    |> config.batch_size(1)
  let assert Ok(client) =
    glered.new(server)
    |> glered.with_config(config)
    |> glered.events(to: events)
    |> glered.connect
  wait_for(events, event.Connected)
  let replies = process.new_subject()
  let blocking = cmd("BLPOP", [unique("overflow"), "0.2"])
  glered.command_async(client, blocking, fn(_) { Nil })
  glered.command_async(client, cmd("ECHO", ["a"]), process.send(replies, _))
  glered.command_async(client, cmd("ECHO", ["b"]), process.send(replies, _))
  assert process.receive(replies, 1000) == Ok(Error(error.QueueOverflow))
  assert process.receive(replies, 1000) == Ok(Ok(BulkString(<<"b">>)))
  wait_for(events, event.QueueFull)
  wait_for(events, event.QueueOk)
  glered.close(client)
}

pub fn push_test() {
  let messages = process.new_subject()
  let config = config.new() |> config.on_push(process.send(messages, _))
  let assert Ok(subscriber) =
    glered.new(server) |> glered.with_config(config) |> glered.connect
  let client = connect()
  let channel = unique("channel")

  let send = fn(name, arguments) {
    assert glered.command(subscriber, cmd(name, arguments)) == Ok(Null)
    process.receive(messages, 1000)
  }
  assert send("SUBSCRIBE", [channel])
    == Ok(push.Subscribed(push.Channel(channel), 1))
  assert send("PSUBSCRIBE", [channel <> "*"])
    == Ok(push.Subscribed(push.Pattern(channel <> "*"), 2))
  assert send("SSUBSCRIBE", [channel])
    == Ok(push.Subscribed(push.ShardChannel(channel), 1))

  let assert Ok(Integer(2)) =
    glered.command(client, cmd("PUBLISH", [channel, "hi"]))
  assert process.receive(messages, 1000) == Ok(push.Message(channel, <<"hi">>))
  assert process.receive(messages, 1000)
    == Ok(push.PatternMessage(channel <> "*", channel, <<"hi">>))
  let assert Ok(Integer(1)) =
    glered.command(client, cmd("SPUBLISH", [channel, "hi"]))
  assert process.receive(messages, 1000)
    == Ok(push.ShardMessage(channel, <<"hi">>))

  assert send("UNSUBSCRIBE", [channel])
    == Ok(push.Unsubscribed(Some(push.Channel(channel)), 1))
  assert send("PUNSUBSCRIBE", [])
    == Ok(push.Unsubscribed(Some(push.Pattern(channel <> "*")), 0))
  assert send("UNSUBSCRIBE", []) == Ok(push.Unsubscribed(None, 0))
  assert send("SUNSUBSCRIBE", [channel])
    == Ok(push.Unsubscribed(Some(push.ShardChannel(channel)), 0))
  glered.close(client)
  glered.close(subscriber)
}

pub fn client_tracking_test() {
  let messages = process.new_subject()
  let config = config.new() |> config.on_push(process.send(messages, _))
  let assert Ok(client) =
    glered.new(server) |> glered.with_config(config) |> glered.connect
  let other = connect()
  let key = unique("tracking")
  let assert Ok(_) = glered.command(client, cmd("CLIENT", ["TRACKING", "ON"]))
  let assert Ok(_) = glered.command(client, cmd("GET", [key]))
  let assert Ok(_) = glered.command(other, cmd("SET", [key, "a"]))
  assert process.receive(messages, 1000)
    == Ok(push.Invalidate(Some([bit_array.from_string(key)])))
  glered.close(client)
  glered.close(other)
}

pub fn database_test() {
  let assert Ok(client) =
    glered.new(server)
    |> glered.with_config(config.new() |> config.database(3))
    |> glered.connect
  let assert Ok(reply) = glered.command(client, cmd("CLIENT", ["INFO"]))
  let assert Ok(info) = value.decode(reply, decode.string)
  assert string.contains(info, " db=3 ")
  glered.close(client)
}

pub fn auth_test() {
  let config =
    config.new() |> config.auth(username: "default", password: "secret")
  let assert Ok(client) =
    glered.new(password_server)
    |> glered.with_config(config)
    |> glered.connect
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))
  glered.close(client)
}

pub fn wrong_password_test() {
  let events = process.new_subject()
  let config =
    config.new() |> config.auth(username: "default", password: "wrong")
  let assert Ok(client) =
    glered.new(password_server)
    |> glered.with_config(config)
    |> glered.events(to: events)
    |> glered.connect
  let assert Ok(ConnectionEvent(
    status: event.InitRejected([ServerError(code: "WRONGPASS", ..)]),
    ..,
  )) = process.receive(events, 1000)
  glered.close(client)
}

pub fn unix_socket_test() {
  let address = UnixSocket("build/test-servers/valkey.sock")
  let events = process.new_subject()
  let assert Ok(client) =
    glered.new(address) |> glered.events(to: events) |> glered.connect
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))
  assert wait_for(events, event.Connected).address == address
  glered.close(client)
}

fn test_tls() -> tls.Tls {
  tls.new()
  |> tls.client_certificate(
    certificate_file: "build/test-servers/client.crt",
    key_file: "build/test-servers/client.key",
  )
}

pub fn tls_test() {
  let tls = test_tls() |> tls.ca_certificate_file("build/test-servers/ca.crt")
  let config = config.new() |> config.tls(tls) |> config.nodelay(True)
  let assert Ok(client) =
    glered.new(tls_server) |> glered.with_config(config) |> glered.connect
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))
  glered.close(client)
}

fn tls_events(tls: tls.Tls) -> event.ConnectionStatus {
  let events = process.new_subject()
  let assert Ok(client) =
    glered.new(tls_server)
    |> glered.with_config(config.new() |> config.tls(tls))
    |> glered.events(to: events)
    |> glered.connect
  let assert Ok(event) = process.receive(events, 2000)
  glered.close(client)
  event.status
}

pub fn tls_verification_test() {
  let ca = "build/test-servers/ca.crt"
  let assert event.ConnectError(_) = tls_events(test_tls())
  let assert event.ConnectError(_) =
    test_tls()
    |> tls.ca_certificate_file(ca)
    |> tls.server_name("example.com")
    |> tls_events
  assert test_tls() |> tls.without_verification |> tls_events == event.Connected
}

pub fn named_test() {
  let name = process.new_name("glered_test")
  let builder = glered.new(server) |> glered.named(name)
  assert glered.command(glered.from_name(name), cmd("PING", []))
    == Error(error.ClientNotRunning)
  let assert Ok(client) = glered.connect(builder)
  assert glered.connect(builder) == Error(error.NameAlreadyRegistered)
  assert glered.command(glered.from_name(name), cmd("PING", []))
    == Ok(BulkString(<<"PONG">>))
  assert glered.pid(glered.from_name(name)) == glered.pid(client)
  glered.close(client)
}

pub fn supervised_test() {
  let name = process.new_name("glered_supervised_test")
  let assert Ok(supervisor) =
    static_supervisor.new(static_supervisor.OneForOne)
    |> static_supervisor.add(
      glered.new(server) |> glered.named(name) |> glered.supervised,
    )
    |> static_supervisor.start
  let client = glered.from_name(name)
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))

  let assert Ok(pid) = glered.pid(client)
  glered.close(client)
  process.sleep(100)
  let assert Ok(new_pid) = glered.pid(client)
  assert new_pid != pid
  assert glered.command(client, cmd("PING", [])) == Ok(BulkString(<<"PONG">>))

  process.unlink(supervisor.pid)
  process.send_abnormal_exit(supervisor.pid, "stop")
  process.sleep(100)
  assert !process.is_alive(new_pid)
}

pub fn concurrent_test() {
  let client = connect()
  let results = process.new_subject()
  let numbers = list.repeat(Nil, 500) |> list.index_map(fn(_, i) { i })
  list.each(numbers, fn(number) {
    process.spawn(fn() {
      let command = command.new("ECHO") |> command.int(number)
      let expected =
        Ok(BulkString(bit_array.from_string(int.to_string(number))))
      process.send(results, glered.command(client, command) == expected)
    })
  })
  assert list.all(numbers, fn(_) { process.receive(results, 2000) == Ok(True) })
  glered.close(client)
}
