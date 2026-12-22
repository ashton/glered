import gleam/erlang/process.{type Name, type Pid, type Subject}
import gleam/option.{type Option}
import gleam/otp/actor
import gleam/result
import gleam/string
import glered/address.{type Address}
import glered/command.{type Command}
import glered/config.{type Config}
import glered/error.{type Error, type ServerError, type StartError}
import glered/event.{type ConnectionEvent}
import glered/value.{type Value}

/// A reference to a client or cluster process, which is either a pid or a name.
pub type Ref

/// `glered_ffi:request_options/1` depends on the shape of this record.
pub type RequestOptions {
  RequestOptions(timeout: Option(Int), buffer_time: Int)
}

pub type Reply =
  Result(Value, Error)

pub type PipelineReply =
  Result(List(Result(Value, ServerError)), Error)

/// Link to a client started by the current process, which is a supervisor.
pub fn supervise(
  started: Result(client, StartError),
  pid: fn(client) -> Result(Pid, Nil),
) -> actor.StartResult(client) {
  use client <- result.try(
    result.map_error(started, fn(error) {
      actor.InitFailed(string.inspect(error))
    }),
  )
  case pid(client) {
    Ok(pid) -> {
      process.link(pid)
      Ok(actor.Started(pid:, data: client))
    }
    Error(Nil) -> Error(actor.InitFailed("The client stopped unexpectedly"))
  }
}

@external(erlang, "glered_ffi", "identity")
pub fn ref_from_pid(pid: Pid) -> Ref

@external(erlang, "glered_ffi", "identity")
pub fn ref_from_name(name: Name(message)) -> Ref

@external(erlang, "glered_ffi", "ref_to_pid")
pub fn ref_to_pid(ref: Ref) -> Result(Pid, Nil)

@external(erlang, "glered_ffi", "connect")
pub fn connect(
  address: Address,
  config: Config,
  fetch_node_id: Bool,
  events: List(Subject(ConnectionEvent)),
  name: Option(Name(message)),
) -> Result(Ref, StartError)

@external(erlang, "glered_ffi", "close")
pub fn close(ref: Ref) -> Nil

@external(erlang, "glered_ffi", "command")
pub fn command(ref: Ref, command: Command, options: RequestOptions) -> Reply

@external(erlang, "glered_ffi", "pipeline")
pub fn pipeline(
  ref: Ref,
  commands: List(Command),
  options: RequestOptions,
) -> PipelineReply

@external(erlang, "glered_ffi", "command_async")
pub fn command_async(
  ref: Ref,
  command: Command,
  callback: fn(Reply) -> a,
  options: RequestOptions,
) -> Nil

@external(erlang, "glered_ffi", "pipeline_async")
pub fn pipeline_async(
  ref: Ref,
  commands: List(Command),
  callback: fn(PipelineReply) -> a,
  options: RequestOptions,
) -> Nil

@external(erlang, "glered_ffi", "deactivate")
pub fn deactivate(ref: Ref) -> Nil

@external(erlang, "glered_ffi", "reactivate")
pub fn reactivate(ref: Ref) -> Nil

@external(erlang, "glered_ffi", "set_read_only")
pub fn set_read_only(ref: Ref, enabled: Bool) -> Nil

/// The variants have the same representation as the options of `ered_cluster`.
pub type ClusterOption {
  TryAgainDelay(Int)
  RedirectAttempts(Int)
  UpdateSlotWait(Int)
  MinReplicas(Int)
  ConvergenceCheckTimeout(Int)
  ConvergenceCheckDelay(Int)
  CloseWait(Int)
}

@external(erlang, "glered_ffi", "cluster_connect")
pub fn cluster_connect(
  addresses: List(Address),
  config: Config,
  options: List(ClusterOption),
  events: List(Subject(event.ClusterEvent)),
  name: Option(Name(message)),
) -> Result(Ref, StartError)

/// Which node a keyed command is sent to.
pub type Target {
  PrimaryNode
  ReplicaNode
}

@external(erlang, "glered_ffi", "cluster_command")
pub fn cluster_command(
  ref: Ref,
  target: Target,
  command: Command,
  key: BitArray,
  options: RequestOptions,
) -> Reply

@external(erlang, "glered_ffi", "cluster_pipeline")
pub fn cluster_pipeline(
  ref: Ref,
  target: Target,
  commands: List(Command),
  key: BitArray,
  options: RequestOptions,
) -> PipelineReply

@external(erlang, "glered_ffi", "cluster_command_async")
pub fn cluster_command_async(
  ref: Ref,
  command: Command,
  key: BitArray,
  callback: fn(Reply) -> a,
  options: RequestOptions,
) -> Nil

@external(erlang, "glered_ffi", "cluster_pipeline_async")
pub fn cluster_pipeline_async(
  ref: Ref,
  commands: List(Command),
  key: BitArray,
  callback: fn(PipelineReply) -> a,
  options: RequestOptions,
) -> Nil

@external(erlang, "glered_ffi", "cluster_primaries")
pub fn cluster_primaries(ref: Ref) -> Result(List(Pid), Error)

@external(erlang, "glered_ffi", "cluster_nodes")
pub fn cluster_nodes(ref: Ref) -> Result(List(#(Address, Pid)), Error)

@external(erlang, "glered_ffi", "cluster_connect_node")
pub fn cluster_connect_node(ref: Ref, address: Address) -> Result(Pid, Error)

@external(erlang, "glered_ffi", "cluster_update_slots")
pub fn cluster_update_slots(ref: Ref, client: Option(Pid)) -> Nil

@external(erlang, "glered_ffi", "slot")
pub fn slot(key: BitArray) -> Int
