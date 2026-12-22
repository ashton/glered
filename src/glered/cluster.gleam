//// A client for a Valkey or Redis cluster.
////
//// The nodes of the cluster are discovered using one or more initial addresses.
//// Commands are sent to the node responsible for a given key, following
//// redirections when the cluster changes.
////
//// ```gleam
//// let events = process.new_subject()
//// let assert Ok(cluster) =
////   cluster.new([Tcp("localhost", 7000)])
////   |> cluster.events(to: events)
////   |> cluster.connect
////
//// // Commands fail with `error.UnmappedSlot` until the cluster is discovered,
//// // so wait for the `event.ClusterOk` event before sending any.
////
//// let get = command.new("GET") |> command.arg("user:1")
//// cluster.command(cluster, get, cluster.key("user:1"))
//// ```

import gleam/bit_array
import gleam/dict.{type Dict}
import gleam/erlang/process.{type Name, type Pid, type Subject}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/supervision.{type ChildSpecification}
import gleam/result
import glered.{type Client}
import glered/address.{type Address}
import glered/command.{type Command}
import glered/config.{type Config}
import glered/error.{type Error, type ServerError, type StartError}
import glered/event.{type ClusterEvent}
import glered/internal/client.{
  type ClusterOption, type Ref, type RequestOptions, PrimaryNode, ReplicaNode,
  RequestOptions,
}
import glered/value.{type Value}

/// A running cluster client, along with the options used for commands sent with
/// it.
pub opaque type Cluster {
  Cluster(ref: Ref, options: RequestOptions)
}

/// The type of messages received by cluster processes, for use in `Name`s.
pub type Message

/// The description of a cluster client that has not been started yet.
pub opaque type Builder {
  Builder(
    addresses: List(Address),
    config: Config,
    events: List(Subject(ClusterEvent)),
    name: Option(Name(Message)),
    // In reverse order, as the last one takes precedence.
    options: List(ClusterOption),
  )
}

/// Decides which node a command is sent to.
pub opaque type Key {
  Key(BitArray)
}

/// Describe a client for the cluster that the given nodes are part of. One node
/// is enough, but more of them are useful in case some are unavailable.
pub fn new(addresses: List(Address)) -> Builder {
  Builder(addresses:, config: config.new(), events: [], name: None, options: [])
}

/// Set the connection settings used for all nodes, such as credentials and TLS.
pub fn with_config(builder: Builder, config: Config) -> Builder {
  Builder(..builder, config:)
}

/// Send events about the cluster and its connections to a subject. This can be
/// used several times to send the events to several subjects.
pub fn events(builder: Builder, to subject: Subject(ClusterEvent)) -> Builder {
  Builder(..builder, events: [subject, ..builder.events])
}

/// Register the client using a name, so it can be accessed using `from_name`.
pub fn named(builder: Builder, name: Name(Message)) -> Builder {
  Builder(..builder, name: Some(name))
}

/// The time in milliseconds to wait before sending a command again after a
/// `TRYAGAIN` error. The default is 200.
pub fn try_again_delay(builder: Builder, milliseconds: Int) -> Builder {
  option(builder, client.TryAgainDelay(milliseconds))
}

/// The number of times to send a command again after `ASK`, `MOVED` and
/// `TRYAGAIN` errors, before returning the error. The default is 10.
pub fn redirect_attempts(builder: Builder, attempts: Int) -> Builder {
  option(builder, client.RedirectAttempts(attempts))
}

/// The time in milliseconds to wait before trying to fetch the slot mapping
/// again. The default is 500.
pub fn update_slot_wait(builder: Builder, milliseconds: Int) -> Builder {
  option(builder, client.UpdateSlotWait(milliseconds))
}

/// The number of replicas each primary node needs for the cluster to be
/// considered ready. The default is 0.
pub fn min_replicas(builder: Builder, replicas: Int) -> Builder {
  option(builder, client.MinReplicas(replicas))
}

/// The time in milliseconds to wait for all primary nodes to confirm that they
/// agree on the slot mapping, which is needed for the cluster to be considered
/// ready. The default is 1000. Use 0 to disable the check.
pub fn convergence_check_timeout(
  builder: Builder,
  milliseconds: Int,
) -> Builder {
  option(builder, client.ConvergenceCheckTimeout(milliseconds))
}

/// The time in milliseconds to wait before checking that all primary nodes agree
/// on the slot mapping, after it has changed while the cluster is ready. The
/// default is 5000. Use 0 to disable the check.
pub fn convergence_check_delay(builder: Builder, milliseconds: Int) -> Builder {
  option(builder, client.ConvergenceCheckDelay(milliseconds))
}

/// The time in milliseconds to wait before closing connections to nodes that are
/// no longer part of the cluster. In the meantime, commands sent to them fail
/// with `error.NodeDeactivated`. The default is 10000.
pub fn close_wait(builder: Builder, milliseconds: Int) -> Builder {
  option(builder, client.CloseWait(milliseconds))
}

fn option(builder: Builder, option: ClusterOption) -> Builder {
  Builder(..builder, options: [option, ..builder.options])
}

/// Start a cluster client.
///
/// This does not wait for the cluster to be discovered. Commands sent before the
/// `event.ClusterOk` event may fail with `error.UnmappedSlot`.
///
/// The client stops when the process calling this function exits. Use
/// `supervised` to have it managed by a supervisor instead.
pub fn connect(builder: Builder) -> Result(Cluster, StartError) {
  let Builder(addresses:, config:, events:, name:, options:) = builder
  case addresses {
    [] -> Error(error.NoAddresses)
    _ ->
      client.cluster_connect(
        addresses,
        config,
        list.reverse(options),
        events,
        name,
      )
      |> result.map(from_ref)
  }
}

/// A specification for running the cluster client under a supervisor.
///
/// Use `named` and `from_name` to access the client, as it is given a new
/// process each time it is restarted.
pub fn supervised(builder: Builder) -> ChildSpecification(Cluster) {
  use <- supervision.worker
  start_supervised(builder)
}

fn start_supervised(builder: Builder) -> actor.StartResult(Cluster) {
  connect(builder) |> client.supervise(pid)
}

/// The cluster client registered using a name.
pub fn from_name(name: Name(Message)) -> Cluster {
  from_ref(client.ref_from_name(name))
}

fn from_ref(ref: Ref) -> Cluster {
  Cluster(ref:, options: RequestOptions(timeout: None, buffer_time: 0))
}

/// The process of a cluster client, unless its name isn't registered.
pub fn pid(cluster: Cluster) -> Result(Pid, Nil) {
  client.ref_to_pid(cluster.ref)
}

/// Stop a cluster client and close all of its connections. Nothing happens if
/// the client is not running.
pub fn close(cluster: Cluster) -> Nil {
  client.close(cluster.ref)
}

/// Limit the time to wait for the reply to commands sent using the returned
/// cluster client. By default there is no limit, but commands still fail when the
/// node is down. The limit has no effect on the async functions.
///
/// For `command_all` and `pipeline_all` the limit applies to each node.
pub fn with_timeout(cluster: Cluster, milliseconds: Int) -> Cluster {
  let options = RequestOptions(..cluster.options, timeout: Some(milliseconds))
  Cluster(..cluster, options:)
}

/// Delay sending commands that are sent using the returned cluster client, so
/// that they can be combined into fewer packets. The default is 0, meaning no
/// delay.
///
/// Delayed commands are sent after the given time, or together with the first
/// command to the same node that isn't to be delayed.
pub fn with_buffer_time(cluster: Cluster, milliseconds: Int) -> Cluster {
  let options = RequestOptions(..cluster.options, buffer_time: milliseconds)
  Cluster(..cluster, options:)
}

/// The key used by a command.
///
/// If the key contains a hash tag, such as `{user:1}:name`, then only the tag is
/// used for deciding the node, as specified by the cluster protocol.
pub fn key(name: String) -> Key {
  Key(bit_array.from_string(name))
}

/// Like `key`, for keys that aren't valid UTF-8.
pub fn key_bits(name: BitArray) -> Key {
  Key(bit_array.pad_to_bytes(name))
}

/// The slot that a key belongs to, from 0 to 16383.
pub fn slot(key: Key) -> Int {
  let Key(name) = key
  client.slot(name)
}

/// Send a command to the primary node responsible for a key, and wait for the
/// reply.
///
/// All keys used by the command have to belong to the same slot. For commands
/// that don't use a key, any key can be given.
pub fn command(
  cluster: Cluster,
  command: Command,
  for key: Key,
) -> Result(Value, Error) {
  let Key(name) = key
  client.cluster_command(
    cluster.ref,
    PrimaryNode,
    command,
    name,
    cluster.options,
  )
}

/// Send several commands at once to the primary node responsible for a key, and
/// wait for all of the replies, which are in the same order as the commands. Each
/// of the commands can fail individually.
///
/// All keys used by the commands have to belong to the same slot.
pub fn pipeline(
  cluster: Cluster,
  commands: List(Command),
  for key: Key,
) -> Result(List(Result(Value, ServerError)), Error) {
  let Key(name) = key
  client.cluster_pipeline(
    cluster.ref,
    PrimaryNode,
    commands,
    name,
    cluster.options,
  )
}

/// Send a command without waiting for the reply, which is given to the callback.
///
/// The callback runs in a process of the client, so it must not crash, block or
/// use the client for anything but async commands. Typically it only sends the
/// reply to a subject.
///
/// The callback is never called if the client is not running.
pub fn command_async(
  cluster: Cluster,
  command: Command,
  for key: Key,
  with callback: fn(Result(Value, Error)) -> a,
) -> Nil {
  let Key(name) = key
  client.cluster_command_async(
    cluster.ref,
    command,
    name,
    callback,
    cluster.options,
  )
}

/// Like `pipeline`, but the replies are given to a callback. The restrictions of
/// `command_async` apply.
pub fn pipeline_async(
  cluster: Cluster,
  commands: List(Command),
  for key: Key,
  with callback: fn(Result(List(Result(Value, ServerError)), Error)) -> a,
) -> Nil {
  let Key(name) = key
  client.cluster_pipeline_async(
    cluster.ref,
    commands,
    name,
    callback,
    cluster.options,
  )
}

/// Like `command`, but the command is sent to a replica of the node responsible
/// for the key. If there are several, a random one is used.
///
/// Only use this for commands that read data. The data may be outdated.
pub fn command_replica(
  cluster: Cluster,
  command: Command,
  for key: Key,
) -> Result(Value, Error) {
  let Key(name) = key
  client.cluster_command(
    cluster.ref,
    ReplicaNode,
    command,
    name,
    cluster.options,
  )
}

/// Like `pipeline`, but the commands are sent to a replica. See
/// `command_replica`.
pub fn pipeline_replica(
  cluster: Cluster,
  commands: List(Command),
  for key: Key,
) -> Result(List(Result(Value, ServerError)), Error) {
  let Key(name) = key
  client.cluster_pipeline(
    cluster.ref,
    ReplicaNode,
    commands,
    name,
    cluster.options,
  )
}

/// Send a command to all primary nodes, one after the other. There is one reply
/// for each node.
pub fn command_all(
  cluster: Cluster,
  command: Command,
) -> Result(List(Result(Value, Error)), Error) {
  use pids <- result.map(client.cluster_primaries(cluster.ref))
  use pid <- list.map(pids)
  client.command(client.ref_from_pid(pid), command, cluster.options)
}

/// Send several commands to all primary nodes, one node after the other. There is
/// one list of replies for each node.
pub fn pipeline_all(
  cluster: Cluster,
  commands: List(Command),
) -> Result(List(Result(List(Result(Value, ServerError)), Error)), Error) {
  use pids <- result.map(client.cluster_primaries(cluster.ref))
  use pid <- list.map(pids)
  client.pipeline(client.ref_from_pid(pid), commands, cluster.options)
}

/// The clients of all primary nodes. Don't close them, as they are managed by the
/// cluster client.
pub fn primaries(cluster: Cluster) -> Result(List(Client), Error) {
  use pids <- result.map(client.cluster_primaries(cluster.ref))
  list.map(pids, glered.from_pid)
}

/// The clients of all nodes, including replicas. Don't close them, as they are
/// managed by the cluster client.
pub fn nodes(cluster: Cluster) -> Result(Dict(Address, Client), Error) {
  use nodes <- result.map(client.cluster_nodes(cluster.ref))
  nodes
  |> list.map(fn(node) { #(node.0, glered.from_pid(node.1)) })
  |> dict.from_list
}

/// The client of the node at the given address. It is started if the node isn't
/// known yet.
pub fn connect_node(
  cluster: Cluster,
  address: Address,
) -> Result(Client, Error) {
  client.cluster_connect_node(cluster.ref, address)
  |> result.map(glered.from_pid)
}

/// Fetch the slot mapping from any node. This is normally done automatically.
pub fn update_slots(cluster: Cluster) -> Nil {
  client.cluster_update_slots(cluster.ref, None)
}

/// Fetch the slot mapping, preferably from the node of the given client.
pub fn update_slots_from(cluster: Cluster, client: Client) -> Nil {
  client.cluster_update_slots(
    cluster.ref,
    option.from_result(glered.pid(client)),
  )
}
