#!/bin/bash
# Builds the Windows app (Git Bash).
cd "$(dirname "$0")/.." && . tool/env.sh && $flutter build windows --release "$@" < /dev/null
