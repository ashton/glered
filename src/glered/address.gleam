//// Where a Valkey or Redis node can be reached.

pub type Address {
  /// A host name or IP address, and a port.
  Tcp(host: String, port: Int)
  /// The path of a Unix domain socket.
  UnixSocket(path: String)
}
