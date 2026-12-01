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
- **`./release`:** bash 3.2, no arguments, any folder. Sets its own JDK and PATH like `./check`;
  build-tools pinned to 36.0.0.
  1. Exit 2 if key, fingerprint, JDK or SDK is missing, `git status` fails or is not empty
     (untracked files count), or this version's folder already exists.
  2. Runs `./check`, then builds.
  3. Reads the password (`IFS= read -rs`; echo restored on Ctrl-C; not exported; unset after use;
     the prompt has no time limit, every command does) and feeds it by `printf` to each tool.
  4. `apksigner` signs the APK, `jarsigner` the bundle, in a temporary folder.
  5. APK: `apksigner verify`, fingerprint, icon present (`aapt2`). Bundle: `jarsigner -verify`
     exits 0, strict bit 16 clear, fingerprint. Both non-empty.
  6. Adds R8's `mapping.txt` and the commit, then one rename to
     `build/release/<versionName>-<versionCode>/`. Any failure exits 1 and leaves no folder.
- **Test override** for key, fingerprint and output folder only when `RELEASE_TEST=1`, and never
  into `build/release/`.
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
