//// Events about the state of connections and clusters.
////
//// Use `glered.events` or `cluster.events` to receive them.

import gleam/dynamic.{type Dynamic}
import gleam/erlang/process.{type Pid}
import gleam/option.{type Option}
import glered/address.{type Address}
import glered/error.{type ServerError}

/// An event about the connection to a single node.
pub type ConnectionEvent {
  ConnectionEvent(
    status: ConnectionStatus,
    address: Address,
    /// The client process. Use `glered.from_pid` to send commands to it.
    client: Pid,
    /// The id of the node within the cluster, if known.
    node_id: Option(String),
  )
}

pub type ConnectionStatus {
  /// The connection was established.
  Connected
  /// The connection could not be established. The client keeps on trying.
  ConnectError(reason: Dynamic)
  /// The server rejected the commands used for initializing the connection, for
  /// example because of invalid credentials.
  InitRejected(errors: List(ServerError))
  /// The initialization of the connection failed for another reason.
  InitInterrupted(reason: Dynamic)
  /// The connection was closed. The client tries to reconnect.
  SocketClosed(reason: Dynamic)
  /// The connection was not established within `config.node_down_timeout`.
  NodeDownTimeout
  /// The node is no longer part of the cluster, or the client was deactivated.
  NodeDeactivated
  /// Too many commands are waiting, so commands are being dropped.
  QueueFull
  /// The queue has recovered from being full.
  QueueOk
  /// The client stopped.
  ClientStopped(reason: Dynamic)
}

/// An event about a cluster.
pub type ClusterEvent {
  /// The cluster is ready, and connections to all primary nodes are established.
  ClusterOk
  /// The cluster is no longer ready. Some commands may still succeed.
  ClusterNotOk(reason: ClusterProblem)
  /// A new mapping from slots to nodes was discovered.
  SlotMapUpdated(slots: List(SlotRange), version: Int, from: Address)
  /// The node could not provide the slot mapping.
  SlotMapRejected(error: ServerError, from: Address)
  /// The node provided an empty slot mapping.
  SlotMapEmpty(from: Address)
  /// The cluster client stopped.
  ClusterStopped(reason: Dynamic)
  /// The connection to one of the nodes changed.
  NodeEvent(role: Role, event: ConnectionEvent)
}

pub type ClusterProblem {
  /// A primary node is unreachable.
  PrimaryDown
  /// The command queue of a primary node is full.
  PrimaryQueueFull
  /// Some connections aren't established yet.
  Pending
  /// Some slots aren't served by any node.
  NotAllSlotsCovered
  /// A primary node has fewer replicas than `cluster.min_replicas`.
  TooFewReplicas
}

pub type Role {
  Primary
  /// The node isn't known to be a primary node. This is also the role of nodes
  /// before the slot mapping has been discovered.
  Replica
}

/// The nodes serving an inclusive range of slots.
pub type SlotRange {
  SlotRange(first: Int, last: Int, primary: Node, replicas: List(Node))
}

pub type Node {
  /// The host of the address is empty if it isn't known by the cluster.
  Node(address: Address, id: String)
}
