//// Settings for the connection to a node. They are used for both standalone
//// clients and for each of the connections of a cluster client.
////
//// ```gleam
//// config.new()
//// |> config.auth(username: "default", password: "secret")
//// |> config.tls(tls.new())
//// ```
////
//// All durations are in milliseconds.

import gleam/dynamic.{type Dynamic}
import gleam/option.{type Option, None, Some}
import glered/push.{type Push}
import glered/tls.{type Tls}
import glered/value.{type Value}

pub opaque type Config {
  // `glered_ffi:client_options/2` depends on the shape of this record. The
  // options are in reverse order, so the most recently set one comes first.
  Config(
    client: List(ClientOption),
    connection: List(ConnectionOption),
    socket: List(Dynamic),
    tls: Option(Tls),
  )
}

// The variants of these types have the same representation as the options of
// `ered_client`.
type ClientOption {
  Auth(#(String, String))
  SelectDb(Int)
  RespVersion(Int)
  MaxWaiting(Int)
  MaxPending(Int)
  QueueOkLevel(Int)
  ReconnectWait(Int)
  NodeDownTimeout(Int)
}

type ConnectionOption {
  BatchSize(Int)
  ConnectTimeout(Int)
  ResponseTimeout(Int)
  PushCb(fn(Dynamic) -> Nil)
}

type SocketOption {
  Keepalive(Bool)
  Nodelay(Bool)
}

/// The version of the Redis serialization protocol.
pub type Protocol {
  Resp2
  /// Required for push messages, such as pub/sub.
  Resp3
}

/// The default settings.
pub fn new() -> Config {
  Config(client: [], connection: [], socket: [], tls: None)
}

/// The credentials to authenticate with. Use `"default"` as the username when
/// only a password is configured on the server.
pub fn auth(
  config: Config,
  username username: String,
  password password: String,
) -> Config {
  client(config, Auth(#(username, password)))
}

/// The logical database to select. The default is 0.
pub fn database(config: Config, index: Int) -> Config {
  client(config, SelectDb(index))
}

/// The protocol version to use. The default is `Resp3`.
pub fn protocol(config: Config, protocol: Protocol) -> Config {
  let version = case protocol {
    Resp2 -> 2
    Resp3 -> 3
  }
  client(config, RespVersion(version))
}

/// Encrypt the connection using TLS.
pub fn tls(config: Config, tls: Tls) -> Config {
  Config(..config, tls: Some(tls))
}

/// The function to call for each message pushed by the server, such as pub/sub
/// messages. This requires `Resp3`, which is the default protocol.
///
/// The function runs in the client process, so it must not crash, block or send
/// commands using the same client and wait for the reply. Typically it only
/// sends the message to a subject:
///
/// ```gleam
/// config.on_push(config, process.send(subject, _))
/// ```
///
/// Subscriptions are lost when the connection is. Subscribe again upon receiving
/// an `event.Connected` event.
pub fn on_push(config: Config, callback: fn(Push) -> Nil) -> Config {
  let callback = fn(data) { callback(push.from_values(values(data))) }
  connection(config, PushCb(callback))
}

/// The maximum number of commands waiting to be sent. The oldest ones fail with
/// `error.QueueOverflow` when there are more. The default is 5000.
pub fn max_waiting(config: Config, commands: Int) -> Config {
  client(config, MaxWaiting(commands))
}

/// The maximum number of commands sent to the server and waiting for a reply.
/// The default is 128.
pub fn max_pending(config: Config, commands: Int) -> Config {
  client(config, MaxPending(commands))
}

/// A queue that has been full is reported as `event.QueueOk` once fewer commands
/// than this are waiting. The default is 2000.
pub fn queue_ok_level(config: Config, commands: Int) -> Config {
  client(config, QueueOkLevel(commands))
}

/// The maximum number of waiting commands to send in one go. The default is 16.
pub fn batch_size(config: Config, commands: Int) -> Config {
  connection(config, BatchSize(commands))
}

/// The time to wait before connecting again after a failed attempt. The default
/// is 1000.
pub fn reconnect_wait(config: Config, milliseconds: Int) -> Config {
  client(config, ReconnectWait(milliseconds))
}

/// The time to recover a lost connection before the node is considered down.
/// Until the connection is restored, all commands fail with `error.NodeDown`.
/// The default is 2000.
pub fn node_down_timeout(config: Config, milliseconds: Int) -> Config {
  client(config, NodeDownTimeout(milliseconds))
}

/// The time to wait for a connection to be established. There is no limit by
/// default, besides the one of the operating system.
pub fn connect_timeout(config: Config, milliseconds: Int) -> Config {
  connection(config, ConnectTimeout(milliseconds))
}

/// The time to wait for the server to reply. When it is exceeded the client
/// reconnects, and commands without a reply are sent again. The default is 10000.
///
/// Make sure to increase this when using blocking commands, such as `BLPOP`.
pub fn response_timeout(config: Config, milliseconds: Int) -> Config {
  connection(config, ResponseTimeout(milliseconds))
}

/// Enable or disable TCP keepalive.
pub fn keepalive(config: Config, enabled: Bool) -> Config {
  socket(config, socket_option_to_dynamic(Keepalive(enabled)))
}

/// Enable or disable `TCP_NODELAY`, which sends small packets without delay.
pub fn nodelay(config: Config, enabled: Bool) -> Config {
  socket(config, socket_option_to_dynamic(Nodelay(enabled)))
}

/// Connect using IPv6. This is only needed for host names, and for clusters
/// where the given addresses aren't IPv6 addresses but the discovered ones are.
pub fn ipv6(config: Config) -> Config {
  socket(config, inet6())
}

/// Add any other [`gen_tcp:connect_option()`][1]. The options `active`, `mode`
/// and `send_timeout` are managed by the client and must not be changed.
///
/// [1]: https://www.erlang.org/doc/apps/kernel/gen_tcp.html#t:connect_option/0
pub fn socket_option(config: Config, option: Dynamic) -> Config {
  socket(config, option)
}

fn client(config: Config, option: ClientOption) -> Config {
  Config(..config, client: [option, ..config.client])
}

fn connection(config: Config, option: ConnectionOption) -> Config {
  Config(..config, connection: [option, ..config.connection])
}

fn socket(config: Config, option: Dynamic) -> Config {
  Config(..config, socket: [option, ..config.socket])
}

@external(erlang, "glered_ffi", "values")
fn values(data: Dynamic) -> List(Value)

@external(erlang, "glered_ffi", "identity")
fn socket_option_to_dynamic(option: SocketOption) -> Dynamic

@external(erlang, "glered_ffi", "inet6")
fn inet6() -> Dynamic
