#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d deps/mini.test ]; then
	git -c advice.detachedHead=false clone --quiet --depth 1 --branch v0.19.0 \
		https://github.com/nvim-mini/mini.test deps/mini.test
fi

XDG_STATE_HOME=$(mktemp -d)
export XDG_STATE_HOME
trap 'rm -rf "$XDG_STATE_HOME"' EXIT

nvim --headless --noplugin -i NONE -u tests/init.lua -c "lua MiniTest.run()"
