# Snake

Classic Snake for Android. Kotlin, a plain `View` drawn on a canvas, no UI libraries.

- `Game.kt`: the rules (moves, turns, food, walls, winning). No Android code.
- `Board.kt`: board size on screen and swipe reading. No Android code.
- `SnakeView.kt`: drawing, touch, tick clock. `MainActivity.kt`: window insets, best score.

Swipe to start and steer. Tap to pause. Tap after a crash to play again.

## Ghost race and Daily challenge

- **Ghost:** your best game replays as a faint snake beside you, step for step, with its score in
  the middle of the score bar. Games are stored as plain text in the app's `files/ghosts` folder.
- **Daily:** pick "Daily" on the start screen. Everyone gets the same 16 x 24 board that day (UTC):
  the same start and the same k-th apple whenever its square is free. Unlimited tries.

How it works and why: `docs/design/2026-10-28-ghost-and-daily.md`.

## Build and test

Uses Android Studio's bundled JDK:

    export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
    ./gradlew testDebugUnitTest              # rules and layout, on the Mac
    ./gradlew connectedDebugAndroidTest      # UI tests, needs a running emulator
    ./gradlew installDebug                   # put it on the emulator

Start the emulator with `~/Library/Android/sdk/emulator/emulator -avd Snake_Pixel`,
or open this folder in Android Studio and press Run.

## Playing on the emulator

Swipe with two fingers on the trackpad, click and drag, or use the arrow keys (space pauses).

An emulator made from the terminal with `avdmanager` has no keyboard and drops sideways
trackpad swipes. Turn both on in `~/.android/avd/Snake_Pixel.avd/config.ini`, then restart it:

    hw.keyboard=yes
    hw.touchpad0=yes

Checked with `adb shell getevent -lt`: before these settings, left and right two-finger swipes
sent no input at all and arrow keys never arrived.

## Claude Code hook

`.claude/settings.json` registers a Stop hook: when Claude Code runs in this folder,
it cannot finish a turn while `testDebugUnitTest` fails or the code does not compile.
Other problems (no JDK, no Android SDK) are shown as an error, never blocked on.
Tests for the hook: `.claude/hooks/test_stop_tests.sh` (add `--gradle` for real runs).

## Release

`./release` makes a signed APK (to install directly) and app bundle (for Google Play) in
`~/snake-releases/<version>/`, with R8's `mapping.txt` (needed to read crash reports) and the
commit it was built from. It builds from that commit, not the working folder, checks both files
against the committed fingerprint, and leaves no release folder if anything fails. Tests:
`tests/test_release.sh` (about 2 minutes, run by hand).

**Once: make the key.** In your own terminal (Claude never handles it), from this folder. Choose a
long password; `keytool` asks for it. macOS has no Java of its own, so use Android Studio's.

    cd ~/Desktop/Computer_Science/Snake
    k="/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool"
    mkdir -m 700 ~/.android-keys
    "$k" -genkeypair -keystore ~/.android-keys/snake.jks -storetype PKCS12 -alias snake \
      -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Snake"
    chmod 600 ~/.android-keys/snake.jks
    "$k" -list -v -keystore ~/.android-keys/snake.jks -alias snake | sed -n 's/^.*SHA256: //p' > release-cert.sha256
    cat release-cert.sha256

The last line must show one line of 32 pairs like `AB:12:...`. If it is empty (a mistyped password),
run the `-list` line again. Commit `release-cert.sha256`: it is public, and it stops a release
signed by any other key.

**Back up the key file and its password, apart.** Lose either and apps installed from your APKs
can never be updated. Anyone with both can publish updates as you.

**Each release:** raise `versionCode` (and `versionName`) in `app/build.gradle.kts`, commit, then
`./release`. It refuses a `versionCode` it has made before.

**Google Play.** When enrolling in Play App Signing, choose to **upload this key** as the app
signing key. If Google makes its own key instead, Play installs and your APKs can never update each
other. (From memory of Play's rules: check them then.) `dev.chavan.snake` cannot change once
published.

**Release over debug:** Android will not install one over the other (different keys). Uninstalling
first removes that install's scores and ghosts (Android backup may bring them back later).
