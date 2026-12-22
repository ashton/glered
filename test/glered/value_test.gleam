import gleam/dict
import gleam/dynamic/decode
import gleam/option.{None, Some}
import gleam/set
import glered/error.{ServerError}
import glered/value.{Array, BulkString, Double, Integer, Null}

pub fn decode_test() {
  assert value.decode(BulkString(<<"a">>), decode.string) == Ok("a")
  assert value.decode(BulkString(<<255>>), decode.bit_array) == Ok(<<255>>)
  assert value.decode(Integer(1), decode.int) == Ok(1)
  assert value.decode(Double(1.5), decode.float) == Ok(1.5)
  assert value.decode(value.Boolean(True), decode.bool) == Ok(True)
  assert value.decode(Null, decode.optional(decode.int)) == Ok(None)
  assert value.decode(Integer(1), decode.optional(decode.int)) == Ok(Some(1))
  assert value.decode(Array([Integer(1), Integer(2)]), decode.list(decode.int))
    == Ok([1, 2])
  assert value.decode(
      value.Set(set.from_list([Integer(1)])),
      decode.list(decode.int),
    )
    == Ok([1])
  assert value.decode(
      value.Map(dict.from_list([#(BulkString(<<"a">>), Integer(1))])),
      decode.dict(decode.string, decode.int),
    )
    == Ok(dict.from_list([#("a", 1)]))
  assert value.decode(value.Attributed(Integer(1), dict.new()), decode.int)
    == Ok(1)
}

pub fn decode_unsupported_test() {
  let assert Error(_) = value.decode(BulkString(<<255>>), decode.string)
  let assert Error(_) = value.decode(value.Infinity, decode.float)
  let assert Error(_) = value.decode(value.NotANumber, decode.float)
  let assert Error(_) =
    value.decode(value.ErrorValue(ServerError("ERR", "oops")), decode.string)
}
