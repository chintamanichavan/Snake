# Snake

Classic Snake for Android in Kotlin: a plain `View` on a canvas, no UI libraries. Public on
GitHub. Rules and layout (`Game.kt`, `Board.kt`) have no Android code and are unit tested.

## Check
`./check` runs the JVM unit tests and the Stop hook's own tests. About 3 s warm. Exit 0 green,
1 a test failed (JUnit failure, Kotlin compile error, or a suite that crashed: "died from
signal N"), 2 could not run (no JDK or SDK, or a suite past its time limit).
Commits run it through the pre-commit hook. `tests/test_check.sh` tests it (~70 s).
Not covered: UI tests, `./gradlew connectedDebugAndroidTest`, which need the emulator running:
`~/Library/Android/sdk/emulator/emulator -avd Snake_Pixel`.

## Release
`./release` (README: Release) signs with `~/.android-keys/snake.jks`. Claude never makes, reads or
uses the real key or its password; the guard blocks that folder. `tests/test_release.sh` uses
throwaway keys, about 2 minutes, not part of `./check`. A rule change that alters replays needs
`GHOST_VERSION` raised (`Ghost.kt`).

## Hooks
`.claude/settings.json` adds a Stop hook: a turn cannot end while the unit tests fail
(`.claude/hooks/stop-tests.sh`, tested by `test_stop_tests.sh`; `--gradle` for real runs).

## Gotchas
- JDK: Android Studio's bundled one. `./check` and the Stop hook set `JAVA_HOME` themselves; in a
  shell, `export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"`.
- `local.properties` (git-ignored) names the SDK; without it Gradle cannot build.
- The emulator needs keyboard and two-finger swipes turned on in its `config.ini` (README).
- Design notes go in `docs/design/`.
- IconTest's themed-icon check is skipped below Android 13; nothing has run on API 30-32.
