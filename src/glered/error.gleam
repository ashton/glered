//// The errors returned when starting clients and running commands.

import gleam/dynamic.{type Dynamic}

/// An error sent by the server, such as
/// `WRONGTYPE Operation against a key holding the wrong kind of value`.
pub type ServerError {
  /// `code` is the first word of the error, for example `"WRONGTYPE"`, and
  /// `message` is the rest of it.
  ServerError(code: String, message: String)
}

/// The reason a command or pipeline has no successful reply.
pub type Error {
  /// The server replied with an error.
  CommandFailed(error: ServerError)
  /// No reply arrived within the time set using `with_timeout`. The command may
  /// still be executed by the server.
  RequestTimeout
  /// The command was dropped because too many commands were waiting. See
  /// `config.max_waiting`.
  QueueOverflow
  /// The connection was lost and not recovered within
  /// `config.node_down_timeout`.
  NodeDown
  /// The node is no longer part of the cluster, or the client was deactivated.
  NodeDeactivated
  /// The client stopped before the reply arrived.
  ClientStopped(reason: Dynamic)
  /// There is no running client. It was closed, or its name is not registered.
  ClientNotRunning
  /// The slot of the key isn't served by any known node. This is also the error
  /// for commands sent before the cluster client has discovered the cluster.
  UnmappedSlot
  /// The primary node responsible for the key has no replicas.
  NoReplica
  /// None of the replicas responsible for the key are available.
  ClientDown
}

/// The reason a client could not be started.
pub type StartError {
  /// The `glered` OTP application is not running. It is started automatically
  /// by `gleam run`, `gleam test` and in releases.
  ApplicationNotStarted
  /// A process is already registered using the given name.
  NameAlreadyRegistered
  /// A cluster client needs the address of at least one node.
  NoAddresses
  /// The certificate authorities of the operating system could not be loaded.
  CertificatesUnavailable(reason: Dynamic)
  /// The client process failed to start.
  StartFailed(reason: Dynamic)
}
