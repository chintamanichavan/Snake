#!/bin/bash
# Tests for ./release. Throwaway keys, on copies that are real git repos, so neither the real key
# nor the real tree is touched. One real release; about 2 minutes in all. The other cases replace
# ./gradlew and ./check in their copy with fakes that hand back that build.
D=$(cd "$(dirname "$0")/.." && pwd)
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
BT="$HOME/Library/Android/sdk/build-tools/36.0.0"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
unset "${!RELEASE_@}" "${!GIT_@}"
PW=' thr ow\away$1 '   # spaces inside and at both ends, a backslash, a dollar: all must arrive
fail=0
ok()  { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

newkey() { printf '%s\n%s\n' "$PW" "$PW" | "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$T/$1.jks" -storetype PKCS12 \
  -alias snake -keyalg RSA -keysize 2048 -validity 100 -dname "CN=$1" >/dev/null 2>&1; chmod 600 "$T/$1.jks"; }
print() { printf '%s\n' "$PW" | "$JAVA_HOME/bin/keytool" -list -v -keystore "$T/$1.jks" -alias snake 2>/dev/null | sed -n 's/^.*SHA256: //p'; }
newkey a; newkey b
# A second entry, so the script must ask for the right one.
printf '%s\n' "$PW" | "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$T/a.jks" -alias aother -keyalg RSA -keysize 2048 -dname CN=other >/dev/null 2>&1
[ -s "$T/a.jks" ] && [ -s "$T/b.jks" ] && [ "$(print a)" != "$(print b)" ] || { echo "FAIL cannot make throwaway keys"; exit 1; }

# copy NAME: the tracked and untracked-unignored files as a fresh repo with key a's fingerprint.
copy() {
  c="$T/$1"; mkdir "$c"
  (cd "$D" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | (cd "$c" && tar xf -)
  cp "$D/local.properties" "$c/"
  print a > "$c/release-cert.sha256"
  [ "$2" = real ] || fakes
  save
}
fakes() {
  printf '#!/bin/bash\nexit 0\n' > "$c/check"
  # Gradle's outputs from the real build, put where a build would leave them.
  printf '#!/bin/bash\n[ ! -e build-hook.sh ] || . ./build-hook.sh\nmkdir -p app/build && cp -R "%s/outputs" app/build/\n' "$T" > "$c/gradlew"
}
save() { (cd "$c" && { [ -d .git ] || git init -q; } && git add -A && git -c user.name=t -c user.email=t@t commit -qm x) || bad "fixture commit"; }

# go [VAR=VALUE...]: runs the copy's release with the password on stdin; sets out and code.
go() { out=$(cd / && printf '%s\n' "${pw-$PW}" | env RELEASE_TEST=1 RELEASE_KEY="$T/a.jks" RELEASE_OUT="$c.out" "$@" "$c/release" 2>&1); code=$?; }
# expect NAME EXIT TEXT: and that nothing was left in the output folder.
expect() {
  [ "$code" = "$2" ] || { bad "$1: exit $code, want $2"; printf '%s\n' "$out" | tail -5; return; }
  printf '%s' "$out" | grep -qF -- "$3" || { bad "$1: output lacks '$3'"; printf '%s\n' "$out" | tail -5; return; }
  printf '%s' "$out" | grep -qF -- "$PW" && { bad "$1: the password was printed"; return; }
  [ -z "$(/bin/ls -A "$c.out" 2>/dev/null)" ] || { bad "$1: left $(/bin/ls -A "$c.out")"; rm -rf "$c.out"; return; }
  ok "$1"
}

# --- one real build, end to end
copy real real; go
version=$(sed -n 's/^ *versionName = "\(.*\)"$/\1/p' "$D/app/build.gradle.kts")-$(sed -n 's/^ *versionCode = //p' "$D/app/build.gradle.kts")
r="$c.out/$version"
vcode=${version##*-}
[ "$code" = 0 ] || { bad "real release: exit $code"; printf '%s\n' "$out" | tail -20; exit 1; }
[ "$(/bin/ls -A "$r" | tr '\n' ' ')" = "commit mapping.txt snake-$version.aab snake-$version.apk " ] && ok "a release holds exactly its four files" || bad "release holds: $(/bin/ls -A "$r")"
[ "$(/bin/ls -A "$c.out")" = "$version" ] && ok "no work folder left" || bad "left: $(/bin/ls -A "$c.out")"
[ "$(cat "$r/commit")" = "$(git -C "$c" rev-parse HEAD)" ] && ok "records the commit" || bad "commit"
grep -q 'dev.chavan.snake.Game' "$r/mapping.txt" && ok "keeps the mapping" || bad "mapping"
"$BT/apksigner" verify --print-certs "$r/snake-$version.apk" 2>/dev/null | grep -qi "SHA-256 digest: $(print a | tr -d :)" && ok "the APK verifies with key a" || bad "apk certificate"
"$JAVA_HOME/bin/keytool" -printcert -jarfile "$r/snake-$version.aab" 2>/dev/null | grep -q "$(print a)" && ok "the bundle carries key a" || bad "bundle certificate"
"$BT/apksigner" verify -v "$r/snake-$version.apk" 2>/dev/null | grep -q "v3 scheme.*: true" && ok "the APK has a v3 signature" || bad "v3"
"$BT/zipalign" -c -P 16 4 "$r/snake-$version.apk" >/dev/null && ok "the APK is aligned" || bad "alignment"
printf '%s' "$out" | grep -qF -- "$PW" && bad "the password was printed" || ok "the password is not printed"
grep -rqF --exclude=test_release.sh -- "$PW" "$r" "$c" 2>/dev/null && bad "the password was written to a file" || ok "the password is in no file"
go; [ "$code" = 2 ] && printf '%s' "$out" | grep -q "exists" && [ -s "$r/commit" ] && ok "an existing version is refused and kept" || bad "existing version: exit $code"
mkdir -p "$T/outputs/apk/release" "$T/outputs/bundle/release" "$T/outputs/mapping/release"
# The same build again, unsigned, for the fakes: the release built in a folder that is gone now.
(cd "$c" && ./gradlew :app:assembleRelease :app:bundleRelease -q --console=plain </dev/null >/dev/null 2>&1) && cp -R "$c/app/build/outputs/." "$T/outputs/" || bad "fixture build"
[ "$(unzip -p "$r/snake-$version.apk" classes.dex | wc -c)" -gt 1000 ] || bad "no code in the APK"
sum() { unzip -p "$1" "$2" | shasum | cut -c1-40; }
[ "$(sum "$r/snake-$version.apk" classes.dex)" = "$(sum "$T/outputs/apk/release/app-release-unsigned.apk" classes.dex)" ] && ok "the signed APK holds this build's code" || bad "another build's code"

# --- cannot start: exit 2, nothing left
copy start
go RELEASE_KEY="$T/none.jks";          expect "no key" 2 "no key at"
go RELEASE_OUT=build/release;          expect "a test may not write to the real place" 2 "absolute RELEASE_OUT"
go RELEASE_BT="$T/nowhere";            expect "no build tools" 2 "missing"
go RELEASE_JDK="$T/nowhere";           expect "no JDK" 2 "missing"
for f in jarsigner keytool; do mkdir "$T/no$f"; ln -s "$JAVA_HOME"/bin/* "$T/no$f/"; rm "$T/no$f/$f"; go RELEASE_JDK="$T/no$f"; expect "no $f" 2 "missing $T/no$f/$f"; done
for f in apksigner aapt2; do mkdir "$T/no$f"; ln -s "$BT"/* "$T/no$f/"; rm "$T/no$f/$f"; go RELEASE_BT="$T/no$f"; expect "no $f" 2 "missing $T/no$f/$f"; done
for f in x.jks x.keystore x.p12 keystore.properties; do git -C "$c" check-ignore -q "$f" && ok "git ignores $f" || bad "git would take $f"; done
echo x > "$c/new.txt"; go;             expect "an untracked file" 2 "uncommitted changes"; rm "$c/new.txt"
echo >> "$c/README.md"; go;            expect "a changed file" 2 "uncommitted changes"; git -C "$c" checkout -q README.md
mv "$c/.git" "$T/git"; go;             expect "not a repository" 2 "not a git repository"; mv "$T/git" "$c/.git"
echo short > "$c/release-cert.sha256"; save; go; expect "a bad fingerprint file" 2 "not one SHA-256"
{ print a; print b; } > "$c/release-cert.sha256"; save; go; expect "two fingerprints" 2 "not one SHA-256"
echo "$(print a)0" > "$c/release-cert.sha256"; save; go; expect "a fingerprint one digit long" 2 "not one SHA-256"
rm "$c/release-cert.sha256"; save; go; expect "no fingerprint file" 2 "no release-cert"
copy more
chmod 640 "$T/a.jks"; go;              expect "a key others can read" 2 "chmod 600"; chmod 600 "$T/a.jks"
go RELEASE_OUT="$c/build";             expect "a test may not write into the repo" 2 "may not write"
go RELEASE_OUT="$T/./more/out";        expect "nor by a roundabout path" 2 "may not write"
mkdir -p "$T/h2"; go HOME="$(cd "$T/h2" && pwd -P)" RELEASE_OUT="$T/h2/snake-releases"; expect "nor into the real place" 2 "may not write"
mkdir "$c.d"; ln -s "$c.d" "$c.out"; go; expect "nor be a link itself" 2 "a link"; rm "$c.out"
ln -s "$c" "$T/link"; go RELEASE_OUT="$T/link/out"; expect "nor by a link" 2 "may not write"
go RELEASE_OUT="$T/no/where";          expect "nor make its parents" 2 "no folder to hold"
: > "$c.out"; go; [ "$code" = 2 ] && printf '%s' "$out" | grep -q "cannot make" && ok "an output folder that is a file" || bad "file: $code"; rm "$c.out"
mkdir "$c.out"; chmod 500 "$c.out"; go; chmod 700 "$c.out"; expect "an output folder that cannot be written" 2 "cannot make"
out=$("$c/release" now 2>&1); code=$?; expect "an argument" 2 "takes no arguments"
out=$(GIT_DIR=/x "$c/release" --clean 2>&1); code=$?; expect "the inner argument by hand" 2 "takes no arguments"
mv "$c/local.properties" "$T/lp"; go;  expect "no local.properties" 2 "no local.properties"; mv "$T/lp" "$c/local.properties"
sed 's/^        versionCode = [0-9]*$/&\
&/' "$c/app/build.gradle.kts" > "$T/k" && cp "$T/k" "$c/app/build.gradle.kts"; save; go; expect "two version codes" 2 "cannot read one version"
for v in 's/versionName = ".*"/versionName = "1.1-beta"/' '/versionCode = /d'; do copy "v$RANDOM$RANDOM"; sed "$v" "$c/app/build.gradle.kts" > "$T/k" && cp "$T/k" "$c/app/build.gradle.kts"; save; go; expect "unreadable version: $v" 2 "cannot read one version"; done
copy lock; mkdir -p "$c.out/.work"; go
[ "$code" = 2 ] && printf '%s' "$out" | grep -q "another release" && [ -d "$c.out/.work" ] && ok "a second release at once is refused, and leaves the first's folder" || bad "lock: exit $code"
rmdir "$c.out/.work"; mkdir "$c.out/0.9-$vcode" "$c.out/8.8-1$vcode"; go
[ "$code" = 2 ] && printf '%s' "$out" | grep -q "0.9-$vcode exists: raise versionCode" && ok "a used versionCode under another name is refused" || bad "versionCode: exit $code"

# Without RELEASE_TEST every override is ignored, and nothing inherited reaches the tools: a whole
# release into a pretend home, with a stray variable of each kind set against it.
copy stray; echo "touch '$T/evil-ran'" > "$T/evil"; H="$T/home"
for f in check gradlew; do { head -1 "$c/$f"; echo "env | sed 's/=.*//' >> '$T/names'; pwd -P >> '$T/dirs'; cat >> '$T/stdin'"; tail -n +2 "$c/$f"; } > "$T/k" && cp "$T/k" "$c/$f"; done; save
 mkdir -p "$H/Library" "$H/.android-keys"; ln -s "$HOME/Library/Android" "$H/Library/Android"; cp "$T/a.jks" "$H/.android-keys/snake.jks"
out=$(cd / && printf '%s\n' "$PW" | env HOME="$H" RELEASE_KEY="$T/b.jks" RELEASE_OUT="$T/elsewhere" RELEASE_JDK=/nowhere RELEASE_BT=/nowhere RELEASE_LIMIT=0 \
  GIT_DIR=/nowhere CHECK_TEST=1 CHECK_PATH=/nowhere SHELLOPTS=xtrace BASH_ENV="$T/evil" CDPATH=/tmp pw=x JAVA_TOOL_OPTIONS=-Dstray=1 "$c/release" 2>&1); code=$?
[ "$code" = 0 ] && [ -s "$H/snake-releases/$version/commit" ] && [ ! -e "$T/elsewhere" ] && ok "stray variables change nothing" || { bad "stray variables: exit $code"; printf '%s\n' "$out" | tail -5; }
printf '%s' "$out" | grep -qF -- "$PW" && bad "an inherited trace printed the password" || ok "an inherited trace prints nothing"
[ ! -e "$T/evil-ran" ] && ok "no inherited start-up file runs" || bad "BASH_ENV ran"
left=$(sort -u "$T/names" | grep -vxE 'HOME|TERM|TMPDIR|JAVA_HOME|PATH|PWD|OLDPWD|SHLVL|_' | tr '\n' ' ')
[ -z "$left" ] && grep -q HOME "$T/names" && ok "check and Gradle see only the script's own variables" || bad "also saw: $left"
[ "$(sort -u "$T/dirs" | wc -l | tr -d ' ')" = 1 ] && [ "$(wc -l < "$T/dirs" | tr -d ' ')" = 2 ] && [ "$(head -1 "$T/dirs")" != "$(cd "$c" && pwd -P)" ] && ok "check and Gradle both run in the build copy" || bad "dirs: $(cat "$T/dirs")"
[ -e "$T/stdin" ] && [ ! -s "$T/stdin" ] && ok "neither can read the password" || bad "stdin reached check or Gradle"
printf '%s' "$out" | grep -q "TEST RELEASE" && bad "a real run called itself a test" || ok "a real run does not call itself a test"

# What is recorded is what was built: an edit made meanwhile and an ignored source both stay out.
copy built; mkdir -p "$c/app/src/main/java/build"; echo x > "$c/app/src/main/java/build/X.kt"
git -C "$c" check-ignore -q app/src/main/java/build/X.kt || bad "fixture: X.kt is not ignored"
printf 'pwd > "%s/where"; find . > "%s/seen"; cd "%s" && echo edit >> README.md && git add -A && git -c user.name=t -c user.email=t@t commit -qm late; cd - >/dev/null\n' "$T" "$T" "$c" > "$c/build-hook.sh"; save; was=$(git -C "$c" rev-parse HEAD); go
[ "$(git -C "$c" rev-parse HEAD)" != "$was" ] || bad "fixture: no commit during the build"
[ "$code" = 0 ] && ! grep -q "build/X.kt" "$T/seen" && grep -q "Game.kt" "$T/seen" && ok "an ignored source is not built" || bad "ignored source: exit $code"
[ "$(cat "$c.out/$version/commit")" = "$was" ] && ok "an edit or commit during the build cannot get in" || bad "built in the live tree"
[ ! -e "$(cat "$T/where")" ] && ok "the build copy is removed" || bad "the build copy was left"

# A fingerprint that is there but not in the commit does not count.
copy uncommitted; git -C "$c" rm -q --cached release-cert.sha256; echo release-cert.sha256 >> "$c/.git/info/exclude"; save; go; expect "a fingerprint not committed" 2 "no release-cert"
# Accented letters, as typed in a UTF-8 terminal.
copy accents; printf 'pässwörd1\npässwörd1\n' | LC_ALL=en_US.UTF-8 "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$T/u.jks" -storetype PKCS12 -alias snake -keyalg RSA -keysize 2048 -dname CN=u >/dev/null 2>&1; chmod 600 "$T/u.jks"
printf 'pässwörd1\n' | LC_ALL=en_US.UTF-8 "$JAVA_HOME/bin/keytool" -list -v -keystore "$T/u.jks" -alias snake 2>/dev/null | sed -n 's/^.*SHA256: //p' > "$c/release-cert.sha256"; save
pw='pässwörd1'; go RELEASE_KEY="$T/u.jks"; unset pw; [ "$code" = 0 ] && ok "a password with accents" || { bad "accents: exit $code"; printf '%s\n' "$out" | tail -3; }
# The end of one release must not delete the next one's folder: a full pipe holds the first at its
# last line, after the rename.
copy ending; mkfifo "$T/full"; exec 8<>"$T/full"
/usr/bin/perl -e 'use Fcntl; fcntl(STDOUT,F_SETFL,O_NONBLOCK); 1 while syswrite(STDOUT,"x"x512); 1 while syswrite(STDOUT,"x"); fcntl(STDOUT,F_SETFL,0)' >&8
(printf '%s\n' "$PW" | env RELEASE_TEST=1 RELEASE_KEY="$T/a.jks" RELEASE_OUT="$c.out" "$c/release" 2>/dev/null >&8) & p=$!
n=0; until [ -e "$c.out/$version" ] || [ $n = 300 ]; do sleep 0.1; n=$((n+1)); done
sleep 0.5; kill -0 $p 2>/dev/null || bad "fixture: the release did not wait at its last line"
mkdir "$c.out/.work" && : > "$c.out/.work/next"; cat <&8 >/dev/null & q=$!
wait $p; code=$?; kill $q; wait $q 2>/dev/null; exec 8>&-; [ "$code" = 0 ] && [ -e "$c.out/.work/next" ] && ok "one release's end leaves the next one's folder" || bad "ending: exit $code"

# --- fails on the way: exit 1, nothing left
copy way
go;                                    [ "$code" = 0 ] && cmp -s "$c.out/$version/mapping.txt" "$T/outputs/mapping/release/mapping.txt" && ok "the fakes make a release, with their own mapping (so the failures below mean something)" || { bad "fakes: exit $code"; printf '%s\n' "$out" | tail -5; }
rm -rf "$c.out"
pw=wrong; go; unset pw;                expect "wrong password" 1 "signing the APK failed"
out=$(env RELEASE_TEST=1 RELEASE_KEY="$T/a.jks" RELEASE_OUT="$c.out" "$c/release" </dev/null 2>&1); code=$?
expect "no password" 1 "no password given"
go RELEASE_KEY="$T/b.jks";             expect "right password, other key" 1 "the APK is signed by another key"
pw=; go; unset pw;                     expect "just Return" 1 "no password given"
# Interrupted at the prompt. The fifo stays open, so only the signal can end it.
mkfifo "$T/wait"; env RELEASE_TEST=1 RELEASE_KEY="$T/a.jks" RELEASE_OUT="$c.out" "$c/release" <"$T/wait" >"$T/int" 2>&1 & p=$!
exec 9>"$T/wait"; n=0; until grep -q "Key password" "$T/int" || [ $n = 300 ]; do sleep 0.1; n=$((n+1)); done
[ $n -lt 300 ] || bad "the prompt did not come within 30 s"
kill -TERM $p; n=0; while kill -0 $p 2>/dev/null && [ $n -lt 100 ]; do sleep 0.1; n=$((n+1)); done
kill -0 $p 2>/dev/null && { bad "still waiting 10 s after TERM"; kill -KILL $p; }
exec 9>&-; wait $p; code=$?; out=$(cat "$T/int"); expect "interrupted at the prompt" 1 "release: interrupted"; rm -rf "$c.out"
# Ctrl-C on a real terminal: it must come back with echo on. Echo off first, or it proves nothing.
cat > "$T/prompt" <<'E'
set timeout 60
spawn -noecho env RELEASE_TEST=1 RELEASE_KEY=$env(K) RELEASE_OUT=$env(O) /bin/bash -c {"$R"; echo exit=$?; stty -a | grep -oE -- '-?echo '}
expect {Key password: } {} timeout {exit 9}
for {set n 0} {$n < 100} {incr n} { if {[string match {* -echo *} [exec stty -a < $spawn_out(slave,name)]]} break; after 50 }
if {$n == 100} {puts ECHO-NEVER-OFF}
send "\003"
expect eof
E
out=$(K="$T/a.jks" O="$c.out" R="$c/release" /usr/bin/expect "$T/prompt" 2>&1); code=$?
printf '%s' "$out" | grep -q "exit=1" && printf '%s' "$out" | grep -qE '(^|[^-])echo ' && ! printf '%s' "$out" | grep -qE -- '-echo |NEVER-OFF' && [ -z "$(/bin/ls -A "$c.out")" ] && ok "Ctrl-C leaves nothing, and echo on" || { bad "Ctrl-C: $code"; printf '%s\n' "$out"; }
# Typed: it works, and is not shown.
cat > "$T/typed" <<'E'
set timeout 60
spawn -noecho env RELEASE_TEST=1 RELEASE_KEY=$env(K) RELEASE_OUT=$env(O) $env(R)
expect {Key password: } {} timeout {exit 9}
for {set n 0} {$n < 100} {incr n} { if {[string match {* -echo *} [exec stty -a < $spawn_out(slave,name)]]} break; after 50 }
send -- "$env(P)\r"
expect eof
exit [lindex [wait] 3]
E
out=$(K="$T/a.jks" O="$c.out" R="$c/release" P="$PW" /usr/bin/expect "$T/typed" 2>&1); code=$?; rm -rf "$c.out"
[ "$code" = 0 ] && ! printf '%s' "$out" | grep -qF -- "$PW" && ok "a typed password works and is not shown" || { bad "typed: exit $code"; printf '%s\n' "$out" | tail -3; }
printf '#!/bin/bash\nexit 1\n' > "$c/check"; save; go; expect "a red check" 1 "./check is not green"
printf '#!/bin/bash\nexit 0\n' > "$c/check"; printf '#!/bin/bash\nexit 1\n' > "$c/gradlew"; save; go; expect "a failed build" 1 "the build failed"
printf '#!/bin/bash\nexec sleep 30\n' > "$c/gradlew"; save; go RELEASE_LIMIT=5; expect "a hung build" 1 "no answer in 5s"
printf '#!/bin/bash\npwd > "%s/cw"; exec sleep 30\n' "$T" > "$c/gradlew"; save
cat > "$T/ctrlc" <<'E'
set timeout 60
spawn -noecho env RELEASE_TEST=1 RELEASE_KEY=$env(K) RELEASE_OUT=$env(O) $env(R)
for {set n 0} {$n < 300 && ![file exists $env(W)]} {incr n} { after 100 }
after 300
send "\003"
expect eof
exit [lindex [wait] 3]
E
out=$(K="$T/a.jks" O="$c.out" R="$c/release" W="$T/cw" /usr/bin/expect "$T/ctrlc" 2>&1); code=$?; expect "Ctrl-C during the build" 1 "interrupted"
[ -s "$T/cw" ] && [ ! -e "$(cat "$T/cw")" ] && ok "and the build copy is removed" || bad "the build copy was left"
printf '#!/bin/bash\nexit 0\n' > "$c/gradlew"; save; go; expect "a build that made nothing" 1 "the build left no"
for f in apk/release/app-release-unsigned.apk bundle/release/app-release.aab mapping/release/mapping.txt; do
  fakes; echo "rm app/build/outputs/$f" >> "$c/gradlew"; save; go; expect "a build without $f" 1 "the build left no app/build/outputs/$f"
  fakes; echo ": > app/build/outputs/$f" >> "$c/gradlew"; save; go; expect "a build with an empty $f" 1 "the build left no app/build/outputs/$f"
done
fakes; echo 'echo "$*" > "'"$T"'/gradle-args"' >> "$c/gradlew"; save; go; rm -rf "$c.out"
[ "$(cat "$T/gradle-args")" = ":app:clean :app:assembleRelease :app:bundleRelease --console=plain -q" ] && ok "Gradle is asked for a clean release build" || bad "gradle arguments"

# --- tools that go wrong. tool DIR REALDIR NAME BODY: a folder of the real tools with one replaced.
tool() { mkdir -p "$T/$1"; for f in "$2"/*; do ln -sf "$f" "$T/$1/"; done; rm -f "$T/$1/$3"; printf '#!/bin/bash\nreal="%s/%s"\n%s\n' "$2" "$3" "$4" > "$T/$1/$3"; chmod +x "$T/$1/$3"; }
copy tools
tool unsigned "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; cp "$4" "$4.x" 2>/dev/null; cp "'"$T"'/outputs/bundle/release/app-release.aab" "$4"'
go RELEASE_JDK="$T/unsigned";          expect "an unsigned bundle" 1 "could not be checked (exit 0)"
tool added "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; "$real" "$@" || exit; cd "'"$T"'" && mkdir -p base/dex && echo x > base/dex/classes2.dex && zip -q "$4" base/dex/classes2.dex'
go RELEASE_JDK="$T/added";             expect "an entry added after signing" 1 "the bundle has unsigned entries"
tool replaced "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; "$real" "$@" || exit; cd "'"$T"'" && mkdir -p base/dex && echo y > base/dex/classes.dex && zip -q "$4" base/dex/classes.dex'
go RELEASE_JDK="$T/replaced";          expect "an entry replaced after signing" 1 "the bundle's signature does not verify"
tool otherkey "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; exec "$real" -keystore "'"$T"'/b.jks" "${@:3}"'
go RELEASE_JDK="$T/otherkey";          expect "a bundle signed by another key" 1 "the bundle is signed by another key"
tool both "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; IFS= read -r p; printf "%s\n" "$p" | "$real" "$@" || exit; printf "%s\n" "$p" | "$real" -keystore "'"$T"'/b.jks" -sigfile OTHER "$4" snake'
go RELEASE_JDK="$T/both";              expect "a bundle signed by both keys" 1 "the bundle is signed by another key"
tool empty "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; : > "$4"'
go RELEASE_JDK="$T/empty";             expect "an empty bundle" 1 "a signed file is empty"
tool hung "$JAVA_HOME/bin" jarsigner 'if [ "$1 $2" = "-verify -strict" ]; then exec sleep 30; fi; exec "$real" "$@"'
go RELEASE_JDK="$T/hung" RELEASE_LIMIT=8; expect "a hung bundle check is not a pass" 1 "could not be checked (exit 142)"
tool broken "$JAVA_HOME/bin" jarsigner 'if [ "$1 $2" = "-verify -strict" ]; then exit 1; fi; exec "$real" "$@"'
go RELEASE_JDK="$T/broken";            expect "a bundle check that cannot run is not a pass" 1 "could not be checked (exit 1)"
tool rawapk "$BT" apksigner 'if [ "$1" = verify ]; then exec "$real" "$@"; fi; while [ "$1" != --out ]; do shift; done; cp "$3" "$2"'
go RELEASE_BT="$T/rawapk";             expect "an unsigned APK" 1 "the APK's signature does not verify"
badging() { tool "$1" "$BT" aapt2 "\"\$real\" \"\$@\" | sed $2"; go RELEASE_BT="$T/$1"; }
badging noicon "\"s/icon='[^']*'/icon=''/\"";           expect "an APK with no icon" 1 "the APK has no icon"
badging otherid "\"s/name='dev.chavan.snake'/name='x'/\"";  expect "an APK of another app" 1 "another name or version"
badging othername "\"s/versionName='[^']*'/versionName='9.9'/\""; expect "an APK of another version name" 1 "another name or version"
badging oldcode "\"s/versionCode='[0-9]*'/versionCode='0'/\""; expect "an APK of another version" 1 "another name or version"
badging debug "\"\\\$a\\\\
application-debuggable\"";                               expect "a debuggable APK" 1 "debuggable"

tool noisy "$JAVA_HOME/bin" jarsigner 'if [ "$1" = -verify ]; then exec "$real" "$@"; fi; echo boom; exit 1'
go RELEASE_JDK="$T/noisy";             expect "a bundle that will not sign says why" 1 "boom"
tool nest "$JAVA_HOME/bin" jarsigner 'mkdir -p "'"$c.out/$version"'"; exec "$real" "$@"'
go RELEASE_JDK="$T/nest"; [ "$code" = 1 ] && [ "$(/bin/ls -A "$c.out")" = "$version" ] && [ -z "$(/bin/ls -A "$c.out/$version")" ] && ok "a folder that appears meanwhile is left alone" || bad "nest: exit $code"; rm -rf "$c.out"
# Every tool has a time limit. hang NAME TOOL WHEN MESSAGE
hang() {
  local dir=$JAVA_HOME/bin var=RELEASE_JDK; case "$2" in apksigner|aapt2) dir=$BT; var=RELEASE_BT ;; esac
  tool "$1" "$dir" "$2" "case \"\$1 \$2\" in $3) exec sleep 3761 ;; esac; exec \"\$real\" \"\$@\""
  go "$var=$T/$1" RELEASE_LIMIT=8; expect "a hung $1" 1 "$4"
}
hang apksign apksigner '"sign "*' "no answer in 8s";      hang apkverify apksigner '"verify "*' "APK's signature does not verify"
hang aabsign jarsigner '"-keystore "*' "no answer in 8s"; hang aabverify jarsigner '"-verify /"*' "bundle's signature does not verify"
hang badge aapt2 '"dump "*' "cannot read the APK";        hang cert keytool '"-printcert "*' "cannot read the bundle"
# Another version throughout, so a version bump cannot break the script or these tests.
copy bump; sed 's/versionCode = [0-9]*/versionCode = 7/; s/versionName = "[^"]*"/versionName = "2.5"/' "$c/app/build.gradle.kts" > "$T/k" && cp "$T/k" "$c/app/build.gradle.kts"; save
tool v7 "$BT" aapt2 "\"\$real\" \"\$@\" | sed \"s/versionCode='[0-9]*' versionName='[^']*'/versionCode='7' versionName='2.5'/\""
go RELEASE_BT="$T/v7"; [ "$code" = 0 ] && [ -s "$c.out/2.5-7/snake-2.5-7.apk" ] && ok "the next version releases too" || { bad "bump: exit $code"; printf '%s\n' "$out" | tail -3; }
copy argv

# --- the password is in no argument list. Every signing call is recorded; a deliberate leak must show.
tool rec1 "$JAVA_HOME/bin" keytool 'printf "%s\n" "$*" >> "'"$T"'/args"; env >> "'"$T"'/args"; exec "$real" "$@"'
printf '#!/bin/bash\nreal="%s/jarsigner"\nprintf "%%s\\n" "$*" >> "%s/args"; env >> "%s/args"; exec "$real" "$@"\n' "$JAVA_HOME/bin" "$T" "$T" > "$T/j"; rm "$T/rec1/jarsigner"; cp "$T/j" "$T/rec1/jarsigner"; chmod +x "$T/rec1/jarsigner"
tool rec2 "$BT" apksigner 'printf "%s\n" "$*" >> "'"$T"'/args"; env >> "'"$T"'/args"; exec "$real" "$@"'
export pw="$PW"; out=$(cd / && printf '%s\n' "$PW" | env RELEASE_TEST=1 RELEASE_KEY="$T/a.jks" RELEASE_OUT="$c.out" RELEASE_JDK="$T/rec1" RELEASE_BT="$T/rec2" "$c/release" 2>&1); code=$?; unset pw; rm -rf "$c.out"
[ "$code" = 0 ] && grep -q -- -signedjar "$T/args" && grep -q -- --ks-pass "$T/args" && grep -q "^HOME=" "$T/args" && ! grep -qF -- "$PW" "$T/args" && ok "the password is in no argument or environment" || bad "arguments: exit $code"
sed 's/--ks-pass stdin/--ks-pass "pass:$pw"/' "$c/release" > "$T/leaky" && cp "$T/leaky" "$c/release" && save; : > "$T/args"
go RELEASE_JDK="$T/rec1" RELEASE_BT="$T/rec2"; rm -rf "$c.out"; [ "$code" = 0 ] && grep -qF -- "$PW" "$T/args" && ok "control: a leak would be caught" || bad "control: the leak was not seen"

git -C "$c" checkout -q HEAD~1 -- release; sed 's/-keystore "$key"/-keystore "$key" -storepass "$pw"/' "$c/release" > "$T/leaky" && cp "$T/leaky" "$c/release" && save; : > "$T/args"
go RELEASE_JDK="$T/rec1" RELEASE_BT="$T/rec2"; rm -rf "$c.out"; [ "$code" = 0 ] && grep -qF -- "$PW" "$T/args" && ok "control: a leak to jarsigner would be caught" || bad "control: the jarsigner leak was not seen"
# The shell's own printf puts nothing in the process list; another printf would.
[ "$(grep -v '^ *#' "$D/release" | grep -c '\$pw')" = "$(grep -cE '^printf .%s.n. "\$pw" \| lim |\[ -n "\$pw" \]' "$D/release")" ] && ok "the password is only ever piped by the shell itself" || bad "another use of \$pw"

[ $fail = 0 ] && echo "all passed"
exit $fail
