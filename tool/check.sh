#!/bin/bash
# Every check that needs no built app, side by side (on Windows in Git Bash): format, analyser, unit tests, sign-in helper.
cd "$(dirname "$0")/.." && . tool/env.sh || exit 1
# A real paper to test with as well, if there is one.
[ -z "$PAPER" ] && [ -f "$T/ui/paper.pdf" ] && export PAPER=$(cygpath -m "$T/ui/paper.pdf")
L=$(mktemp -d); trap 'rm -rf "$L"' EXIT
part() { name=$1; shift; ("$@" > "$L/$name" 2>&1 < /dev/null; echo $? > "$L/$name.code") & }
part format $dart format --output=none --set-exit-if-changed lib test tool
part analyse $flutter analyze --no-pub
part tests $flutter test --no-pub -j 6 "$@"
part helper node --test test/web_worker_test.mjs test/gpt_worker_test.mjs
wait; bad=0
for p in format analyse tests helper; do
  if [ "$(cat "$L/$p.code")" = 0 ]; then echo "ok   $p: $(grep -aoE '\+[0-9]+[^:]*: All tests passed!|No issues found!|Formatted .*|pass [0-9]+' "$L/$p" | tail -1)"
  else echo "FAIL $p"; tail -40 "$L/$p"; bad=1; fi
done
exit $bad
