//// The values a server can reply with.

import gleam/dict.{type Dict}
import gleam/dynamic.{type Dynamic}
import gleam/dynamic/decode.{type Decoder}
import gleam/list
import gleam/set.{type Set}
import glered/error.{type ServerError}

pub type Value {
  /// A simple, bulk or verbatim string. Strings are binary safe, so they are not
  /// necessarily valid UTF-8.
  BulkString(BitArray)
  /// An integer or a big number.
  Integer(Int)
  Double(Float)
  Infinity
  NegativeInfinity
  NotANumber
  Boolean(Bool)
  /// The absence of a value, such as the reply to `GET` for a missing key. It is
  /// also the reply to successful subscribe and unsubscribe commands.
  Null
  Array(List(Value))
  Map(Dict(Value, Value))
  Set(Set(Value))
  /// An error nested in another value, such as in the reply to `EXEC`.
  ErrorValue(ServerError)
  /// A value with auxiliary attributes.
  Attributed(value: Value, attributes: Dict(Value, Value))
  /// Out-of-band data nested in another value. Regular push messages are given
  /// to the `config.on_push` callback.
  Pushed(List(Value))
}

/// Decode a value using a decoder from `gleam/dynamic/decode`.
///
/// See `to_dynamic` for how values are represented.
///
/// ```gleam
/// value.decode(value.BulkString(<<"hello">>), decode.string)
/// // -> Ok("hello")
/// ```
pub fn decode(
  value: Value,
  using decoder: Decoder(a),
) -> Result(a, List(decode.DecodeError)) {
  decode.run(to_dynamic(value), decoder)
}

/// Convert a value to dynamic data, to be used with `gleam/dynamic/decode`.
///
/// - Strings can be decoded using `decode.string` or `decode.bit_array`.
/// - `Null` can be decoded using `decode.optional`.
/// - Arrays, sets and pushed data can be decoded using `decode.list`.
/// - Maps can be decoded using `decode.dict` or `decode.field`.
/// - Attributes are discarded.
/// - `Infinity`, `NegativeInfinity`, `NotANumber` and `ErrorValue` have no
///   equivalent, so the decoders for basic types reject them.
pub fn to_dynamic(value: Value) -> Dynamic {
  case value {
    BulkString(bits) -> dynamic.bit_array(bits)
    Integer(int) -> dynamic.int(int)
    Double(float) -> dynamic.float(float)
    Boolean(bool) -> dynamic.bool(bool)
    Null -> dynamic.nil()
    Array(items) | Pushed(items) -> dynamic.list(list.map(items, to_dynamic))
    Set(items) -> dynamic.list(items |> set.to_list |> list.map(to_dynamic))
    Map(entries) ->
      entries
      |> dict.to_list
      |> list.map(fn(entry) { #(to_dynamic(entry.0), to_dynamic(entry.1)) })
      |> dynamic.properties
    Attributed(value:, attributes: _) -> to_dynamic(value)
    Infinity | NegativeInfinity | NotANumber | ErrorValue(_) -> coerce(value)
  }
}

@external(erlang, "glered_ffi", "identity")
fn coerce(value: Value) -> Dynamic
