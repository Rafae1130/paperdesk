#!/bin/bash
# Builds the Windows app (Git Bash).
cd "$(dirname "$0")/.." && . tool/env.sh || exit 1
# For the list of problems: which version it was.
BUILD="${BUILD:-$(date '+%Y-%m-%d %H:%M') $(git rev-parse --short HEAD 2>/dev/null)}"
$flutter build windows --release "--dart-define=BUILD=$BUILD" "$@" < /dev/null
