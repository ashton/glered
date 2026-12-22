//// Commands to be sent to a server.
////
//// ```gleam
//// command.new("SET")
//// |> command.arg("visits")
//// |> command.int(1)
//// |> command.args(["EX", "60"])
//// ```

import gleam/bit_array
import gleam/float
import gleam/int
import gleam/list

pub opaque type Command {
  // The arguments are in reverse order.
  Command(name: String, arguments: List(BitArray))
}

/// Create a command without arguments.
///
/// Subcommands are arguments, so `CLUSTER INFO` is written as
/// `command.new("CLUSTER") |> command.arg("INFO")`.
pub fn new(name: String) -> Command {
  Command(name:, arguments: [])
}

/// Append a string argument.
pub fn arg(command: Command, argument: String) -> Command {
  bits(command, bit_array.from_string(argument))
}

/// Append several string arguments.
pub fn args(command: Command, arguments: List(String)) -> Command {
  list.fold(arguments, command, arg)
}

/// Append an integer argument.
pub fn int(command: Command, argument: Int) -> Command {
  arg(command, int.to_string(argument))
}

/// Append a float argument.
pub fn float(command: Command, argument: Float) -> Command {
  arg(command, float.to_string(argument))
}

/// Append a binary argument, which does not need to be valid UTF-8.
///
/// Bit arrays that aren't a whole number of bytes are padded with zero bits.
pub fn bits(command: Command, argument: BitArray) -> Command {
  let argument = bit_array.pad_to_bytes(argument)
  Command(..command, arguments: [argument, ..command.arguments])
}

@internal
pub fn to_list(command: Command) -> List(BitArray) {
  [bit_array.from_string(command.name), ..list.reverse(command.arguments)]
}
