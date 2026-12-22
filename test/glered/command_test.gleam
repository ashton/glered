import glered/command

pub fn arguments_test() {
  assert command.new("SET")
    |> command.arg("key")
    |> command.args(["a", "b"])
    |> command.int(-1)
    |> command.float(1.5)
    |> command.bits(<<255>>)
    |> command.bits(<<1:1>>)
    |> command.to_list
    == [
      <<"SET">>,
      <<"key">>,
      <<"a">>,
      <<"b">>,
      <<"-1">>,
      <<"1.5">>,
      <<255>>,
      <<128>>,
    ]
}
