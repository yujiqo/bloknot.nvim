#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d deps/mini.test ]; then
	git -c advice.detachedHead=false clone --quiet --depth 1 --branch v0.19.0 \
		https://github.com/nvim-mini/mini.test deps/mini.test
fi

temporary=$(mktemp -d)
export XDG_STATE_HOME="$temporary/state" XDG_CACHE_HOME="$temporary/cache"
trap 'rm -rf "$temporary"' EXIT

nvim --headless --noplugin -i NONE -u tests/init.lua -c "lua MiniTest.run()"
