#!/bin/bash
# Tests for stop-tests.sh. Fast cases swap in shell commands for Gradle.
# With --gradle, also puts a failing test and then a compile error into the real
# project, checks the hook blocks on each, then removes them.
cd "$(dirname "$0")/../.." || exit 1
hook=.claude/hooks/stop-tests.sh
fail=0

# check NAME EXPECTED_EXIT STDIN TEST_CMD [STDERR_MUST_CONTAIN] [STDERR_MUST_NOT_CONTAIN]
# An empty TEST_CMD runs the real Gradle command.
check() {
  if [ -n "$4" ]; then
    err=$(printf '%s' "$3" | SNAKE_HOOK_TEST=1 SNAKE_TEST_CMD="$4" "$hook" 2>&1 >/dev/null)
  else
    err=$(printf '%s' "$3" | "$hook" 2>&1 >/dev/null)
  fi
  code=$?
  if [ "$code" != "$2" ]; then echo "FAIL $1: exit $code, want $2: $err"; fail=1; return; fi
  if [ -n "$5" ] && ! printf '%s' "$err" | grep -qF -- "$5"; then
    echo "FAIL $1: stderr lacks '$5': $err"; fail=1; return
  fi
  if [ -n "$6" ] && printf '%s' "$err" | grep -qF -- "$6"; then
    echo "FAIL $1: stderr has '$6'"; fail=1; return
  fi
  echo "ok   $1"
}

first='{"hook_event_name":"Stop","stop_hook_active":false}'
again='{"hook_event_name":"Stop","stop_hook_active":true}'
red="echo 'GameTest > wall FAILED'; echo '40 tests completed, 1 failed'; false"

# Blocking: only on evidence the code is broken.
check "passing tests let Claude stop"            0 "$first" true
check "failing tests block the stop"             2 "$first" "$red" "GameTest > wall FAILED"
check "compile error blocks with file and line"  2 "$first" "echo 'e: file:///x/Game.kt:3:1 Unresolved reference foo'; false" "Game.kt:3:1"
check "block message names the command"          2 "$first" "$red # marker123" "marker123"
check "block message has no job-control noise"   2 "$first" "$red" "" "Terminated"
check "summary is capped at 40 lines"            2 "$first" "i=1; while [ \$i -le 100 ]; do echo \"T > t\$i FAILED\"; i=\$((i+1)); done; false" "T > t40 FAILED" "T > t41 FAILED"

# Setup problems are not test failures: tell the user, do not send Claude to fix them.
check "setup failure does not block"             1 "$first" "echo 'ERROR: JAVA_HOME is set to an invalid directory'; false" "could not run the tests"
check "missing command does not block"           1 "$first" "./no-such-gradlew" "could not run the tests"

# Loop guard.
check "second failure stops instead of looping"  1 "$again" "$red" "still failing"
check "passing on the retry is a clean stop"     0 "$again" true
check "unreadable input never blocks"            1 "not json" "$red"
check "empty input never blocks"                 1 "" "$red"
check "input without the flag never blocks"      1 '{"hook_event_name":"Stop"}' "$red"
# A PATH holding every tool the hook uses except jq.
nojq=$(mktemp -d) && for t in grep head tail mktemp dirname; do ln -s "$(command -v $t)" "$nojq/$t"; done
PATH="$nojq:/bin" check "loop guard works without jq on PATH" 1 "$again" "$red" "still failing"
rm -rf "$nojq"

# Runs in the project no matter what CLAUDE_PROJECT_DIR says.
export CLAUDE_PROJECT_DIR=/tmp
check "runs in its own project folder"           2 "$first" 'echo "P > $(pwd) FAILED"; false' "$(pwd) FAILED"
unset CLAUDE_PROJECT_DIR

# A hang is stopped by the hook's own watchdog, never counted as a pass, and leaves
# nothing running. The process id makes the sleep this run's own, so another run of this suite
# at the same time (./release runs ./check too) is not mistaken for a leftover.
hang="sleep 3705.$$"
# gone PATTERN: 0 once no process matches (waiting up to 2 s for a killed one to exit), 1 if one
# is still running, 2 if pgrep itself fails, so a broken pgrep cannot look like a clean exit.
gone() { local n=0 st; while :; do pgrep -qx -f "$1"; st=$?; [ $st = 1 ] && return 0; [ $st = 0 ] || return 2
  [ $n -ge 20 ] && return 1; sleep 0.1; n=$((n+1)); done; }
# The check can see a live one: without this, a pgrep that never matches would pass everything.
$hang & s=$!; sleep 0.2; gone "$hang"; [ $? = 1 ] && echo "ok   a live hang is seen" || { echo "FAIL a live hang is not seen"; fail=1; }
kill $s; wait $s 2>/dev/null; gone "$hang" && echo "ok   a killed one is not" || { echo "FAIL a killed hang still shows"; fail=1; }
# Another run's hang must not count against this one (the bug: two suites at once).
sleep 3705.1 & other=$!
start=$(date +%s)
SNAKE_HOOK_LIMIT=1 check "hung tests time out, not a pass" 1 "$first" "$hang" "did not finish" "Terminated"
[ $(( $(date +%s) - start )) -lt 10 ] && echo "ok   timeout fires on time" || { echo "FAIL timeout took too long"; fail=1; }
gone "$hang" && echo "ok   hung command is killed" || { echo "FAIL hung command left running"; fail=1; }
kill $other; wait $other 2>/dev/null

# Tests killed by a signal that is not the watchdog's crashed: not a pass, signal named.
check "crashed tests are named, not a timeout" 1 "$first" 'kill -SEGV $$' "died from signal 11" "did not finish"
check "crashed tests are reported quietly" 1 "$first" 'kill -SEGV $$' "died from signal 11" "Segmentation fault"
SNAKE_HOOK_LIMIT=1 check "tests trapping TERM still time out" 1 "$first" "trap 'exit 1' TERM; sleep 3718.$$ & wait" "did not finish"
pkill -x -f "sleep 3718.$$" 2>/dev/null
# Tests that trap TERM and exit 0 at the limit timed out: never a pass, so the stop stays blocked.
SNAKE_HOOK_LIMIT=1 check "tests exiting 0 at the limit are not a pass" 1 "$first" "trap 'exit 0' TERM; sleep 3723.$$ & wait" "did not finish"
pkill -x -f "sleep 3723.$$" 2>/dev/null
check "exit 255 is not called a signal" 1 "$first" 'exit 255' "" "died from signal"

# The temp log is removed on every path.
scratch=$(mktemp -d)
TMPDIR="$scratch" check "temp log: pass path" 0 "$first" true
TMPDIR="$scratch" check "temp log: block path" 2 "$first" "$red"
SNAKE_HOOK_LIMIT=1 TMPDIR="$scratch" check "temp log: timeout path" 1 "$first" "$hang"
gone "$hang" && echo "ok   the second hung command is killed" || { echo "FAIL the second hung command left running"; fail=1; }
[ -z "$(/bin/ls -A "$scratch")" ] && echo "ok   temp logs removed" || { echo "FAIL temp logs left: $(/bin/ls -A "$scratch")"; fail=1; }
rm -rf "$scratch"

# settings.json registers the hook the way Claude Code will run it: the exact command
# string, through a shell, with a project path that contains a space.
s=.claude/settings.json
entry=$(jq -c '.hooks.Stop[0].hooks[0]' "$s" 2>/dev/null)
[ "$(printf '%s' "$entry" | jq -r .type)" = command ] && echo "ok   settings: Stop command hook" || { echo "FAIL settings: no Stop command hook in $s"; fail=1; }
limit=$(sed -n 's/^limit=\([0-9]*\).*/\1/p' "$hook")
[ "$(printf '%s' "$entry" | jq -r '.timeout // 0')" -gt "$limit" ] && echo "ok   settings: timeout above the watchdog's ${limit}s" || { echo "FAIL settings: timeout must exceed ${limit}s"; fail=1; }
run_as_claude() { printf '%s' "$first" | CLAUDE_PROJECT_DIR="$PWD" SNAKE_HOOK_TEST=1 SNAKE_TEST_CMD="$1" sh -c "$(printf '%s' "$entry" | jq -r .command)" 2>/dev/null; echo $?; }
[ "$(run_as_claude true)" = 0 ] && [ "$(run_as_claude "$red")" = 2 ] && echo "ok   settings: command runs the hook" || { echo "FAIL settings: command does not run the hook"; fail=1; }

if [ "$1" = "--gradle" ]; then
  t=app/src/test/java/dev/chavan/snake/StopHookProbeTest.kt
  trap 'rm -f "$t"' EXIT
  printf 'package dev.chavan.snake\nimport org.junit.Assert.assertEquals\nimport org.junit.Test\nclass StopHookProbeTest { @Test fun probe() = assertEquals(1, 2) }\n' >"$t"
  check "real Gradle: failing test blocks"         2 "$first" "" "StopHookProbeTest > probe FAILED"
  printf 'package dev.chavan.snake\nclass StopHookProbeTest { val x: Int = "not an int" }\n' >"$t"
  check "real Gradle: compile error blocks"        2 "$first" "" "StopHookProbeTest.kt:2"
  rm -f "$t"
  check "real Gradle: green suite stops"           0 "$first" ""
  export SNAKE_TEST_CMD=false
  check "real Gradle: stray override is ignored"   0 "$first" ""
  unset SNAKE_TEST_CMD
fi

[ $fail = 0 ] && echo "all passed"
exit $fail
