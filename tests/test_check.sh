#!/bin/bash
# Tests for ./check (exit 0 green, 1 a test failed, 2 could not run). Red cases run on a
# copy of the repo's files, so the real tree is never touched. Takes a few minutes: each
# copy is a fresh Gradle build.
D=$(cd "$(dirname "$0")/.." && pwd)
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }
# expect NAME WANT_EXIT OUTPUT_MUST_CONTAIN -- COMMAND...
expect() {
  local name=$1 want=$2 needle=$3; shift 4
  out=$("$@" 2>&1); code=$?
  [ "$code" = "$want" ] || { bad "$name: exit $code, want $want"; printf '%s\n' "$out" | tail -8; return; }
  [ -z "$needle" ] || printf '%s' "$out" | grep -qF -- "$needle" || { bad "$name: output lacks '$needle'"; return; }
  ok "$name"
}
# copy: tracked and untracked-unignored files, plus local.properties (ignored, names the SDK).
copy() {
  local c; c=$(mktemp -d)
  (cd "$D" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | (cd "$c" && tar xf -)
  cp "$D/local.properties" "$c/"
  echo "$c"
}
t=app/src/test/java/dev/chavan/snake/CheckProbeTest.kt

expect "green from any cwd" 0 "ok   unit" -- sh -c "cd / && '$D/check'"
printf '%s' "$out" | grep -q Terminated && bad "green run prints job-control noise" || ok "green run is quiet"

c=$(copy)
printf 'package dev.chavan.snake\nimport org.junit.Assert.assertEquals\nimport org.junit.Test\nclass CheckProbeTest { @Test fun probe() = assertEquals(1, 2) }\n' > "$c/$t"
expect "a failing unit test exits 1" 1 "CheckProbeTest > probe FAILED" -- "$c/check"
printf 'package dev.chavan.snake\nclass CheckProbeTest { val x: Int = "not an int" }\n' > "$c/$t"
expect "a compile error exits 1" 1 "CheckProbeTest.kt" -- "$c/check"
rm -f "$c/$t"

rm "$c/local.properties"
expect "no Android SDK exits 2, not 1" 2 "could not run" -- env ANDROID_HOME= ANDROID_SDK_ROOT= "$c/check"
cp "$D/local.properties" "$c/"

# A suite killed by a signal that is not the watchdog's is a crash: exit 1, named, not a timeout.
printf '#!/bin/bash\nkill -SEGV 0\n' > "$c/.claude/hooks/test_stop_tests.sh"
expect "a crashing suite exits 1 and names the signal" 1 "FAIL stop-hook (died from signal 11)" -- "$c/check"
printf '%s' "$out" | grep -q "did not finish" && bad "a crash is reported as a timeout" || ok "a crash is not reported as a timeout"

# A hung suite is stopped by check's own limit and leaves nothing running.
hang="sleep 3704.$$"   # this run's own, so a parallel run is not mistaken for a leftover
# gone PATTERN: 0 once no process matches (waiting up to 2 s for a killed one to exit), 1 if one
# is still running, 2 if pgrep itself fails, so a broken pgrep cannot look like a clean exit.
gone() { local n=0 st; while :; do pgrep -qx -f "$1"; st=$?; [ $st = 1 ] && return 0; [ $st = 0 ] || return 2
  [ $n -ge 20 ] && return 1; sleep 0.1; n=$((n+1)); done; }
$hang & s=$!; sleep 0.2; gone "$hang"; [ $? = 1 ] && ok "a live hang is seen" || bad "a live hang is not seen"
kill $s; wait $s 2>/dev/null
sleep 3704.1 & other=$!   # another run's: must not count against this one
printf '#!/bin/bash\necho hang-marker >&2\n%s\n' "$hang" > "$c/.claude/hooks/test_stop_tests.sh"
expect "a hung suite exits 2" 2 "did not finish" -- env CHECK_TEST=1 CHECK_LIMIT=20 "$c/check"
printf '%s' "$out" | grep -q hang-marker && ok "a hung suite's own output still shows" || bad "a hung suite's own output is hidden"
printf '%s' "$out" | grep -q Terminated && bad "hung run prints job-control noise" || ok "hung run is quiet"
gone "$hang" && ok "hung suite is killed" || bad "hung suite left running"
kill $other; wait $other 2>/dev/null
rm -rf "$c"

# --- Watchdog edges, with a stand-in for the stop-hook suite ---
c=$(copy)
scr=$(mktemp -d)
standin() { printf '#!/bin/bash\n%s\n' "$1" > "$c/.claude/hooks/test_stop_tests.sh"; }
# A crash is named, quiet (no "Segmentation fault" line from job control) and shows the
# suite's own output.
standin 'echo crash-marker >&2; kill -SEGV 0'
expect "a crash is named" 1 "FAIL stop-hook (died from signal 11)" -- env CHECK_TEST=1  "$c/check"
# Only bash's job-control report ("<pid> Segmentation fault: 11") is noise; a suite's own crash
# report (pytest prints "Fatal Python error: Segmentation fault") is useful output and stays.
printf '%s' "$out" | grep -q -E '[0-9]+ Segmentation fault' && bad "a crash prints job-control noise" || ok "a crash is quiet"
printf '%s' "$out" | grep -q crash-marker && ok "a crashed suite's output shows" || bad "a crashed suite's output is hidden"
# A status of 129 or more that is no signal (exit 255) is a plain failure, not "signal 127".
standin 'exit 255'
expect "exit 255 is a plain failure" 1 "FAIL stop-hook" -- env CHECK_TEST=1  "$c/check"
printf '%s' "$out" | grep -q "died from signal" && bad "exit 255 reported as a signal" || ok "exit 255 not reported as a signal"
# A suite that traps TERM and exits 1 at the limit still timed out: the mark decides.
standin "trap 'exit 1' TERM; sleep 3713.$$ & wait"
expect "a suite trapping TERM still times out" 2 "stop-hook did not finish" -- env CHECK_TEST=1 CHECK_LIMIT=4  "$c/check"
pkill -x -f "sleep 3713.$$" 2>/dev/null
# A suite that traps TERM and exits 0 at the limit timed out: it must never pass.
standin "trap 'exit 0' TERM; sleep 3719.$$ & wait"
expect "a suite exiting 0 at the limit is not a pass" 2 "stop-hook did not finish" -- env CHECK_TEST=1 CHECK_LIMIT=4  "$c/check"
pkill -x -f "sleep 3719.$$" 2>/dev/null
# Only 129-192 are signals: 128 and 193 are plain failures; 129 and 192 are signals 1 and 64.
for st in 128 193; do
  standin "exit $st"
  expect "exit $st is a plain failure" 1 "FAIL stop-hook" -- env CHECK_TEST=1  "$c/check"
  printf '%s' "$out" | grep -q "died from signal" && bad "exit $st reported as a signal" || ok "exit $st not reported as a signal"
done
standin 'exit 129'
expect "exit 129 is signal 1" 1 "FAIL stop-hook (died from signal 1)" -- env CHECK_TEST=1  "$c/check"
standin 'exit 192'
expect "exit 192 is signal 64" 1 "FAIL stop-hook (died from signal 64)" -- env CHECK_TEST=1  "$c/check"
# No usable TMPDIR: a loud could-not-run, not a misread timeout.
standin 'exit 0'
expect "no usable TMPDIR exits 2" 2 "cannot create a temp directory" -- env TMPDIR=/nonexistent/dir CHECK_TEST=1  "$c/check"
# A run leaves no temp files of its own.
expect "green with a scratch TMPDIR" 0 "" -- env TMPDIR="$scr" CHECK_TEST=1  "$c/check"
find "$scr" -maxdepth 1 -name 'check-marks.*' | grep -q . && bad "temp files left after a run" || ok "no temp files left after a run"
# Stopped from outside (a hook's limit, Ctrl-C): the running suite and its watchdog stop too,
# and nothing is left behind.
standin "echo started >&2; sleep 3716.$$"
perl -e 'setpgrp(0, 0); exec @ARGV or die' env TMPDIR="$scr" CHECK_TEST=1 CHECK_LIMIT=9$$  "$c/check" >/dev/null 2>&1 &
cp=$!
n=0; until pgrep -qxf "sleep 3716.$$" || [ $n -ge 1200 ]; do sleep 0.1; n=$((n+1)); done
pgrep -qxf "sleep 3716.$$" && ok "the stand-in suite started" || bad "the stand-in suite never started"
kill -TERM -- -"$cp"; wait "$cp" 2>/dev/null; st=$?
[ "$st" = 143 ] && ok "a check stopped by TERM exits 143" || bad "a check stopped by TERM exits $st, want 143"
n=0; while pgrep -qxf "sleep 3716.$$" && [ $n -lt 30 ]; do sleep 0.1; n=$((n+1)); done
pgrep -qxf "sleep 3716.$$" && bad "a stopped check leaves its suite running" || ok "a stopped check stops its suite"
pgrep -qxf "sleep 9$$" && bad "a stopped check leaves its watchdog running" || ok "a stopped check stops its watchdog"
find "$scr" -maxdepth 1 -name 'check-marks.*' | grep -q . && bad "a stopped check leaves temp files" || ok "a stopped check leaves no temp files"
pkill -x -f "sleep 3716.$$" 2>/dev/null
# Ctrl-C: the same cleanup, and exit 130. A job started with & inherits SIGINT ignored, and
# bash cannot trap a signal ignored on entry, so perl restores the default first, as a
# terminal's foreground job would have it.
standin "sleep 3721.$$"
perl -e '$SIG{INT} = "DEFAULT"; setpgrp(0, 0); exec @ARGV or die' env TMPDIR="$scr" CHECK_TEST=1 CHECK_LIMIT=9$$  "$c/check" >/dev/null 2>&1 &
cp=$!
n=0; until pgrep -qxf "sleep 3721.$$" || [ $n -ge 1200 ]; do sleep 0.1; n=$((n+1)); done
kill -INT -- -"$cp"
# Never hang here: give check 10 s to stop, then kill it and fail.
n=0; while kill -0 "$cp" 2>/dev/null && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done
kill -0 "$cp" 2>/dev/null && { bad "Ctrl-C did not stop check in 10 s"; kill -KILL -- -"$cp"; }
wait "$cp" 2>/dev/null; st=$?
[ "$st" = 130 ] && ok "a check stopped by Ctrl-C exits 130" || bad "a check stopped by Ctrl-C exits $st, want 130"
n=0; while pgrep -qxf "sleep 3721.$$" && [ $n -lt 30 ]; do sleep 0.1; n=$((n+1)); done
pgrep -qxf "sleep 3721.$$" && bad "Ctrl-C leaves the suite running" || ok "Ctrl-C stops the suite"
pgrep -qxf "sleep 9$$" && bad "Ctrl-C leaves the watchdog running" || ok "Ctrl-C stops the watchdog"
find "$scr" -maxdepth 1 -name 'check-marks.*' | grep -q . && bad "Ctrl-C leaves temp files" || ok "Ctrl-C leaves no temp files"
pkill -x -f "sleep 3721.$$" 2>/dev/null
rm -rf "$c" "$scr"

[ "$fail" = 0 ] && echo "all passed"
exit "$fail"
