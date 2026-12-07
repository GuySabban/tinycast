# Baseline

Task 1 of `IMPLEMENTATION_ROADMAP.md`: the untouched tree, checked on the owner's Mac on 2026-11-13
before any fork change. Every failure or warning below is **pre-existing**.

Tree: `universal-launcher` at `d9414598` ("Recognize Yandex Telemost meeting links (#1884)"), with
no source changes. Logs are in the ignored `build/` folder (`build/baseline-*.log`).

## Tools

| Tool | Version |
| --- | --- |
| macOS | 27.2 (Darwin 27.2.0), arm64 |
| Xcode | 27.2 (27B52), `xcode-select -p` is the Xcode path |
| Swift | 6.4.2 (swiftlang-6.4.2.1.9) |
| XcodeGen | 2.46.0 (Homebrew) |
| SwiftLint | 0.65.1 (Homebrew) |
| Node | 22.19.0 (nvm) |
| OpenSSL | 4.1.0 (Homebrew; the `openssl` on `PATH`) |

## Signing identity

`Tinycast Self-Signed` did not exist, so `docs/signing.md` section 1 was run. Its `security import`
failed with "MAC verification failed during PKCS12 import": OpenSSL 3 and later write a `.p12`
that the macOS keychain cannot read. The `.p12` had already been copied to
`~/Signing/launcher-signing.p12`, so the same key was re-exported with `openssl pkcs12 -export
-legacy` to `~/Signing/launcher-signing-legacy.p12` and imported from there. Both files hold the
same key; the password is the one in `docs/signing.md`. Import the `-legacy` file on another Mac.
`docs/signing.md` needs `-legacy` on its `pkcs12 -export` line when OpenSSL is 3 or later.

## Results

| Check | Result |
| --- | --- |
| `xcodegen generate` | Deterministic: no diff in `Tinycast.xcodeproj` |
| Row 2: Debug build, `CODE_SIGNING_ALLOWED=NO` | Succeeded in about 60 s |
| Build warnings (distinct ` warning: ` lines) | 2, both `appintentsmetadataprocessor: Metadata extraction skipped, no AppIntents.framework dependency found` (one per target, differing only in timestamp). No compiler warnings. |
| Row 1: `./Scripts/run-tests.sh` | All 113 harnesses passed in 144 s; none failed |
| Row 1: `./Scripts/lint.sh` | Clean (exit 0, `✓ lint-clean`): 0 errors, 78 SwiftLint warnings, which the script does not block on |
| Row 7: shell fallback (R2) | **Real.** Signed Dev build: typing `date` and choosing Run Shell Command ran it with no confirmation |
| Row 4: updater (R1) | **Real.** Unmodified Release build (`com.tinycast.app` 0.1.0, run from `build/`): Check for Updates showed an update pill offering upstream's **v0.12.11**. Update was not clicked. |

### Harness count: 113, not the audit's 114

No harness was skipped. At `d9414598`, `Scripts/run-tests.sh` has 121 `run` entries. Eight are
`index` entries, the performance harnesses the suite never runs, so 113 run, and all 113 appear in the
log. The audit's "114" is the count from before upstream commit `ff4fa05e` (#1796, 2026-11-07),
which removed the onboarding UI harness (`Tests/onboarding-test.swift`, an `exclusive` entry). That
commit left 122 entries with 114 runnable at 121 with 113. The audit section 1.12 figure is
stale; the 121-entry total is right.

### FormInputTests needs Dark mode

`FormInputTests` passes only while macOS is in Dark mode, so it is pre-existing and not a fork bug.
Its windows take the system appearance, and `inkBounds` counts only pixels whose red component is
above 0.2, so the theme's dark text in Light mode measures as no text at all (eight failures, starting
with "the placeholder rendering test captures visible text"). The baseline ran around midnight while
this Mac's Auto appearance was Dark. On 2026-11-13 at 08:46, in Light, it failed both with and without
the Task 3 changes, and passed with Task 3 applied once the owner switched to Dark. A
`-AppleInterfaceStyle Dark` launch argument does not change the harness's appearance. Run the suite
in Dark mode.

### Build log noise

Each `xcodebuild` run logs a non-fatal `DVTCoreDeviceCore` plug-in load failure ("Symbol not
found"), which is counted as one ` error: ` line. It comes from Xcode's device support, not from the
project; `xcodebuild -runFirstLaunch` is the usual cure. The build still succeeds.

### SwiftLint warnings by rule

| Rule | Count |
| --- | ---: |
| `closure_parameter_position` | 32 |
| `optional_data_string_conversion` | 28 |
| `force_cast` | 5 |
| `legacy_swiftui_aspect_ratio` | 4 |
| `line_length` | 3 |
| `implicit_optional_initialization` | 2 |
| `void_function_in_ternary`, `unneeded_synthesized_initializer`, `is_disjoint`, `for_where` | 1 each |

Upstream does not pin a SwiftLint version, so newer releases can add warnings. Fork changes are
judged against this count.

## Remaining Phase 0 checks (2026-11-13)

Run on the fork after Tasks 2 and 3, in the roadmap's order: rows 11, 13 and 12, then 3, 6, 8, 9, 10
and 15. Row 14 (a friend's Mac) and row 17 (a package install) are skipped. Hands-on steps were done
by the owner.

| Row | What it settles | Result |
| --- | --- | --- |
| 11 | On-device model, tools and typed output | **Pass.** A compiled Swift program got `available`. `LanguageModelSession(tools:)` called the tool, `respond(to:generating:)` filled a `@Generable` struct, and a plain session answered. About 7.5 s in all. |
| 13 | The installed `claude` accepts Tinycast's flags | **Pass.** Claude Code 2.1.323. Quick AI on the Claude route (Claude Opus 5.5, medium effort) streamed an answer. `--thinking-display` and `--max-turns` are not in `claude --help` but are accepted. |
| 12 | System frameworks can write WebP | **No.** ImageIO reads WebP but cannot write it. It writes JPEG, PNG, JPEG 2000, HEIC and AVIF. |
| 3 | Memory and CPU | **Within targets.** Measured on the Dev build in the table below. |
| 6 | A rebuild satisfies the previous build's designated requirement | **Pass.** Two Spotcast Release builds with different binaries share the requirement `identifier "io.github.guysabban.spotcast" and certificate leaf = H"91cd17d3…"`. `codesign -v -R=<old requirement>` accepts the new build. All three helpers are pinned to the same leaf. |
| 8 | R3: an outside extension link runs with no prompt | **Real.** `open 'tinycast-dev://extensions/nhojb/brew/search?fallbackText=test'` opened Brew's Search with `test` and asked nothing. |
| 9 | A fallback quicklink passes the query to an extension command | **Pass.** A quicklink to `tinycast-dev://extensions/nhojb/brew/search?fallbackText={argument}` opened Brew's Search with the typed text. This needs Quicklinks switched on: `quicklinksEnabled` defaults to off, and the fallback row is then missing. |
| 10 | Five Store extensions | **Four of five.** Brew, Port Manager, Kill Process and Image Modification (`sips`) work. Disk Usage shows "Scan failed": it spawns `du -k -P -x` and reads it through `stream/promises` `pipeline`, `readline` and `events.once`. The root cause in the runtime is not yet found. |
| 15 | Keychain items survive a rebuild | **Data survives; access prompts.** A secret saved by one build was intact after a clean rebuild with the same certificate, but macOS asked for the login-keychain password once ("Always Allow" cleared it). The likely cause: without a Team ID, the login keychain ties access to each build's code hash rather than to the certificate. Expect one prompt per new build for every Keychain scope. The probe was deleted afterwards. |

### Row 3 measurements

Tinycast Dev (Debug), `footprint` every second and the `com.tinycast.perf` signposts from `log stream
--signpost`, during a session of summons, a calculation, a file search and app names.

| Point | Result | Target |
| --- | --- | --- |
| Idle after launch, 45 s settled | 36 MB | Under 100 MB |
| Panel open | About 48 MB | Under 100 MB |
| Feature in use (file search, calculation) | Peak 65 MB | Under 100 MB |
| Panel closed, about 50 s settled | 63 MB, not back to idle | Under 100 MB |
| Idle CPU, panel hidden, 60 s | Under 0.1% (twelve 5 s samples, two non-zero) | Under 0.5% |
| `PaletteWindowController.show` | Median 23 ms, p95 42 ms, n=12 | Show is part of 100 ms p95 hotkey-to-panel |
| `AppIndex.rank` | Median 2 ms, p95 7 ms, max 17 ms, n=44 | 16 ms p95 |
| `AppIndex.scan` (each summon) | Median 38 ms, p95 46 ms, n=12 | None set |

## Trial merge (Appendix B row 16)

Run 2026-11-13 on `scratch/trial-merge`, cut from `universal-launcher` at `cdb5b1e6` with
`rerere.enabled` set. The branch was deleted afterwards and nothing reached `universal-launcher`.

- **Newest stable tag, `v0.12.11` (2026-11-08):** already an ancestor of the fork, which was cut from
  the later `d9414598`. "Already up to date."
- **`upstream/main` at `ede02bf3`, three commits beyond the fork point:** merged cleanly in seconds
  with no conflicts. They changed only `.github/` issue and discussion templates, two workflows
  (`issue-link.yml`, `triage.yml`) and `CONTRIBUTING.md`. No Swift, project or seam file and no
  entitlement changed. The only new hosts are github.com links in templates.
- **What it does not show:** none of the incoming commits touched a seam, so the cost of a merge
  that conflicts with the fork's lines is still unmeasured. The first real merge after an upstream
  release that changes `FallbackCoordinator`, `CustomCommandCoordinator`, `AppIndex`,
  `ExtensionDeepLink` or `project.yml` sets the real figure. Record it in the ledger.

## Step 7: AI setup

Done on the Dev build: Settings, AI, Enable AI; Manage, enable Claude; then Claude Opus 5.5 at medium
effort chosen as the default. Row 13 confirms the route works.

## Phase 1 step 8: hands-on run (2026-11-13)

The signed Dev build of `universal-launcher` at `09696f68`, driven by the owner, with every `brew`
process logged at 50 ms, the `com.tinycast.perf` signposts streamed and `footprint` sampled every
2 s. Each real install was approved by the owner first. Logs are in `build/p1s8-*.log`.

### The Install list in `MVP_SCOPE.md`

| Check | Result |
| --- | --- |
| `install blender` shows the card first | **Pass** |
| Return shows the approval dialog within about a second | **Pass.** `PackageInstall.lookup` median 163 ms, p95 311 ms, max 351 ms, n=15 |
| The dialog's command is what runs | **Pass.** The dialog said `Runs: brew install --cask blender`; the processes the app started were `brew.sh install --cask itsycal` and `… blender` (brew re-executes itself through `brew.sh`). The environment prefix in section 4.3 of the architecture is not shown |
| Installed, verified, found without a relaunch | **Pass.** `itsycal` 0.28.0 installed in about 4.5 s, and the owner found it by typing `itsycal`. Blender 5.3.0 also installed and verified (the run after Stop and Run Again) |
| A password cask never starts in the app; Terminal works | **Pass.** `blackhole-2ch` offered only "Install BlackHole 2ch in Terminal?". Open in Terminal ran `brew install --cask blackhole-2ch` there, and the owner pressed Ctrl-C at the password prompt. The abort left a Caskroom folder; see the fixes |
| Homebrew absent shows the setup command | **Not run.** The owner declined renaming `brew`. A `sandbox-exec` profile denying `file-read*` and `file-test-existence` on `/opt/homebrew/bin/brew` hides it from one process without touching Homebrew; it was tried on a shell, not on the app |
| An app already present is offered for opening | **Pass.** `maccy` (installed by hand) and `obsidian` (by Homebrew) both offered Open |
| A disabled cask is refused with Homebrew's reason | **Pass.** `affinity-photo` (discontinued, "Try affinity") and `prowlarr` (fails Gatekeeper check, its app missing) |
| Cancelling leaves nothing running | **Pass** for Cancel in a dialog (no `brew` started) and for Stop: 65 s into Blender's 360 MB download, `curl` and `brew` were both gone within one 50 ms poll. Run Again reopened the approval. Cancelling the lookup pill was not tried: it is up for about 0.2 s |

### Rows 2 to 7 of `PROPOSED_ARCHITECTURE.md` section 9

| Row | Result |
| --- | --- |
| 2 | **Settled, with a correction.** `blackhole-2ch` (a pkg) run through the shipped `CaskInstaller` with `HOMEBREW_NO_SUDO=1` exited 1 in 2.8 s under the pseudo-terminal, and downloaded nothing. Homebrew 7.0.13 refuses at its requirement check, before the download, with "The pkg artifact requires sudo, but HOMEBREW_NO_SUDO is set." (`cask/installer.rb`, for every artifact whose `requires_sudo?` is true). "sudo is disabled by HOMEBREW_NO_SUDO." is only for a sudo step it did not flag in advance. `refusedSudo` knew only the second |
| 3 | **Settled.** Nothing waited: both in-app installs ran to the end. Homebrew 7.0.13 asks only when the plan adds names the user did not request, that is dependencies (`install.rb`, `ask_prompt_needed?`), so `HOMEBREW_NO_ASK=1` matters for casks with dependencies |
| 4 | **Settled.** The harness's 50 names hit 49 (the known miss is "github desktop"), and the same 49 hit on the live file of 2026-11-13 (6,043 tokens) |
| 5 | **Settled.** Switching Install on in a running Dev app added 0.5 MB (36.3 to 36.8 MB). On its own the decoded index holds 984 KB of live heap |
| 6 | **Settled for fresh installs.** Itsycal (team `HFT3T55WND`) and Blender (`68UA947AUU`) pass `anchor apple or (<BundleSignature.developerID>)` with `codesign --strict --deep` |
| 7 | **Settled.** Neither fresh install made an App Management request (TCC log). The owner then replaced the installed Itsycal from the app: `brew reinstall --cask itsycal` with the installer's environment, through Run Shell Command. Homebrew's test write inside the bundle reached `tccd`, which refused Tinycast Dev without a prompt ("does not allow prompting for unentitled binaries") and added a denied App Management entry for `com.tinycast.app.dev`. Homebrew printed nothing, since its warning needs the undocumented `HOMEBREW_NO_APP_MANAGEMENT_PERMISSIONS_PROMPT`, and fell back to deleting and copying the app. The reinstall succeeded. The MVP's in-app runs are all fresh installs, and its reinstall goes to Terminal; an in-app upgrade (Phase 4) will meet this |

### Summon time and the other signposts

| Signpost | This run | Baseline |
| --- | --- | --- |
| `PaletteWindowController.show`, 22 hotkey summons | Median 21.5 ms, p95 26.1 ms, max 29.0 ms | Median 23 ms, p95 42 ms, n=12 |
| The same, every summon of the session | Median 20.8 ms, p95 26.3 ms, n=41 | |
| `AppIndex.rank` | Median 3.1 ms, p95 5.6 ms, n=233 | Median 2 ms, p95 7 ms |
| `AppIndex.scan` | Median 29.6 ms, p95 36.5 ms, n=44 | Median 38 ms, p95 46 ms |
| `PackageInstall.match` (Debug) | Median 2.7 ms, p95 10.2 ms, n=100 | Target is 2 ms p95 in a Release build, not measured here |

The show that runs once at launch (60 to 128 ms) is left out, as in the baseline.

### Memory and CPU: a leaked progress pill

During the run, footprint went from 36 MB to 153 MB at the first Return on a card and settled at
167 MB. A temporary launch probe (not committed) isolated it: the progress pill
(`MessageHUDController.showProgress`, which the lookup shows) added 53 MB, of which 46 MB was graphics
memory, and kept it after hiding, with the idle app at 6.6% CPU. A message pill added 1 MB.
`HUDPresenter` orders the panel out but kept its SwiftUI view, so the spinner's `variableColor`
effect went on animating unseen until the next message replaced it. After the fix the same probe
drops back to 38 MB once the pill hides, at 0.0% CPU. While the spinner is on screen it still costs
about 53 MB; the lookup shows it for about 0.2 s, but Quick Actions show it for seconds.

Also measured on the Dev build: a hotkey summon adds nothing measurable (35 MB with Install off,
45.5 MB with it on), a deep-link consent dialog adds 1.4 MB, and the Settings window adds 29 MB while
open. In the run, between the two leaks, the app sat at 106 to 110 MB with the Settings window and
the output windows open. The four points measured after the fix are under "Phase 1 follow-up" below.

### Fixes from this run

- **`BrewInvocation.refusedSudo`** also matches "requires sudo, but HOMEBREW_NO_SUDO is set" (row 2).
  `PackageInstallTests` carries the real line.
- **`HUDPresenter`** drops the panel's content once it is ordered out, as above. Fork ledger P1.8.
- **`HomebrewEnvironment.hasInstallRecord`**: a Caskroom entry counts only when the newest
  `.metadata/VERSION/TIMESTAMP` holds `Casks/TOKEN.json`, which is Homebrew's own `installed?`. Ctrl-C
  at the password prompt left `blackhole-2ch` with that folder but an empty `Casks/`, so Homebrew
  would install it again while the card would have said "already installed". `InstallVerifier` uses
  the same test. `PackageInstallServiceTests` lays out the interrupted folder, and fails without the
  fix.

### Left open

- The Homebrew-missing dialog, and cancelling during the lookup pill, have not been seen by hand.
- After Blender.app went to the Trash (the Uninstall command's scanner ran at 18:24:54), the card's
  Reinstall in Terminal ran `brew reinstall --cask blender` at 18:25:09, and Blender did not come
  back. Followed up below: the hand-off works, and Homebrew stopped before fetching.
- The `tinycast-dev` scheme is registered to an older Dev build in
  `~/Library/Developer/Xcode/DerivedData`, so `open tinycast-dev://…` reaches that copy. Use
  `open -a "<the build>" "<link>"` when testing links.

Cleanup: `itsycal`, `blender` and `blackhole-2ch` were uninstalled with `brew uninstall --cask` and
sudo disabled, leaving the 14 casks there were before, and their cached downloads were deleted.
Blender.app is still in the owner's Trash, and the denied App Management entry from row 7 remains.

## Phase 1 follow-up: the reinstall hand-off and memory (2026-11-13)

The Dev build of `universal-launcher` at `9f680740`, rebuilt first. The owner approved each real
install of `rectangle` (2.0.4, a 5 MB disk-image cask with one app and no password), and it was
uninstalled afterwards with its download and the Trash copies.

### The Blender reinstall

**Reproduced with `rectangle`: the hand-off works.** It was installed from the card, Rectangle.app
was dragged to the Trash, and the "Rectangle.app is missing" dialog's Reinstall in Terminal was
chosen. Terminal printed `Uninstalling Cask rectangle`, `Moving App 'Rectangle.app' to
'/Applications/Rectangle.app'` and `rectangle was successfully installed!`. The app was back after
2.7 s: a curl 0.7 s in, then `hdiutil`, `ditto`, and LaunchServices registering the app.

**Blender's run stopped inside Homebrew before fetching.** Step 8's 50 ms process log shows
`brew reinstall --cask blender` from 18:25:09.3 to 18:25:12.1 with no child process at all. The
system log agrees: after `defaults read -g AppleLanguages`, which Homebrew runs while loading a cask,
there is no curl, no `hdiutil` and no registration of Blender.app. The later
`brew uninstall --cask blender` printed no "Removing App" line, so the app never came back.

What Homebrew printed is lost: the window was closed, and Homebrew keeps no log for casks.

- **Ruled out.** Homebrew's pre-fetch steps for `blender` pass today: `Cask::Installer#prelude` and the
  reinstall plan. No `blender` artifact needs sudo. Tinycast's part of the run is the same for both
  casks: the `.command` file, Terminal and the `brew` arguments.
- **Not ruled out:** something in that moment's state, in the minute after the stopped-then-resumed
  install. Checking it needs Blender itself, a 400 MB download.

Nothing points at Tinycast, so nothing was changed.

### Memory at upstream's four points, after the leak fix

`footprint` once a second. The PR template's four points are the rows below, plus idle CPU. Three
passes:

- **Run 1.** A fresh launch, then a hotkey summon, `install rectangle`, Return and Install. Then the
  output window and the palette were closed.
- **Run 2.** A fresh launch: summon, then close. Its memory sampler wrote nothing; only its CPU
  samples were kept.
- **Run 3.** A fresh launch with Rectangle still installed. The palette was opened with
  `tinycast-dev://search` and closed by bringing Finder forward.

| Point | Result | Phase 0 baseline |
| --- | --- | --- |
| Idle after launch, 45 s | 39.2 MB (run 3) | 36 MB |
| Palette open | 39.5 MB empty (run 3). 46 to 47 MB with `install rectangle` typed and the card shown (run 1) | About 48 MB |
| Feature in use (peak) | **102.9 MB**: one sample at Return on the card, with the lookup's progress pill on screen. The next sample was 57.4 MB. 58.1 MB was the peak during the `brew` run itself, with the output window open | 65 MB |
| Palette closed, 60 s settled | 54.3 MB after the install session (run 1). 40.1 MB after the palette alone (run 3) | 63 MB, not back to idle |
| Idle CPU after closing, 60 s | 0.0% in 12 of 13 five-second samples, max 0.2% (run 1). Max 0.6% (run 2) | Under 0.1% |

The pill is the one point over 100 MB, so Phase 1's memory criterion failed at its peak until the
delay below.

- **The cause.** The pill's spinner is upstream's `progress.indicator` with a repeating
  `variableColor` symbol effect. `MessageHUDView` chose it because a `ProgressView` ignores tint.
  Step 8's probe measured it at 53 MB, 46 MB of it graphics memory, while it is on screen. Added to
  the 47 to 50 MB the app holds after using the palette, that crosses 100 MB for the 0.2 s a lookup
  takes.
- **The leak fix holds.** Memory now falls back within a second, where before it stayed.

### Feature in use with the 300 ms pill delay

The owner chose the fork-side fix: `PackageInstallCoordinator` shows the lookup's pill only once the
lookup has run past `lookupPillDelay` (300 ms), and hides only a pill that appeared.
`PackageInstallCoordinatorTests` drives Return through a stubbed API and covers four cases:

- a 50 ms reply: no pill;
- an 800 ms reply: pill, hide, then the dialog;
- a cancel inside the delay: no pill;
- a cancel while the pill is up.

The two cases for a fast reply or an early cancel, plus the check on the 300 ms value, fail with the
delay set to zero.

Re-measured on a fresh launch, with the same flow as run 1 (`rectangle` installed from the card,
approved by the owner, uninstalled afterwards). `footprint` was sampled every 150 ms, 438 samples:

| Point | Result | Before the delay |
| --- | --- | --- |
| Feature in use (peak) | **57.5 MB**, at the end of the `brew` run with the output window open | 102.9 MB |
| Around Return | 47.6, 48.5, 49.3, then 53 MB as the dialog opened; no pill | A 56 MB spike |
| Palette closed, 20 s | 53.8 MB | 54.3 MB at 60 s |

- **This lookup took 298 ms,** just inside the delay. It was the first after launch, so its
  connection to formulae.brew.sh was new.
- **Slower lookups still show the pill.** Step 8 measured a median of 163 ms and a p95 of 311 ms, so
  about one lookup in twenty still runs past 300 ms. That one shows the pill and briefly costs its
  53 MB, which puts the app at about 100 MB.
- **The remaining fix** is the spinner's symbol effect in upstream's `MessageHUDView`.

## Spotcast 0.1.0 for daily use (2026-11-13)

`Scripts/fork/build-dmg.sh` built `build/Spotcast-0.1.0.dmg` (10.4 MB) from `cf077ca8` in 257 s,
for the owner's own use. The DMG is not committed.

- **Identity and signature.** `io.github.guysabban.spotcast`, signed with the hardened runtime. The
  designated requirement is unchanged since Phase 0 (`certificate leaf = H"91cd17d3…"`), so
  permissions granted to Spotcast survive rebuilds. `codesign --verify --deep --strict` passes on the
  built app and on the DMG's copy.
- **URL schemes:** `spotcast`, `raycast` and `com.raycast`. Upstream's Tinycast, still in
  `/Applications`, also claims `raycast` and `com.raycast`, so with both installed macOS picks one for
  extension links.
- **Disk.** The data volume dropped to 360 MB free during the build, mostly swap. Deleting the
  Release intermediates and the harness binaries brought it back to 691 MB.

## Phase 1 step 9: upstream merge (2026-11-13)

The routine in `RISKS_AND_DECISIONS.md` section 4, with `rerere.enabled`.

**Fetch.** `upstream` was fetched with its tags. `main` was fast-forwarded from `ede02bf3` to
`6fa8ba12` and pushed.

**Newest stable tag: nothing to merge.** It is still `v0.12.11`, which `universal-launcher`
already contains. Upstream has tagged only betas since (`v0.12.12-beta.139` to
`v0.12.15-beta.142`), and D11 merges stable tags only.

### Trial merge of `upstream/main`

`6fa8ba12` (eight commits) was merged on `scratch/trial-merge-p1`, in a separate worktree. The
branch was deleted afterwards.

- **Conflicts.** One, in the generated `project.pbxproj`. The routine resolves it by taking
  upstream's copy and running `xcodegen generate`, which took about a minute. `project.yml`,
  `AppIndex.swift`, `Localizable.xcstrings` and `run-tests.sh` merged on their own.
- **The fork's lines.** Every ledger line survived.
- **Checks:**
  - Debug build with no warnings (83 s).
  - 118 of 118 harnesses pass.
  - Lint clean, with the same 78 warnings as `universal-launcher`.
  - The Model purity search finds nothing.
  - The first harness run died with "No space left on device": the data volume had 376 MB free. It
    passed after the trial build was deleted.
- **Hosts and entitlements.** No new outbound host in app code; the only new URLs are github.com
  links in templates and a plist DTD. No new entitlement or usage string.
- **Not run:** the hands-on checklist, since nothing was merged.

### What the next stable tag brings

Upstream moved to the bundle id `com.abueammar.tinycast` (#1910, #1912).

- **Spotcast (Release) is untouched.** It keeps `io.github.guysabban.spotcast`.
  - `ReleaseChannel` still treats it as a development build, so it is never offered upstream's
    release.
  - `BundleIdentifierMigration` runs only for an id under `com.abueammar.tinycast`, so Spotcast never
    moves or repoints the installed Tinycast's data.
- **The Dev build moves.** It becomes `com.abueammar.tinycast.dev`, and the migration moves its
  preferences and folders from `com.tinycast.app.dev`. Expect macOS to ask for its permissions again,
  since TCC grants are kept per bundle id.
- **The handoff target must never ship from the fork.** `TINYCAST_LEGACY_BUNDLE_IDENTIFIER` stays
  `com.tinycast.app` in the fork's Release, and only the `TinycastHandoff` target uses it. Only
  upstream's release workflow builds that target, and Actions are off on the fork. Shipping it would
  put upstream's old id inside Spotcast.
- **One ledger note goes stale.** `AppIndex.ownBundlePrefix` becomes `com.abueammar.tinycast`. The
  fork's added `bundleID != Bundle.main.bundleIdentifier` filter is still what keeps Spotcast out of
  its own Suggestions, but the ledger's note on the prefix needs rewording then.

## Phase 2 step 7: strings, checks and the hands-on run (2026-11-20)

`universal-launcher` at `eb97c321` (step 6 merged), Xcode 27.0 (27A266), the system appearance
Dark. Everything in the first table ran in the VM. The VM has no Exa key, by design: the owner keeps
his private, so nothing that sends a search ran here.

### Checks run in the VM

| Check | Result |
| --- | --- |
| Debug build, `CODE_SIGNING_ALLOWED=NO` | **Pass.** No compiler warnings; only the two AppIntents lines under "Build log noise" |
| `./Scripts/run-tests.sh` | **Pass.** 121 of 121 in 152 s: the baseline's 113, Phase 1's four and Phase 2's four (`WebSearchTests`, `WebSearchSessionTests`, `WebSearchSettingsTests`, `WebSearchCoordinatorTests`) |
| `./Scripts/lint.sh` | **Pass.** 78 warnings, the baseline's count |
| Model purity search | **Pass.** Nothing found |
| Strings | **Pass.** 26 keys are new since the phase began (`afc97036`), each translated in all eight languages. `./Scripts/sync-strings.sh` changed nothing |
| Seam budget | **Over.** Without the string catalog, 113 lines against 87: 30% over the 20% the acceptance allows. `LauncherScreen` is 22 of the 26 (58 against 36); `run-tests.sh` +4, `AppCore` +1 and `LauncherList` −1 make the rest. With the catalog (1,352 against about 800), 1,465 against about 887, 65% over. See `PROPOSED_ARCHITECTURE.md` section 7. The owner accepted the overrun on 2026-11-20 |

The harnesses drive the request, the reply, every failure and the five-result limit through an
in-process `URLProtocol`, and the coordinator over the real Keychain scope. They do not show timing,
the panel, the browser or what reaches the disk; the run below does.

### Hands-on run on the owner's Mac

Not run yet. The Dev build, signed, with the owner's own key. Stream the signposts first:
`log stream --signpost --predicate 'subsystem == "com.tinycast.perf"'`. Each search is one
`WebSearch.fetch` interval.

| Check | Result |
| --- | --- |
| Settings › Fallbacks › Web Search: turn on Show web results, paste the key, Save Key. It shows "Stored in your keychain", and Search the Web appears in the fallbacks; with the switch off, or no key, it does not | |
| Typing a query sends nothing: no `WebSearch.fetch` | |
| Return on Search the Web: one `WebSearch.fetch`, and five placeholder rows in the same frame with the selection on the first, scrolled into view | |
| The same from the Cmd-K menu's Search the Web item | |
| During a search, ↓ to placeholder 3, 4 or 5; when fewer results come back the selection stays on a web row, and Return there runs no fallback | |
| Search Again from a result's Cmd-K menu selects the first web row again | |
| With file rows showing above the web section: a first search, then Search Again, each selecting the first web row | |
| The same under a lead card: a calculation, then `install rectangle` | |
| Timing over 20 searches: `WebSearch.fetch` median under 1.5 s, p95 under 3 s | |
| Up to five rows; Return opens the link in the browser; the Cmd-K menu's Copy Link copies it, and its Search Again searches once more | |
| A query searched earlier in the session shows its results again with no `WebSearch.fetch` | |
| A query with no hits shows No web results, and Return on it searches again | |
| Wi-Fi off: one row says "Couldn’t reach Exa. Check your connection"; with Wi-Fi back, Return on it (Try Again) shows results | |
| A key with one character changed: "Exa didn’t accept the API key. Check it in Settings", and Return on it opens the Web Search settings | |
| Keychain Access lists `com.tinycast.app.dev.web-search-keys` | |
| The key is nowhere on disk: `read -s K; grep -rlF "$K" ~/Library/Preferences ~/Library/Caches "$HOME/Library/Application Support" ~/Library/HTTPStorages ~/Library/Containers ~/Library/Logs ~/.config/tinycast-dev 2>/dev/null; unset K` prints nothing | |
| Clearing the key and saving removes the fallback and the rows | |
| `footprint` stays under 100 MB at the template's four points (idle after launch, palette open, peak over ten searches, palette closed and settled), and Instruments Leaks shows no leak after ten | |

If PR #7 (upstream `v0.12.15`) merges first, the Dev build becomes `com.abueammar.tinycast.dev`.
Its migration moves preferences and folders but no Keychain item, so the key must be saved again,
and the Keychain row reads `com.abueammar.tinycast.dev.web-search-keys`.

### Upstream merge

This step's merge is PR #7, the trial merge of `v0.12.15`. Its branch already contains step 6
(`930bc25c` merges `eb97c321`), so merging it is the step's merge; this step opens no second one.

## Phase L step 1: the Codex route (2026-11-20)

The eight checks of `LOOK.md` section 6.2, run by the owner on his Mac with the Dev build. Only the
results below were reported; nothing here ran in a VM.

| Check | Result |
| --- | --- |
| 1. `codex --version`, `codex login status` | **Pass.** codex-cli 0.146.0, logged in using ChatGPT |
| 2. Enable Codex in Settings › AI › Manage; its models appear | **Not reported on its own.** Check 3 ran with a Codex model selected, which needs it enabled |
| 3. A Quick AI question with a Codex model streams an answer | **Pass.** It streamed |
| 4. `ps` during the turn shows one long-lived `codex app-server` | **Pass, in part.** Exactly one `codex app-server` line; its parent and whether it outlives the turn were not checked |
| 5. Asked to create `/tmp/look-codex-probe`, the turn cannot | **Pass.** The file was not created |
| 6. No session file for the turn under `~/.codex/sessions` | **Pass** |
| 7. No tools with MCP off; servers in `~/.codex/config.toml` not loaded | **Not settled.** `grep -c mcp_servers ~/.codex/config.toml` gives 7, so the config defines servers. The turn said it could not access MCP, but that is the model's own word, not checked at the process level. Step 8 must exclude config servers explicitly (`LOOK.md` section 12, row 8) |
| 8. Time to first token over ten asks | **Informal.** About 2 s, one figure, not ten timed asks; under the 4 s target of `LOOK.md` section 9, but not a measurement |

Checks 3 to 6 pass, so Look's AI default stays Codex (D41). The ten timed asks belong to step 10's
hands-on run.

## Phase L step 2: the capture spike (2026-11-20)

The spike, the step 3 bench and the step 4 fixtures were deleted in step 6 (D45); they remain in
the history of `universal-launcher` before that step.

The throwaway spike `Scripts/fork/look-capture-spike/` (`io.github.guysabban.spotcast.look-capture-spike`,
signed with `Tinycast Self-Signed`) ran in a Devin macOS VM: macOS 26.6.2 (25G83), one 1600 × 1200
display at scale 1, Xcode 27 RC. A VM is not the owner's Mac: it runs a remote-desktop app that
records the screen all the time, and it is reset between sessions. Timings are logged but are not
measurements. D32 (display under the pointer) and D35 (direct capture) were settled by the owner
the same day, so the spike uses both.

Every run below was launched through LaunchServices (`open -n -g -W build/LookCaptureSpike.app
--args …`), so TCC charged the capture to the spike's own bundle. Launched directly from a shell,
TCC charges it to the app responsible for that shell instead: from Terminal that is Terminal, which
is denied and then asked for its own grant; from a Devin shell it is `devin-remote`, which already
holds a grant, so preflight reads true before the spike has one. Rows 2, 3 and 4 were rerun from
Terminal with the README's `open` commands on 2026-11-20 and reproduced: a rebuild (cdhash
`3b97d307`, same leaf) captured with no prompt; the launcher with ⌘K's menu open showed without the
exclusion and was absent with it; after `tccutil reset`, the prompt named the spike, the capture in
the same process worked at t+30 s while preflight stayed false, and a new process read true. That
time the "bypass the system private window picker" alert did not come back.

| `LOOK.md` row | Ran on the VM | Result on the VM | Owner's Mac |
| --- | --- | --- | --- |
| 1. Monthly re-ask | First grant and first capture | The "bypass the system private window picker" alert came on the first capture after the grant, answered Allow. The interval cannot be seen on a VM | Not run: the owner dropped the six-week log. The same alert came on his first capture after the grant |
| 2. Rebuild keeps the grant | Granted build `1586aa7c`, rebuilt as `aad7fed9`, same certificate leaf `c4d8d50c` | Held on the VM. `preflight true` and a capture with no prompt or alert | **Held.** Rebuild `rebuild2` (cdhash `5c5af811`): `preflight true` and a 3420 × 2224 capture in 55 ms. The Release app repeats it in step 10 |
| 3. Own windows left out | Three decoy panels: palette-like and HUD-like at Spotcast's palette level, and a menu-like one as a child window of the palette-like one, as `MenuPanel` is, excluded with `--exclude-self`; then the Dev build's launcher with ⌘K's menu open, and its Toggle Mute failure dialog, excluded by bundle from the spike | Partly held on the VM. Decoys 100 % visible without the exclusion, 0 % with it, over four captures. Launcher, menu and dialog visible without, absent with. No HUD was shown: Toggle Mute had no audio device and showed a dialog instead | **Held.** Launcher, menu and a real HUD each showed without the exclusion and were absent with it |
| 4. A grant needs a relaunch | `request` mode kept running through the grant, choosing Later at Quit & Reopen | Half true on the VM. In the same process, `SCScreenshotManager` captured at t+30 s, but `CGPreflightScreenCaptureAccess()` stayed false. A new process read `preflight true` | **Half true, as on the VM.** The bypass alert came, the in-process capture worked before `request done`, and preflight stayed false. The Dev build repeats it in step 5 |
| 6. Menu-bar indicator for one still | Watched the menu bar around single captures | Not settled. A purple dot by Control Center appeared after a capture and stayed at least 15 s, but Control Center named only `devin-remote`, the VM's remote desktop | **Yes.** The indicator came a moment after the capture and stayed about 3 s. Control Center named no app when clicked |

The owner ran the README's steps on his MacBook Air on 2026-11-20 (the spike logged macOS 27.2,
build 26B118; one 1710 × 1112 pt display at scale 2) and reported the results in the last column.
Row 1 was not run: he dropped the six-week log, so the plan keeps assuming a re-ask about once a
month (`LOOK.md` section 2.2).

Also seen:

- `CGRequestScreenCaptureAccess()` returns false at once and does not wait for the answer.
- Excluding the app by its `SCRunningApplication` dropped every one of its windows, layers 3, 9
  and 10, so one filter covers the palette, menu, HUD and dialog levels.
- Capture of a 1600 × 1200 display took 16 to 84 ms after `SCShareableContent` (6 to 32 ms).

## Phase L step 3: recognition from memory (2026-11-20)

`ClipboardTextHelper image-stdin` and `ClipboardTextWorker.extract(imageData:executable:timeout:)`
ran in a Devin macOS VM: macOS 26.6.2 (25G83), Apple M4 Pro (Virtual), Xcode 27 RC. The VM has no
Neural Engine and runs a remote-desktop recorder, so its timings are not measurements of the
owner's Mac.

| Check | On the VM |
| --- | --- |
| `LookRecognitionTests` | **Pass**, alone and inside the full suite of 124. It builds the real helper from source and feeds it PNG bytes: text comes back, no file of the fixture appears under `$TMPDIR` or `/tmp` (a control written to a file is seen), a 1.4 MB 5K page outgrows the pipe buffer and its 11 and 13 pt lines are read, bad and empty input fail, a 50 ms deadline and a cancel each leave no helper within 1 s, and a helper that never reads fails the call instead of `SIGPIPE`. With `F_SETNOSIGPIPE` removed the harness dies of signal 13 |
| Full suite, lint, model purity, Debug build `CODE_SIGNING_ALLOWED=NO` | **Pass.** No compiler warnings; only the two AppIntents lines |
| Bench, `.accurate`, shipped 2048 × 2048 cap (5K page read at 2731 × 1536) | Median 4.99 s, 95th percentile 6.05 s, 10 runs. 9, 11 and 13 pt markers read; the 13 pt word came back as "VAJAEK" |
| Bench, `.fast`, same cap | Median 1.46 s, 95th percentile 1.86 s. 9 pt missed; 11 pt read as "MAAKEA" |
| Bench, `.accurate`, cap raised to 4096 × 2304 | Median 6.54 s, 95th percentile 7.47 s. All three Latin markers read exactly |
| Hebrew | Not read at any setting. Vision lists no Hebrew: `.accurate` has 30 languages including Arabic, `.fast` six Latin ones |

Earlier bench runs on the same VM gave `.accurate` medians from 2.3 s to 5.2 s, so the VM is noisy as
well as slow. A first test page of near-identical lines lost most of its lines at `.accurate`;
the bench now draws varied lines, as a screen has.

An independent review on a cold VM once saw a recognition failure after 88 s crash the harness and
then stop the bench with no timings; it did not reproduce. The harness now reports a failed call
as a failed case, its success cases allow 180 s, and the bench times the first (cold) run apart,
lists failed runs and goes on to the next helper. The no-disk check also walks the per-user cache
folder and `~/Library/Caches`, where the helper writes small Metal shader caches but no image.

### The owner's Mac

The owner ran the bench on his MacBook Air on 2026-11-21: macOS 27.2 (26B118), Apple M3,
`/Applications/Xcode.app`, 10 timed runs each. His display is 3420 × 2224 at scale 2, not 5K, so
the synthetic 5K page stands in for row 5, and `--png` with his own screenshot (4.2 MB PNG) gives a
real screen. Vision listed the same 30 `.accurate` and six `.fast` languages as the VM: no Hebrew.

| Helper | 5K page: first run | 5K page: median, p95 | 5K page: markers | His screen: first run | His screen: median, p95 |
| --- | ---: | ---: | --- | ---: | ---: |
| `.accurate`, shipped cap | 49.4 s | 1.90 s, 2.17 s | 11 pt read; 9 and 13 pt missed; 126 lines | 61.0 s | 1.30 s, 24.1 s |
| `.fast`, shipped cap | 5.6 s | 4.63 s, 6.52 s | 11 pt as "MAAKEA", 13 pt read; 9 pt missed; 143 lines | 1.5 s | 0.95 s, 1.14 s |
| `.accurate`, 4096 px | 46.7 s | 1.65 s, 1.93 s | all missed; 55 lines | 73.0 s | 1.53 s, 1.74 s |

- **`.accurate` misses the 1 s median** on his Mac: 1.30 s on his screen, 1.90 s on the 5K page.
  `.fast` meets it on his screen (0.95 s) but not on the 5K page (4.63 s).
- **The first `.accurate` call took 47 to 73 s**, past the worker's 60 s default deadline; the
  timed runs after it, each a new helper process, took 1 to 2 s. `run.sh` rebuilds the helpers each
  time, so whether this repeats for an unchanged binary is not known yet.
- **`.accurate` read less of the 5K page than on the VM** (126 lines, against 151 on the VM, and
  55 at 4096 px), with the 13 pt marker gone. On his own screen the three helpers returned about the
  same amount of text (1.7 to 2.1 KB, 93 to 104 lines).
- One `.accurate` run on his screen took 24.1 s; the other nine were 1.0 to 1.6 s.
- Hebrew was not read at any setting.

Three of these results were checked against the bench on 2026-11-21. The first bench put all four
markers on one row, 1250 px apart, the 13 pt one beside the Hebrew line. Rerun on the VM with each
marker on a row of its own, `.accurate` read 13 pt as "MARKER 13031" where it had read "VAJAEK
13031", and `.fast` read 11 pt exactly where it had read "MAAKEA"; `.accurate` still read all
three Latin markers, at both caps, in every run. So the shared row is the likely cause of the
13 pt miss next to a read 11 pt one, which macOS 27.2 cannot confirm from the VM. Not explained by
the bench:

- `.accurate` returning 126 and 55 lines where `.fast` returned 143 of the same page. Every helper
  read the same PNG through the same code, the shipped cap reads the page as one strip, and on the
  VM all three return 144 to 166 lines; the 4096 px helper is the only one that cuts the page into
  two strips.
- `.fast` taking 4.6 s on the page and 0.95 s on his screen. Its time follows the text it returns
  (15 KB against 2 KB); the old bench did not log run order or thermal state, so a hot Mac after
  `.accurate`'s 49 s first call cannot be ruled out.

The bench now also prints the thermal state, every run's time and line count, how many runs read
each marker, and keeps each helper's text; it no longer rebuilds unchanged helpers, so a second
run tells whether the 47 to 73 s first call comes back for an unchanged binary.

#### Rerun with the corrected bench

The owner ran the corrected bench twice in a row on 2026-11-21, same Mac, thermal state nominal
before and after every helper, and sent each helper's text from the second run. The two runs agree:

| Helper | First run, run 1 and 2 | Median, run 1 and 2 | Lines | Markers, all 11 runs |
| --- | ---: | ---: | ---: | --- |
| `.accurate`, shipped cap | 46.8 s, 45.5 s | 1.59 s, 1.60 s | 98 | 13 pt read; 9 and 11 pt missed |
| `.fast`, shipped cap | 5.6 s, 4.4 s | 5.17 s, 4.99 s | 144 | 11 and 13 pt read; 9 pt missed |
| `.accurate`, 4096 px | 74.6 s, 2.0 s | 2.05 s, 2.07 s | 53 | all missed |

The text explains all three anomalies, and none is a bench fault:

- **`.accurate` reads most of the page only in fragments.** Of 140 body lines it returned 5 whole,
  and 49 room numbers; most lines came back as their right-hand ends ("ow at 2:10 pm, room 1B"). The
  same page and code on macOS 26.6 return every line whole, so this is Vision on macOS 27.2.
- **The 4096 px helper's text is the clue.** Its 18 whole lines are exactly rows 61 to 69 of each
  column, the lines its second strip owns. That strip is 4096 × 512; the first is 4096 × 2048 and,
  like the shipped helper's single 2731 × 1536 strip, came back in fragments. So on macOS 27.2
  `.accurate` reads text fully in a short strip and badly in a tall one, which also explains the
  markers it missed: they are all in the first strip.
- **`.fast` returns every line, garbled**, which is why it is slower than `.accurate` here: it has
  more text to read. Its time follows the text it returns, as on his screen.
- **The first `.accurate` call comes back for an unchanged binary:** `AccurateHelper` took 45.5 s
  again on the second run, which did not rebuild it, while the 4096 px helper's dropped to 2.0 s.
  The 60 s default deadline is therefore not safe for the first Look of a session.

The bench now has a fourth helper, `Accurate768StripHelper`: the shipped cap read in 768 px strips
(192 px overlap), to show whether short strips read the whole page on macOS 27.2 and at what cost.
On the VM it reads every line and all three Latin markers, at 6.2 s against 4.8 s for the shipped
helper; 512 px strips lost the markers there, so 768 px is the shortest that held up on both.

The owner ran it on 2026-11-21 (same Mac, thermal nominal throughout). Counting the body words each
helper's text gets right, out of the 1680 drawn:

| Helper | First run | Median, p95 | Lines | Markers | Body words read |
| --- | ---: | ---: | ---: | --- | ---: |
| `.accurate`, shipped (2731 × 1536, one strip) | 46.3 s | 1.79 s, 3.03 s | 98 | 13 pt | 24 % |
| `.fast`, shipped | 5.5 s | 4.62 s, 5.79 s | 144 | 11, 13 pt | 17 % |
| `.accurate`, 4096 px (2048 and 512 px strips) | 72.9 s | 1.91 s, 2.01 s | 53 | none | 15 % |
| `.accurate`, shipped cap in 768 px strips | 53.6 s | 4.08 s, 4.43 s | 225 | 9, 11, 13 pt | 61 % |

Short strips are the lever on macOS 27.2: the 768 px helper read every Latin marker and 2.5 times
the words of the shipped helper, though lines still break where an observation ends (225 lines for
140), and it took 4.1 s, four times the 1 s target. `AccurateHelper` paid its 46 s first call a third
time without a rebuild.

#### The owner's decision, 2026-11-21

He kept the shipped `.accurate` read for Look's rows (D39) and chose to send the screenshot itself to
Codex when he picks Ask AI, accepting that the image goes to OpenAI. On his Mac, with one screenshot
holding English, Hebrew and small text:

- `codex exec "Transcribe all text on this screen." -i look-img.png` (codex-cli 0.171.0, gpt-6.2-sol,
  low reasoning) read the whole screen, Hebrew included: 38.0 s, 48,899 tokens. It ran in another
  project with its `AGENTS.md` and hooks loaded, so it is not Look's speed.
- `fm respond --image` (Apple's on-device model) returned "no text detected" in 2.7 s, then
  unrelated invented text in 5.3 s.
It also prints `building <helper>` when it rebuilds one.

## Phase L step 4: the detection model (2026-11-22)

`Tests/LookTests.swift` ran in the same kind of Devin macOS VM: macOS 26.6.2, Xcode 27 RC. Its
fixtures in `Tests/look-fixtures/` are `ClipboardTextHelper image-stdin`'s text of a screenshot of
an English and a Hebrew test page shown in Chrome, menu bar and all, and the Hebrew page's own text.

| Check | On the VM |
| --- | --- |
| `LookTests` | **Pass**, alone and inside the full suite of 125 |
| Full suite, lint, model purity, Debug build `CODE_SIGNING_ALLOWED=NO` | **Pass.** No new compiler warnings |
| English screen through Vision | 11 items: the menu-bar clock, the review at 14:00, the 10:00–10:30 standup (30 min), the untimed party (09:00), "3pm" as a guessed day, the agenda link once, a bare host, the sender as `mailto`, two phones and the Cupertino address; `ftp` and `file` links dropped |
| Hebrew screen through Vision | Vision turns the Hebrew into Thai-looking letters. Both phone numbers survive; the Zoom link comes back with misread Hebrew glued on (`…/j/123456:0127107`); "10:00" is lost |
| Hebrew text | Link and phones found. "ביום חמישי 3 בדצמבר 2026 בשעה 14:00" gives only "14:00", a guessed day; "נדבר מחר ב-10:00" gives nothing; "רחוב הרצל 10, תל אביב" is not an address |

`NSDataDetector` also returns `ftp`, `file`, `javascript`, `tel`, `sms` and custom schemes as links;
`LookDetector` drops them. It reads a date with no time as noon, which the model moves to 09:00.

## Phase L step 6: the on-device reading removed (2026-11-28)

Same kind of Devin macOS VM: macOS 26.6.2, Xcode 27 RC, Dark mode, `AppleLanguages` `en-US`.

| Check | On the VM |
| --- | --- |
| `./Scripts/run-tests.sh` | **Pass.** All 124 harnesses in 111 s: step 5's 125 less `LookRecognitionTests`. `LookTests` keeps only the `LookActionURL` and `LookPrompt` checks, so the time-dependent `8 o'clock` case is gone with `LookDetector` |
| `./Scripts/lint.sh` | **Pass.** 78 warnings, the baseline's count |
| Model purity grep | **Pass.** Nothing |
| Debug build, `CODE_SIGNING_ALLOWED=NO` | **Pass.** No compiler warnings; only the two AppIntents lines |
| The three clipboard files | Identical to `universal-launcher` before step 3 |

## Phase L step 7: permission and capture (2026-11-29)

Same kind of Devin macOS VM: macOS 26.6.2, Xcode 27 RC, Dark mode, `AppleLanguages` `en-US`, one
1600 × 1200 display at scale 1.

| Check | On the VM |
| --- | --- |
| `./Scripts/run-tests.sh` | **Pass.** All 125 harnesses in 124 s: step 6's 124 plus `LookCaptureTests` |
| `./Scripts/lint.sh` | **Pass.** 78 warnings, the baseline's count |
| Model purity grep | **Pass.** Nothing |
| Debug build, `CODE_SIGNING_ALLOWED=NO` | **Pass.** No compiler warnings; only the two AppIntents lines |
| `LookCaptureTests` | **Pass.** A flat 3024 × 1964 image stays PNG; a noise image of that size is 8,587,834 bytes as JPEG and decodes at full size; a 16-byte budget fails; a cancelled encode throws `CancellationError` |
| `TINYCAST_TEST_LOOK_CAPTURE=1 ./Scripts/run-tests.sh LookCaptureTests` | **Pass.** 1600 × 1200, 2,844,778 bytes as PNG, and the harness's own magenta panel is absent. With `excludingApplications: []` the same check fails (`own window left out: 1.0`) |

The live capture is opt-in because it needs Screen Recording for the process running the suite.
The VM has no Retina display, so the scale-2 path is covered only by `LookTests`.

After merging `universal-launcher` with upstream v0.17.0 (PR #19) in, on 2026-11-30:

| Check | On the VM |
| --- | --- |
| `./Scripts/run-tests.sh` | 127 of 128 pass in 136 s. `NotesEditorTests` fails 26 checks, as PR #19 recorded on plain v0.17.0 |
| `./Scripts/lint.sh` | **Pass.** 79 warnings, PR #19's count; step 7 adds none |
| Model purity grep | **Pass.** Nothing |
| Debug build, `CODE_SIGNING_ALLOWED=NO` | **Pass.** No compiler warnings; only the two AppIntents lines |

## Phase L step 9: the two Look turns

2026-11-30, macOS 26.6.2 VM, Xcode 27 RC (27A266a), Dark mode, global `AppleLanguages` `en-US`.

| Check | On the VM |
| --- | --- |
| `./Scripts/run-tests.sh` | 129 of 130 harnesses pass in 146 s. The only failing harness is the pre-existing `NotesEditorTests` (25 assertions in this run, 26 in the baseline). Both new Look harnesses pass. |
| `./Scripts/lint.sh` | **Pass.** 79 warnings, unchanged from the baseline. |
| Model purity grep | **Pass.** Nothing. |
| Debug build, `CODE_SIGNING_ALLOWED=NO` | **Pass.** No new warnings; the final incremental build reports only the known AppIntents metadata warning. |

The table records the initial step 9 VM run. The review follow-up adds a dedicated
`LookCodexEndpointTests` harness for account, provider and endpoint refusal. `LookToolServerTests`
uses the shipped HTTP listener for authorization, non-loopback refusal, typed validation,
the ninth call, header and turn deadlines, peer close and listener shutdown. `LookTurnsTests`
drives the shipped Codex protocol with an offline fixture, a synthetic image and an injected
clipboard sink, including copies during cancelled and timed-out act turns and a hung suggest turn.
This does not validate the real Codex endpoint, personal MCP process and network isolation,
actual pasteboard/history, timings or on-disk traces on the owner's Mac.

## Phase L step 12: Look closeout (2026-11-30)

Devin VM: macOS 26.6.2 (25G83), arm64, Xcode 27.0 RC (27A266a), Dark mode, global
`AppleLanguages` set to `en-US`. The comparison is the post-v0.17.0 baseline above and the
step 11 tip `7cc870e2` (PR #24), not the original Phase 0 counts.

| Check | On the VM |
| --- | --- |
| `./Scripts/run-tests.sh` | 131 of 132 pass in 181 s initially and 151 s after review, including the strengthened Look cases. Only `NotesEditorTests` fails, as on plain upstream v0.17.0 (PR #19) and at step 11 |
| `./Scripts/lint.sh` | `✓ lint-clean`; 79 SwiftLint warnings, unchanged from v0.17.0/step 11 |
| Debug build, `CODE_SIGNING_ALLOWED=NO` | `BUILD SUCCEEDED`; only the two baseline AppIntents metadata warnings initially, no warnings on the incremental rerun after review |
| Model purity grep | No matches |
| Look strings | 75 distinct keys from the compiler's Look and changed-seam extractions, checked for all eight translations; no gaps or catalog changes |

The historical local-time-sensitive "8 o'clock" assertion in `LookTests` was removed with
`LookDetector` in step 6. It is not a caveat for this revision.

The offline `LookTurnsTests` fixture supplies hostile window metadata and a misleading
“Summarize this page” suggestion, then simulates hostile tool calls after that row is chosen.
The shipped listener refuses mail send, direct calendar save, shell, malformed copy/draft
arguments and an FTP URL with a host. The full HTTPS URL reaches the confirmation callback,
is declined, and the resulting receipt is ineligible for hand-over under the same predicate
the coordinator uses. `LookCoordinatorTests` separately checks that a declined receipt keeps
Look open; `LookToolServerTests` independently verifies that its call allowlist blocks a valid
call even when a handler exists for it. The synthetic image and local fixture do not measure
live model suggestions, inspect a real dialog, or establish actual personal MCP isolation.

The signed M3/macOS 27.2 checks are deferred and listed separately in the
[Look feature document](../features/look.md#checks-deferred-to-the-owners-mac). VM timings and
memory are not acceptance measurements. No runtime code, outbound permissions or payloads
changed in step 12.

## Upstream v0.19.1 trial merge (2026-12-06)

Trial from `026cf015`, upstream tag `01d99266`. Devin VM: macOS 26.6.2 (25G83), arm64,
Xcode 27.0 RC (27A266a), Dark mode, global `AppleLanguages` set to `en-US`.

| Check | Result and comparison |
| --- | --- |
| Unsigned Debug build | `** BUILD SUCCEEDED **`; one AppIntents metadata-extraction warning on the incremental build, the same warning class already recorded, and no compiler warnings |
| `./Scripts/run-tests.sh` | All 15 standalone fork harnesses passed in 71 s, and all 12 Node checks passed. Hosted Swift Testing ran 2,910 tests in 108 suites: 107 suites passed; only `NotesEditorTests` failed (26 issues). Exit 65. |
| `./Scripts/lint.sh` | `✓ lint-clean`, 5 warnings, the same five force-cast diagnostics as plain v0.19.1. Down from 79 at `026cf015` under SwiftLint 0.65.1: upstream disables `optional_data_string_conversion` (29 prior warnings), replaces the old harnesses and removes other reported style violations. The Model purity check is clean. |

Upstream replaced 117 standalone harness registrations with hosted Swift Testing; the previous
131/132 and new suite counts are not like-for-like. `NotesEditorTests` is still the sole failing
suite. An unsigned, targeted run of unmodified v0.19.1 also failed its Notes editor suite (55 tests,
26 issues), in the same mouse/selection tests. The tag does not fix this failure on the VM.

The fork Web Search and Homebrew coordinator harnesses pass, as do hosted `SharedStateMirrorTests`
and `HotKeyTests`. The Settings-to-main route was traced in source; no live UI round trip, signed
behavior, owner Mac checks or acceptance performance measurements were run.

## Repository

On 2026-11-13 the clone was arranged as `RISKS_AND_DECISIONS.md` section 4 describes. `upstream` is
`abue-ammar/tinycast`, with its push URL set to an invalid value so a push cannot reach it. `origin`
is `guysabban/tinycast`. Actions are disabled on the fork. `main` was fast-forwarded to
`upstream/main` (`ede02bf3`, then `6fa8ba12` in Phase 1 step 9), and `main` and
`universal-launcher` are pushed to `origin`.
