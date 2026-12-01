# App icon and release signing

## Goal
1. **Icon.** Snake has its own icon on the home screen, including the one-colour themed version.
2. **Release.** One command, `./release`, produces a signed APK (direct install) and a signed app
   bundle (Google Play), and refuses to produce anything it cannot verify.

Done when: the icon test passes on the emulator and the icon has been looked at in the launcher;
`./release` with a throwaway key makes both files and they verify; the signed, minified APK
installs on the emulator, starts, plays a game, and has its ghost after a restart.

## Non-goals
- Publishing: no Play account, store listing, 512 px store image, screenshots or privacy policy.
- Signing in CI. Claude never sees, types or stores the real key's password.
- Automatic version numbers: `versionCode` is edited by hand in `app/build.gradle.kts`.
- Removing the debug log lines (`Snake`, `SnakeInput`): they hold no personal data.
- Changing backup: `allowBackup` stays on, so scores may come back after a reinstall.

## Current state
- `AndroidManifest.xml` has no `android:icon`; there is no `res` folder. minSdk is 30.
- `app/build.gradle.kts`: release is minified by R8 and has no signing config. Measured today:
  `assembleRelease bundleRelease` takes 14 s and gives an 80 KB unsigned APK and an 83 KB bundle.
  The minified build has never been run; every test so far used the debug build.
- The repo is **public**. `.gitignore` does not cover key files.
- `dev.chavan.snake` becomes permanent once published on Play.
- Measured with throwaway keys (build-tools 36.0.0, bundled JDK 25):
  - `apksigner` on the APK: v3 signature, verifies; password from stdin; wrong password exits 2, no
    file. On the bundle without `--min-sdk-version` it exits 1 and leaves an **empty file**.
  - `jarsigner` on the bundle: password from stdin, exit 0; wrong password exits 1, no file.
  - Bundle checks (verify / strict exit, certificates found by `keytool`): unsigned 0/0/0, signed
    0/4/1, entry added after signing 0/20/1, entry replaced 1/1/0. No single check is enough.
  - `git status --porcelain` outside a repository prints nothing and exits 128.
- `MainActivity` logs "loaded ... ghost" even when there is no ghost.

## Options
**Icon.** (a) Adaptive icon as vector XML: foreground, background, monochrome. Plain text, sharp
at any size; minSdk 30 needs no PNGs. (b) PNGs per density, drawn in a tool: binary files, 5+
sizes, and an adaptive icon is still needed. **Pick (a):** an S-shaped snake in the game's greens
with an eye and the apple, on the game's dark background.

**Signing.** (a) Gradle `signingConfig` reading passwords from a git-ignored file. Usual, but keeps
the password in plain text beside a public repo. (b) The same from environment variables: they end
up in shell history or profiles. (c) A script: Gradle builds unsigned, then Android's and Java's
own tools sign with a password typed once and passed on stdin. Nothing stored, Gradle untouched;
Android Studio's Run cannot sign release. **Pick (c).** (a) can be added later with the same key.

**Bundle.** (a) APK only until Play is planned: simplest. (b) APK and bundle. **Pick (b)**: Play
takes only bundles for new apps, and Play is why signing was asked for.

## Choice in detail
- **One identity.** On Play, the user chooses to upload **this key as the app signing key** when
  enrolling. Then direct APKs and Play installs update each other. If Google generates the key
  instead, the two are incompatible, for good. README says so. (Play's rules are from memory: check
  them on enrolment.)
- **Key:** made once by the user, in their own terminal, with `keytool` (PKCS12, RSA 4096, 10,000
  days), at `~/.android-keys/snake.jks` (folder mode 700). `./release` never creates a key.
- **Fingerprint:** the certificate's SHA-256, which is public, is committed in `release-cert.sha256`.
  Both files must match it, so a remade or wrong key is refused. Missing file: exit 2.
- **`./release`:** bash 3.2, no arguments, any folder. Starts again with an empty environment, sets
  its own JDK and PATH; build-tools pinned to 36.0.0.
  1. Exit 2 if the key, JDK, SDK or `local.properties` is missing, others can read the key, `git
     status` fails or is not empty, or another release is running (`.work` is work folder and lock).
  2. Exports the commit with `git archive` to a temporary folder; reads the fingerprint and version
     there; refuses a `versionCode` already released; runs `./check` and builds **there**, so what
     is recorded is what was built.
  3. Reads the password (`IFS= read -rs`, echo restored on Ctrl-C, never exported, unset after use;
     the prompt has no time limit, every other command does) and pipes it to each tool.
  4. `apksigner` signs the APK (v3), `jarsigner` the bundle.
  5. APK: verifies, fingerprint, id, version, icon, not debuggable. Bundle: `jarsigner -verify`
     exits 0, `-strict` exits exactly 4 (measured: a sound bundle with a self-signed key),
     fingerprint.
  6. Adds R8's `mapping.txt` and the commit, then one rename to
     `~/snake-releases/<versionName>-<versionCode>/` (outside the repo, so a clean cannot lose a
     mapping or forget a used version). Any failure exits 1 and leaves no folder.
- **Test overrides** only when `RELEASE_TEST=1`, announced, and never into the repo or
  `~/snake-releases`.
- `.gitignore`: `*.jks`, `*.keystore`, `*.p12`, `keystore.properties`.

## Risks
- **Losing the key or password.** Direct installs can never be updated again. README says to back
  up both; the user owns this.
- **Leaking the key.** Outside the repo and ignored by name; useless without the password. The
  guard and deny rules do **not** cover `~/.android-keys` (decision for the user below).
- **R8 breaks the app only in release.** Covered by playing the signed build on the emulator.
- **Release over debug** needs an uninstall, which clears that install's data. The debug suite
  therefore runs before the smoke test.

## Test plan
- **Icon (emulator, debug build):** it is an `AdaptiveIconDrawable`; the foreground draws, and only
  inside the 66 dp safe circle; its green equals `SnakeView.HEAD` (the constant, not a copy); the
  monochrome layer draws pixels (API 33+).
- **`tests/test_release.sh`** (throwaway keys, on a copy that is a real git repo): good run; missing
  key; missing fingerprint; wrong password; right password but other key; changed, untracked and
  not-a-repo trees; failing check; existing version folder; bundle unsigned, with an entry added,
  with an entry replaced; empty output. Each: exact exit code, the reason, no folder left. The
  password is in no argument list or output: shims record every tool's arguments, and a control
  that leaks on purpose proves the test can fail. Works from any folder.
- **Release smoke (emulator):** uninstall, install signed APK, `pm clear`; play by swipes until
  `saved ghost (N moves)`; force-stop, start; the ghost's score shows in the score bar and no
  `ghost not used` line appears.
- `./check` stays at 3 s; `test_release.sh` builds, so it is run by hand, and CLAUDE.md says so.

## Steps (each tested and committed)
1. Icon and its test.
2. `.gitignore` for keys; `./release` and its tests.
3. Full emulator suite on the debug build, then the release smoke with a throwaway key; fix what R8
   breaks, test first.
4. README and CLAUDE.md.
5. `./check`, then fast-forward `master`.
6. The user makes the real key; its fingerprint is committed; the user runs `./release`.

## Review (design-reviewer, 17 findings; 2, 3, 4, 5 and 7 re-measured or re-read before acting)
- **Acted on:** 1 one identity stated; 2 committed fingerprint; 3 three bundle checks; 4 `jarsigner`
  for the bundle; 5 smoke test that can fail; 7 git exit status; 8 refuse existing version, one
  rename, commit recorded; 9 mapping kept; 10 order; 11 logging and 15 backup stated as non-goals;
  12 guarded override; 13 password handling; 14 pinned tools; 16 icon tests.
- **Left to the user:** 6 guard rules for `~/.android-keys`: it edits the enforcement layer in
  dotfiles, so it is a separate change.
- **Rejected:** 1's simpler option (no bundle), because Play is the reason for signing; 17's running
  the UI tests on the minified build, because it needs keep rules that would make the tested build
  differ from the shipped one.

## Review of step 2 (failure-reviewer 19 findings, test-auditor 17 and 83 mutants)
Both reviewed the first version; the script was then reworked as described above.
- **Acted on (failure review):** 1, 2, 6 build from an export of the commit; 3 exact strict result;
  5 empty environment; 7 releases outside `build/`, guard on `versionCode`; 8 no stdin for Gradle;
  10 an interrupt test that can fail, and Ctrl-C on a real terminal; 11 override tests; 12, 13, 14
  one lock, terminal restored first, a leftover folder is reported; 15, 16, 18, 19.
- **Accepted:** 4 the bundle's contents are not read (it would need bundletool, a new dependency;
  the same build makes both, and the header says so). 9 a killed Gradle client may leave its daemon
  finishing in the deleted copy; `./check`'s own handling of Ctrl-C is unchanged.
- **Not done here:** 17 the Gradle wrapper has no pinned hash: a separate change.
- **Acted on (test audit):** 1 version-independent; 2, 3, 4 (not HUP), 5 to 10, 11 (not file modes),
  12, 13, 15, 16, 17.
- **Rejected:** 14 running the suite under an empty environment: the script now makes its own, and a
  test sets stray variables of each kind against it.

## Second test audit of the reworked script (19 findings, from reading; 9 mutants run afterwards)
- **Acted on:** 1 a finished release's clean-up could delete the next one's folder (bug); 2 tests tied
  to version 1.0-1; 3, 5 to 13 and 17 stronger tests (17 not the temporary folder); 4 `--clean` by
  hand is refused; 16 the hung-build message; 19 the environment comment.
- **Not done:** 14 a lower `versionCode` than the last is accepted (Android and Play refuse it);
  15 and 18 cases that are hard to observe or need a full disk.
- **Mutants:** 8 of 9 caught. The ninth removed a UTF-8 setting; accented passwords work without
  it, so it was removed for good.
