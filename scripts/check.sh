#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

stylua --check lua tests
selene lua tests
scripts/test.sh
