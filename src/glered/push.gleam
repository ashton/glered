//// Out-of-band messages pushed by the server, most notably pub/sub messages.
////
//// Use `config.on_push` to receive them.

import gleam/bit_array
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import glered/value.{type Value, Array, BulkString, Integer, Null}

pub type Push {
  /// A message published to a channel subscribed to using `SUBSCRIBE`.
  Message(channel: String, payload: BitArray)
  /// A message published to a channel matching a pattern subscribed to using
  /// `PSUBSCRIBE`.
  PatternMessage(pattern: String, channel: String, payload: BitArray)
  /// A message published to a shard channel subscribed to using `SSUBSCRIBE`.
  ShardMessage(channel: String, payload: BitArray)
  /// Confirms a subscription. `count` is the number of subscriptions the
  /// connection has afterwards.
  Subscribed(to: Subscription, count: Int)
  /// Confirms the end of a subscription. There is no subscription when
  /// unsubscribing from everything without being subscribed to anything.
  Unsubscribed(from: Option(Subscription), count: Int)
  /// Keys tracked using `CLIENT TRACKING` were modified. All keys are to be
  /// considered modified when `keys` is `None`.
  Invalidate(keys: Option(List(BitArray)))
  /// Any other message, including the above ones if the name of a channel or
  /// pattern isn't valid UTF-8.
  Other(kind: String, data: List(Value))
}

pub type Subscription {
  Channel(name: String)
  Pattern(pattern: String)
  ShardChannel(name: String)
}

@internal
pub fn from_values(values: List(Value)) -> Push {
  case values {
    [BulkString(kind), ..data] -> {
      let kind = bit_array.to_string(kind) |> result.unwrap("")
      parse(kind, data) |> result.unwrap(Other(kind:, data:))
    }
    data -> Other(kind: "", data:)
  }
}

fn parse(kind: String, data: List(Value)) -> Result(Push, Nil) {
  case kind, data {
    "message", [BulkString(channel), BulkString(payload)] -> {
      use channel <- result.map(bit_array.to_string(channel))
      Message(channel:, payload:)
    }
    "smessage", [BulkString(channel), BulkString(payload)] -> {
      use channel <- result.map(bit_array.to_string(channel))
      ShardMessage(channel:, payload:)
    }
    "pmessage", [BulkString(pattern), BulkString(channel), BulkString(payload)]
    -> {
      use pattern <- result.try(bit_array.to_string(pattern))
      use channel <- result.map(bit_array.to_string(channel))
      PatternMessage(pattern:, channel:, payload:)
    }
    "subscribe", _ -> subscribed(data, Channel)
    "psubscribe", _ -> subscribed(data, Pattern)
    "ssubscribe", _ -> subscribed(data, ShardChannel)
    "unsubscribe", _ -> unsubscribed(data, Channel)
    "punsubscribe", _ -> unsubscribed(data, Pattern)
    "sunsubscribe", _ -> unsubscribed(data, ShardChannel)
    "invalidate", [Null] -> Ok(Invalidate(None))
    "invalidate", [Array(keys)] -> {
      use keys <- result.map(list.try_map(keys, bulk_string))
      Invalidate(Some(keys))
    }
    _, _ -> Error(Nil)
  }
}

fn subscribed(
  data: List(Value),
  subscription: fn(String) -> Subscription,
) -> Result(Push, Nil) {
  case data {
    [BulkString(name), Integer(count)] -> {
      use name <- result.map(bit_array.to_string(name))
      Subscribed(to: subscription(name), count:)
    }
    _ -> Error(Nil)
  }
}

fn unsubscribed(
  data: List(Value),
  subscription: fn(String) -> Subscription,
) -> Result(Push, Nil) {
  case data {
    [Null, Integer(count)] -> Ok(Unsubscribed(from: None, count:))
    [BulkString(name), Integer(count)] -> {
      use name <- result.map(bit_array.to_string(name))
      Unsubscribed(from: Some(subscription(name)), count:)
    }
    _ -> Error(Nil)
  }
}

fn bulk_string(value: Value) -> Result(BitArray, Nil) {
  case value {
    BulkString(bits) -> Ok(bits)
    _ -> Error(Nil)
  }
}
