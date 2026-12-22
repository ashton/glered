//// A client for a single Valkey or Redis node. See `glered/cluster` for
//// connecting to a cluster.
////
//// ```gleam
//// import gleam/dynamic/decode
//// import glered
//// import glered/address.{Tcp}
//// import glered/command
//// import glered/value
////
//// pub fn main() {
////   let assert Ok(client) =
////     glered.new(Tcp("localhost", 6379))
////     |> glered.connect
////
////   let assert Ok(_) =
////     glered.command(client, command.new("SET") |> command.args(["key", "42"]))
////   let assert Ok(reply) =
////     glered.command(client, command.new("GET") |> command.arg("key"))
////   let assert Ok("42") = value.decode(reply, decode.string)
////
////   glered.close(client)
//// }
//// ```
////
//// A client can be used by many processes at once. They share one connection,
//// and their commands are pipelined automatically.

import gleam/erlang/process.{type Name, type Pid, type Subject}
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import glered/address.{type Address}
import glered/command.{type Command}
import glered/config.{type Config}
import glered/error.{type Error, type ServerError, type StartError}
import glered/event.{type ConnectionEvent}
import glered/internal/client.{type Ref, type RequestOptions, RequestOptions}
import glered/value.{type Value}

/// A running client, along with the options used for commands sent with it.
pub opaque type Client {
  Client(ref: Ref, options: RequestOptions)
}

/// The type of messages received by client processes, for use in `Name`s.
pub type Message

/// The description of a client that has not been started yet.
pub opaque type Builder {
  Builder(
    address: Address,
    config: Config,
    events: List(Subject(ConnectionEvent)),
    fetch_node_id: Bool,
    name: Option(Name(Message)),
  )
}

/// Describe a client connecting to the given address.
pub fn new(address: Address) -> Builder {
  Builder(
    address:,
    config: config.new(),
    events: [],
    fetch_node_id: False,
    name: None,
  )
}

/// Set the connection settings, such as credentials and TLS.
pub fn with_config(builder: Builder, config: Config) -> Builder {
  Builder(..builder, config:)
}

/// Send events about the connection to a subject. This can be used several times
/// to send the events to several subjects.
pub fn events(
  builder: Builder,
  to subject: Subject(ConnectionEvent),
) -> Builder {
  Builder(..builder, events: [subject, ..builder.events])
}

/// Fetch the id of the node within its cluster when connecting, and include it
/// in events. This only works for nodes that are part of a cluster.
pub fn fetch_node_id(builder: Builder) -> Builder {
  Builder(..builder, fetch_node_id: True)
}

/// Register the client using a name, so it can be accessed using `from_name`.
pub fn named(builder: Builder, name: Name(Message)) -> Builder {
  Builder(..builder, name: Some(name))
}

/// Start a client.
///
/// This does not wait for the connection to be established. Commands sent in the
/// meantime are queued.
///
/// The client stops when the process calling this function exits. Use
/// `supervised` to have it managed by a supervisor instead.
pub fn connect(builder: Builder) -> Result(Client, StartError) {
  let Builder(address:, config:, events:, fetch_node_id:, name:) = builder
  case client.connect(address, config, fetch_node_id, events, name) {
    Ok(ref) -> Ok(from_ref(ref))
    Error(error) -> Error(error)
  }
}

/// A specification for running the client under a supervisor.
///
/// Use `named` and `from_name` to access the client, as it is given a new
/// process each time it is restarted.
pub fn supervised(builder: Builder) -> ChildSpecification(Client) {
  use <- supervision.worker
  start_supervised(builder)
}

fn start_supervised(builder: Builder) -> actor.StartResult(Client) {
  connect(builder) |> client.supervise(pid)
}

/// The client registered using a name.
pub fn from_name(name: Name(Message)) -> Client {
  from_ref(client.ref_from_name(name))
}

/// The client running in a process, such as the one of a
/// `event.ConnectionEvent`. The process must be a client process.
pub fn from_pid(pid: Pid) -> Client {
  from_ref(client.ref_from_pid(pid))
}

fn from_ref(ref: Ref) -> Client {
  Client(ref:, options: RequestOptions(timeout: None, buffer_time: 0))
}

/// The process of a client, unless its name isn't registered.
pub fn pid(client: Client) -> Result(Pid, Nil) {
  client.ref_to_pid(client.ref)
}

/// Stop a client and close its connection. Waiting commands fail with
/// `error.ClientStopped`. Nothing happens if the client is not running.
pub fn close(client: Client) -> Nil {
  client.close(client.ref)
}

/// Limit the time to wait for the reply to commands sent using the returned
/// client. By default there is no limit, but commands still fail when the node is
/// down. The limit has no effect on the async functions.
///
/// ```gleam
/// client |> glered.with_timeout(500) |> glered.command(command.new("PING"))
/// ```
pub fn with_timeout(client: Client, milliseconds: Int) -> Client {
  let options = RequestOptions(..client.options, timeout: Some(milliseconds))
  Client(..client, options:)
}

/// Delay sending commands that are sent using the returned client, so that they
/// can be combined into fewer packets. The default is 0, meaning no delay.
///
/// Delayed commands are sent after the given time, or together with the first
/// command that isn't to be delayed.
pub fn with_buffer_time(client: Client, milliseconds: Int) -> Client {
  let options = RequestOptions(..client.options, buffer_time: milliseconds)
  Client(..client, options:)
}

/// Send a command and wait for the reply.
pub fn command(client: Client, command: Command) -> Result(Value, Error) {
  client.command(client.ref, command, client.options)
}

/// Send several commands at once and wait for all of the replies, which are in
/// the same order as the commands. Each of the commands can fail individually.
///
/// This isn't a transaction. Use `MULTI` and `EXEC` for that.
pub fn pipeline(
  client: Client,
  commands: List(Command),
) -> Result(List(Result(Value, ServerError)), Error) {
  client.pipeline(client.ref, commands, client.options)
}

/// Send a command without waiting for the reply, which is given to the callback.
///
/// The callback usually runs in the client process, so it must not crash, block
/// or use the client for anything but async commands. Typically it only sends
/// the reply to a subject:
///
/// ```gleam
/// glered.command_async(client, command, process.send(subject, _))
/// ```
///
/// The callback is never called if the client is not running.
pub fn command_async(
  client: Client,
  command: Command,
  callback: fn(Result(Value, Error)) -> a,
) -> Nil {
  client.command_async(client.ref, command, callback, client.options)
}

/// Like `pipeline`, but the replies are given to a callback. The restrictions of
/// `command_async` apply.
pub fn pipeline_async(
  client: Client,
  commands: List(Command),
  callback: fn(Result(List(Result(Value, ServerError)), Error)) -> a,
) -> Nil {
  client.pipeline_async(client.ref, commands, callback, client.options)
}

/// Make all waiting and future commands fail with `error.NodeDeactivated`, until
/// `reactivate` is used.
pub fn deactivate(client: Client) -> Nil {
  client.deactivate(client.ref)
}

/// Make a client usable again after `deactivate`.
pub fn reactivate(client: Client) -> Nil {
  client.reactivate(client.ref)
}

/// Allow or disallow reads from a cluster replica, by sending `READONLY` or
/// `READWRITE`. The mode is kept when reconnecting.
///
/// This must only be used for nodes that are part of a cluster. Cluster clients
/// manage the mode of their connections by themselves.
pub fn set_read_only(client: Client, enabled: Bool) -> Nil {
  client.set_read_only(client.ref, enabled)
}
