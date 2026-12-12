#!/bin/bash
# Claude Code Stop hook: Claude may not finish a turn while the JVM unit tests fail.
# Exit 2 blocks the stop and sends stderr back to Claude; exit 1 lets it stop but
# shows the user an error; exit 0 is a clean stop.
# It blocks only on evidence that the code is broken (failing tests, compile errors).
# Anything else, such as a missing JDK or SDK on a fresh clone, is the user's to fix.
# Gradle skips work when nothing changed, so a stop with no edits costs about a second.

# The script's own location, not CLAUDE_PROJECT_DIR, which may point elsewhere.
cd "$(dirname "$0")/../.." || exit 1

cmd="./gradlew testDebugUnitTest --console=plain"
limit=240  # seconds; under the 300 s Claude Code allows in settings.json
# The hook's own tests swap in a command and a limit. Ignored unless asked for, so a
# stray exported variable cannot quietly turn the gate off.
if [ "$SNAKE_HOOK_TEST" = 1 ]; then
  cmd="${SNAKE_TEST_CMD:-$cmd}"
  limit="${SNAKE_HOOK_LIMIT:-$limit}"
fi

jbr="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
[ -z "$JAVA_HOME" ] && [ -d "$jbr" ] && export JAVA_HOME="$jbr"

# stop_hook_active is true when Claude is already continuing because this hook blocked
# it once; blocking again could loop forever. Only an explicit false allows a block:
# unreadable input means one missed block, never an endless loop.
if grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*false'; then
  active=false
else
  active=true
fi

log=$(mktemp) || { echo "stop hook: cannot create a temp log; tests not run" >&2; exit 1; }
mark="$log.watchdog"   # the watchdog creates it before it kills
trap 'rm -f "$log" "$mark"' EXIT

# macOS has no timeout(1). Job control gives each background job its own process
# group, so the watchdog can stop the whole tree, not just the shell. It leaves a mark
# first, so tests killed by any other signal (a crash) are not called a timeout.
set -m
sh -c "$cmd" </dev/null >"$log" 2>&1 &
pid=$!
( sleep "$limit"; : > "$mark"; kill -TERM -- -"$pid" ) >/dev/null 2>&1 &
dog=$!
# Wait and reap with stderr closed: job control reports a killed job as Terminated (or a
# crash as Segmentation fault), and that line would reach Claude with the block message.
wait "$pid" 2>/dev/null
status=$?
{ kill -TERM -- -"$dog"; wait "$dog"; } 2>/dev/null
# The mark alone decides a timeout, before anything else (tests may trap TERM and exit with
# any status, 0 included: timed-out tests are never a pass); only statuses 129-192 are signals.
if [ -e "$mark" ]; then
  printf 'stop hook: tests did not finish in %ss and were stopped. Not a pass.\n' "$limit" >&2
  exit 1
fi
[ $status = 0 ] && exit 0
if [ $status -gt 128 ] && [ $status -le 192 ]; then
  printf 'stop hook: tests died from signal %s. Not a pass.\n' "$((status - 128))" >&2
  exit 1
fi

# Evidence the code is broken: a JUnit result line, Gradle's count, a Kotlin error.
broken='^[A-Za-z0-9_.$]+ > .+ FAILED$|tests completed, [0-9]+ failed|^e: '
if ! grep -Eq "$broken" "$log"; then
  printf 'stop hook: could not run the tests (%s). This is not a test failure:\n' "$cmd" >&2
  tail -20 "$log" >&2
  exit 1
fi
summary=$(grep -E "$broken" "$log" | head -40)

if [ "$active" = "true" ]; then
  printf 'Unit tests still failing after one fix attempt; stopping so you can look.\n%s\n' "$summary" >&2
  exit 1
fi
printf 'Unit tests are failing (%s). Fix them before finishing:\n%s\n' "$cmd" "$summary" >&2
exit 2
