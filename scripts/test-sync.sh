#!/usr/bin/env bash
# Tests git sync with real commits and pushes, only between repos in a temp folder.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -d deps/mini.test ]; then
	echo "run scripts/test.sh first" >&2
	exit 1
fi

TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT

# Your own git config isn't used, so there is no signing and no hooks.
cat >"$TEMP/gitconfig" <<'EOF'
[user]
	name = bloknot test
	email = test@example.com
[init]
	defaultBranch = main
EOF
export GIT_CONFIG_GLOBAL="$TEMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
export XDG_STATE_HOME="$TEMP/state" TMPDIR="$TEMP" NO_COLOR=1
export BLOKNOT_SYNC_TEST=1

nvim --headless --noplugin -i NONE -u tests/init.lua \
	-c "lua MiniTest.run_file('tests/sync/test_sync.lua')"
