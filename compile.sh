#!/usr/bin/env bash
# Delegates to compile.js so there is a single build definition.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
exec node compile.js
