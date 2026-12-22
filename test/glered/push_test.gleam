import gleam/option.{None}
import glered/push
import glered/value.{Array, BulkString, Integer, Null}

pub fn unknown_message_test() {
  assert push.from_values([BulkString(<<"custom">>), Integer(1)])
    == push.Other("custom", [Integer(1)])
  assert push.from_values([Integer(1)]) == push.Other("", [Integer(1)])
}

pub fn channel_with_invalid_utf8_test() {
  let data = [BulkString(<<255>>), BulkString(<<"hi">>)]
  assert push.from_values([BulkString(<<"message">>), ..data])
    == push.Other("message", data)
}

pub fn invalidate_test() {
  let kind = BulkString(<<"invalidate">>)
  assert push.from_values([kind, Null]) == push.Invalidate(None)
  assert push.from_values([kind, Array([Integer(1)])])
    == push.Other("invalidate", [Array([Integer(1)])])
}
