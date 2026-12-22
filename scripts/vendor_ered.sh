#!/bin/sh
# Replace the vendored copy of ered in src/ered.
#
# Usage: scripts/vendor_ered.sh <commit or tag> [repository]
#
# Two changes are made to the original source:
#
# 1. Modules and registered names are prefixed with `glered_`, so they don't
#    clash with ered itself if both are used by the same application.
# 2. The parser returns sets as `{set, sets:set()}`. Otherwise they can't be told
#    apart from maps, as both are represented by Erlang maps.
set -eu

ref=${1:?"usage: $0 <commit or tag> [repository]"}
repository=${2:-https://github.com/Ericsson/ered}
target=$(cd "$(dirname "$0")/.." && pwd)/src/ered
checkout=$(mktemp -d)
trap 'rm -rf "$checkout"' EXIT

git clone --quiet "$repository" "$checkout"
git -C "$checkout" checkout --quiet "$ref"
commit=$(git -C "$checkout" rev-parse HEAD)

rm -rf "$target"
mkdir -p "$target"

for file in "$checkout"/src/*.erl; do
  {
    echo "%% From https://github.com/Ericsson/ered at commit $commit,"
    echo "%% modified by scripts/vendor_ered.sh of glered."
    echo "%%"
    sed 's/^/%% /; s/ *$//' "$checkout/LICENSE"
    echo
    sed -E 's/\bered(_[a-z_]+)?\b/glered_ered\1/g' "$file"
  } >"$target/glered_$(basename "$file")"
done

parser=$target/glered_ered_parser.erl
sed -i.bak -E '/^parse_set\(Acc\) ->/,/^$/ s/fun\(done\) -> Acc;/fun(done) -> {set, Acc};/' "$parser"
sed -i.bak 's/| sets:set(parse_result()) |/| {set, sets:set(parse_result())} |/' "$parser"
rm "$parser.bak"

if [ "$(grep -c '{set, ' "$parser")" -ne 2 ]; then
  echo "error: the parser has changed, so sets could not be patched" >&2
  exit 1
fi
