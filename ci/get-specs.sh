#!/usr/bin/env bash
# Gets the official MongoDB specs, with their tests, into .specs (gitignored).
# They have their own license, so they are not in this repo. The tests that
# need them fail with a clear text when the folder is missing.
set -euo pipefail

commit=49d9ac24315a5d4b3d0ab367bdc42b4374dd5e6d
dir=$(cd "$(dirname "$0")/.." && pwd)/.specs
[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$commit" ] && exit 0
mkdir -p "$dir"
git -C "$dir" init -q
git -C "$dir" fetch -q --depth 1 https://github.com/mongodb/specifications.git "$commit"
git -C "$dir" checkout -q FETCH_HEAD
