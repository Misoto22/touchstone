#!/bin/sh
# Build it, and put it where `touchstone` looks for it.
set -eu
cd "$(dirname "$0")/.."
cargo build --release --locked
place="${XDG_STATE_HOME:-$HOME/.local/state}/touchstone/bin"
mkdir -p "$place"
# A file that runs is replaced, not written over.
cp target/release/touchstone-front "$place/touchstone-front.new"
mv "$place/touchstone-front.new" "$place/touchstone-front"
echo "$place/touchstone-front"
