# Verification — 14 October 2026

Tested on an Apple Silicon Mac, macOS 26.6.2, Swift 6.3.2. All reported checks passed on the final implementation. Finite testing cannot establish that software is 100% bug free.

## Automated tests

- **94 core tests**, zero failures; the complete suite was verified in debug and release after file support. Covers URL validation, IDN and trailing-dot domains, equivalent IPv6 addresses, domain boundaries, source-app and path conditions, rule ordering, forced prompts, missing targets, private-window capabilities, remembered choices, lossless query cleanup, verified default-browser setup outcomes, outside-click defaults for older files, and persisting the disabled setting. File regressions cover arbitrary extensions, nonexistent files, exact filename characters, relative/home paths, bypassing cleanup, source rules, file authorities, and profile/private arguments.
- **2,000 generated query cases** check raw encoding, repeated query parameters, fragments, and conservative tracker removal.
- **6,000 queued requests** exercise FIFO order, duplicates, compaction, interleaved appends, and reuse after draining.
- **100 settings saves** verify every saved result decodes correctly. Tests also cover missing files, atomic persistence, damaged-file preservation, backup recovery, invalid rules, failed saves, duplicate rule IDs, and refusing future schemas.
- Chrome tests cover profile enumeration, natural ordering, malformed metadata, directory traversal rejection, profile switches, incognito arguments, and URLs passed as a single argument without a shell.

## Native and system checks

- **151 native smoke assertions**, zero failures in the latest run with the app already selected as default. Real AppKit windows and SwiftUI settings; injected browser launcher. Checks keyboard focus after macOS activation, number and arrow selection, Tab wrapping, Return, system-dispatched keyboard events, Escape, exact URL copying with clipboard restoration, private/background flags, remembered choices, failed launch recovery/retry, fallback when all browsers are hidden, a 25-link picker burst, and confirming that an already active default produces no system request or warning. Command regressions exercise modifier changes with the checkbox focused, restoring unchecked and manually checked states, resetting on new links, native Command-number key equivalents for all four destinations, persisted website rules, an invalid number, private/background combinations, reserved Copy/Settings shortcuts, and a Command-4 event dispatched through NSApplication. Outside-click regressions cover inside clicks, stale opening clicks, disabling the option, a posted mouse event through the real local monitor, forwarding the event to its original window, dismissing without opening/remembering, duplicate callbacks, right/middle clicks, paused queue work, retained FIFO order, a new link after dismissal, and selecting a browser with the option enabled. File checks exercise native URL events, queued files, Finder clipboard representations, pasted paths, Command selection without remembering, browser retry, restoring website controls, and keeping open errors out of Settings.
- **50 actual macOS URL deliveries** through `open -a`, all received and opened by the simulated launcher in order. Sender identity was unavailable for these command-line requests, as expected.
- **Six real browser handoffs**, all successful: Orion, Chrome, an installed Chrome profile, Safari, Chrome for Testing, and Chrome incognito. The incognito test page was additionally confirmed in Chrome's native UI. The handoff API/command succeeding does not independently verify the loaded page or account in every browser.
- Direct native mouse tests checked the picker layout, keyboard selection, rule editor, rejecting an empty rule, enabling profile-specific private routing, and saving a valid rule.
- Release bundle passes `codesign --verify --deep --strict`; Info.plist passes `plutil -lint`.

## Measured performance

These are observations on this Mac, not latency guarantees. No network work occurs in routing.

| Measurement | Result |
| --- | --- |
| Routing with 50 rules, 10,000 release samples | Median 13 µs; p95 16 µs; p99 23 µs |
| Warm picker display, final native smoke run | Median 3.6 ms; p95 7.9 ms |
| First picker display | 53 ms in the final run |
| Native startup to ready | 96–116 ms in final runs |
| Complete app bundle | About 1.2 MB |
| Installed app with Settings open, resident memory | About 105 MB, including native framework allocations |

Picker measurements time native view/window setup; they do not measure display scanout or human input. Browser handoff acceptance ranged from 27 to 387 ms in the real integration run, including a cold Safari launch. Browser startup and page load time are outside the picker engine.

## Issues found and resolved

- Cold-launch keyboard activation is asynchronous: activate the app, order the panel, and reassert key-window state after AppKit processes activation.
- Rebuilding native rows for every URL slowed repeated prompts: cache the complete destination models and reuse native views.
- Remembered choices could be persisted before a failed handoff: persist only after success.
- Rule controls could retain stale list indices: find current rules by ID and guard reorder bounds.
- A renamed browser/profile could retain a cached row title: invalidate views using the entire destination model.
- Corrupt settings with no usable backup could silently discard attempted UI edits: keep the file intact, explain read-only state, and keep failed rule saves in the editor.
- Cancellation and background selection restore the previous application's focus.
- Repeated default-browser requests are suppressed while macOS handles the first request.
- IPv6 hosts now support remembered choices and match equivalent compressed/expanded addresses.
- Host and path normalization are computed once per request, avoiding repeated Foundation work for each rule.
- The default setup button could show a raw macOS error even though both handlers already pointed to Browser Picker. Each scheme is now checked before requesting a change; actual state is verified after errors and no-op returns. Successful status clears setup guidance. Genuine failures offer the standard System Settings selection flow, with guidance confined to General.
- Eight setup regressions cover an already active app, an HTTP request updating both schemes, an error after successful changes, unchanged and partially changed defaults, no-op setters, separate scheme updates, and identifier casing/missing identity.
- Command-number shortcuts were blocked by the picker keyboard handler. They now open and remember the numbered browser. Holding Command visibly checks the remember control, changes the heading, and reveals Command-number badges. Releasing it restores the manual checkbox choice; focus changes refresh modifier state so the visual indication cannot stick after leaving the picker.
- Outside clicks now close the picker by default, with a persisted General preference. Local/global mouse observers exist only while the option is enabled and the picker is visible. Opening-click timestamps are ignored, clicks are not consumed, and closing does not restore focus over the clicked app. Pending prompts pause until resumed so an old asynchronous pump cannot immediately reopen the panel; remaining links stay available from the menu.

## Boundaries and remaining platform verification

The actual default-browser consent and launch-at-login consent flows are implemented with Apple's NSWorkspace and ServiceManagement APIs. The original tests preserved system preferences. After Browser Picker was selected as default, read-only diagnostics confirmed both installed handler paths and the native suite verified that Make Default does not repeat a system request or show a warning. Failed automatic requests offer System Settings → Desktop & Dock → Default web browser; consent and managed-policy restrictions still belong to macOS. Source-app rules require macOS to expose an identifiable sender. Private/profile routing for browsers without compatible Chromium metadata, browser extensions, universal-link interception, and online short-link expansion are outside the current implementation. Regular link routing now supports generic macOS browser apps.

The app and release downloads are ad-hoc signed. Universal release packaging, downloaded artifacts, and the live signed update feed are verified below. Apple notarization, native UI on other physical machines or older macOS releases, long-running soak tests, and every browser version are not verified. No unresolved failures were found in the tested scope.

## Documentation and website verification

The public documentation update was checked with another passing run of all **74 core tests** and **99 native smoke assertions**. The screenshot helper compiles separately from the shipped app and renders production AppKit/SwiftUI views with neutral example profiles and rules. Five screenshots were exported and visually inspected; user settings and Chrome profile metadata are not loaded by the helper.

The static project website was checked in the browser at **320, 390, 768, and 1280 pixel** viewport widths. No horizontal overflow or broken images were found. Screenshot mode switching, its pressed state and caption, install-command copy feedback, anchor navigation, FAQ disclosure, and keyboard focus were checked. No browser console errors were reported.

All local website assets, fragment targets, README/contributor links, and the synchronized MIT license copies passed validation. Eight repository URL cases covered standard project Pages paths, account-root Pages, custom-domain metadata, local previews, and invalid configuration. JavaScript syntax passed Node's parser. These checks were performed locally; publication details are in [docs/README.md](docs/README.md).

## Generic browser support

Discovery now uses registered HTTP/HTTPS handlers and HTML-viewing bundle metadata. Manually selected browser apps bypass the discovery heuristic. Bundle identities deduplicate installed copies, explicitly added locations take precedence, and existing browser/profile destination IDs are preserved. Known terminal forwarding handlers and Browser Picker copies are excluded.

The core suite now has **84 tests**, including unknown browser metadata, legacy HTML declarations, non-browser handlers, malformed metadata, Chromium profile-root validation, backwards-compatible manual-location persistence, and routing to an arbitrary browser. Native catalog checks cover unregistered app fixtures, duplicate copies, self-routing prevention, removal, persistence/reload, and actual Launch Services results. The picker also checks a 40-destination list, keyboard scrolling, screen bounds, and refreshing a visible picker when browser visibility changes. Native keyboard tests use deterministic destinations so they work independently of the machine's browser inventory.

Profile and private-window support use Chromium's documented `CrProductDirName` metadata and standard flags. These capabilities are available only when compatible metadata is present (with a fallback for older Chrome bundles). Regular routing uses NSWorkspace for every browser. Tests do not establish compatibility with every browser version or vendor's private-window implementation.

Final generic-support verification: **84 core tests passed in debug and release**, **120 native smoke assertions passed on the installed build**, and **six real browser handoffs succeeded** (the detected browser destinations plus Chrome incognito). The public-identifier build passed 116 native assertions; it skips the four already-default checks because the existing Mac's registration retains its installation identity. The installed app retained both HTTP and HTTPS defaults. Code signing passed after installation.

A scroll-layout regression initially clipped shortcut badges. The document view now constrains its width to the clip viewport; native checks assert row widths, keyboard visibility, selection preservation, and screen bounds. Updated screenshots show the complete badges. Browser visibility changes preserve the selected browser identity while refreshing an open picker.

The native harness injects initial/focus modifier snapshots, while modifier-change and key events are exercised through AppKit. This keeps synthetic keyboard expectations independent of ambient desktop event state. Browser launches disable running-app substitution so a manually selected app location is respected.

The final explicit-location launcher build repeated all **six real browser handoffs with zero failures** and passed **120 native smoke assertions with zero failures**.

## Local file support

Version 1.0.1 accepts file URLs without inspecting file contents, extension, or existence. The browser receives the original address. Files bypass web redirect and tracking processing. Source-app rules can match files; website rules cannot match a file URL's authority. The picker labels files and hides website remembering while retaining Command-number shortcuts.

The installed build passed **151 native assertions**; the public-identifier build passed 147, omitting the four already-default checks. **26 actual macOS file deliveries** covered a cold launch and a 25-file burst with mixed extensions, spaces, Unicode, and literal special characters. Incoming addresses and order matched simulated browser opens exactly.

Real handoffs succeeded for a local HTML fixture and a nonexistent file in **all six browser destinations** (regular browsers, a Chromium profile, and incognito). A missing-file check initially exposed Launch Services rejecting documents before their browser could handle them. Regular file handoffs now launch the selected app with a standard URL event. `scripts/test-file-handoffs.sh` verifies this transport end to end: a cold receiver and warm receiver received all **three exact addresses**, including an unknown extension and two nonexistent files. Browser handoff acceptance does not establish that a browser can render every file type.

Native testing also caught reuse of a pasteboard item during clipboard restoration in the harness. Restoration now creates fresh items from the saved representations. The final installed app passed code signing and retained both HTTP/HTTPS defaults; the user's settings file remained byte-for-byte unchanged.

## Release automation and v1.0.1

The release workflow completed successfully on GitHub Actions: all **14 release-version tests** passed, and all **94 core tests passed on each of Apple Silicon and Intel macOS runners**. Both apps were combined into a universal binary and signed after combination. The initial run caught incorrect `lipo` argument ordering; the corrected run succeeded and published the release. Failed builds created no release tag.

The published DMG, ZIP, and build metadata matched their SHA-256 checksums. The downloaded ZIP extracted into an app that passed strict code-signature verification, contained both `arm64` and `x86_64`, included the MIT license, and reported version **1.0.1**, build **4**, and the exact source commit recorded by tag `v1.0.1`. The actual downloaded app passed **147 native assertions** on the Apple Silicon Mac; the four already-default checks were correctly omitted for its public app identifier. The published disk image passed `hdiutil verify`.

Version regressions cover numeric tag ordering, reachable development tags, patch/minor/major resets, the first explicit release, rejecting malformed or unsafe tag text, preventing downgrades or moved tags, retrying an existing tag on the same commit, exact tag/checkout verification, source archives, nested repositories, environment overrides, and stamping metadata without changing the bundle identity. Resolving the next version after fetching `v1.0.1` produced **v1.0.2** without creating a tag.

The latest-release DMG URL returned HTTP 200. Website download buttons use that stable URL, with installation steps for dragging the app to Applications and explicit first-launch guidance for the non-notarized build. Static asset/anchor checks, JavaScript syntax, screenshot switching, layout, and browser error logs were checked for the revised page.

## Menu bar browser selection — 15 October 2026

The menu bar now uses the same selected destinations as the picker, including individual browser profiles. Visibility changes rebuild both immediately, and the Browsers settings heading describes both locations.

Ten native regressions inspect the real status menu and exercise its default-selection action. They cover initial ordering, deselecting a browser, independently deselecting a profile, retaining a selected profile while its browser is hidden, refreshing discovery, leaving just one profile selected, changing and marking the default, retaining Always ask, and restoring deselected entries. Before the fix, four filtering checks failed. The fixed public-identifier app passed **157 native assertions**, and all **94 core tests passed in release mode**. The existing picker selection-preservation check remains covered.

## Popup width — 15 October 2026

Long links could increase the window's Auto Layout fitting width beyond the screen. Reusing that window for a short link did not restore its original width. The content now has a required 432-point width, and headings, domains, URLs, and browser names truncate within the available space instead of expanding the window. The full URL remains available in its tooltip, accessibility label, and Copy link action.

Twenty-nine native assertions cover a short link, a long host and URL on a reused window, Command remembering, a long Unicode filename, a long browser error, returning to a short link, and a fresh window with an unusually long browser/profile name. They check window width, fitting width, row containment, screen bounds, and the complete accessible URL. The original layout failed **23** of these assertions; the fixed public-identifier app passed all **186 native assertions**. All **94 core tests passed in release mode**, and strict code-signature verification passed.

## Signed weekly updates — 15 October 2026

Sparkle 2.10.0 is pinned with its binary checksum and embedded framework. Checks use a static GitHub release feed weekly, with persisted scheduling across launches. Updates and the feed require Ed25519 verification; a feed-signature failure never expires into unsigned fallback. System profiling is disabled both by default and by the delegate. Manual check errors and no-update results appear in Updates settings without alerts. Downloaded updates install on quit; a requested restart waits for active and queued links.

All **94 core tests**, **27 release-tooling tests**, and **219 native assertions** passed. New native checks cover scheduling configuration, persisted preferences, disabled/malformed signing setup, suppressed system-profile data, offline/timeout/connection failures, no-alert window counts, compatible-version messaging, menu validation, and deferred installation. The actual incoming-link queue was checked with both an active picker and a 25-link burst. Strict code-signature verification passed with the embedded framework, and the screenshot exporter compiled and rendered all four settings tabs; the Updates layout was inspected.

`scripts/test-updater.py` passed **eight real update scenarios** on disposable applications over loopback HTTP: no newer version, HTTP 429, HTTP 503, malformed XML, a tampered signed feed, a tampered archive, a full install/relaunch, and background download followed by installation on normal quit. Failed scenarios preserved a digest of every original app file, directory, symlink, and executable mode. Relaunches after successful and failed checks made no additional requests while the weekly interval had not elapsed. The production appcast generator also generated and verified a signed feed, verified its ZIP against the embedded public key with CryptoKit, and rejected modified archive data.

These fixtures use a publicly documented RFC 8032 test key, never a production key. The installed user app, routing settings, and default web handlers were not changed. After maintainer approval, a dedicated production key was generated in macOS Keychain and transferred through standard input to the encrypted GitHub Actions secret; the protected temporary export was removed. Only the public key is committed. Release preflight refuses to create an updater-enabled release without the public key and encrypted Actions secret.

The first production release, **v1.0.2**, passed both macOS architecture builds and all 94 core tests on each runner. Downloaded checksums, disk-image integrity, universal architectures, metadata, strict code-signature verification, and the archive's production Ed25519 signature passed. A fresh publisher initially lacked Sparkle's signing tools; resolving the pinned dependency before packaging fixed this, and no tag was created by the failed run.

Downloaded native testing exposed a harness timing assumption with the release's macOS 15.5 SDK: its synthetic mouse event had not arrived within 50 ms. Real native UI clicks confirmed outside dismissal worked without opening a browser. The harness now waits for observable event delivery with a two-second timeout. A disposable build using the release SDK's compatibility markers passed all **219 checks** with that correction.

The final **v1.0.3** [release workflow](https://github.com/maxyurk/browser-picker/actions/runs/39011142952) passed on both architectures. Its actual published download passed **219 native checks with zero failures**, SHA-256 verification of every listed asset, disk-image verification, strict code-signature verification, universal architecture checks, source/version metadata checks, and CryptoKit verification of the update ZIP against the embedded production public key. A disposable Sparkle client using that key successfully fetched and verified the live signed GitHub feed. The installed user app was left in place and retained both HTTP and HTTPS defaults.

## Local-file routing rules (2026-10-19)

Local files can share a remembered browser across all extensions, folders, and file authorities, with optional path and source-app restrictions. Website matching remains separate. The core suite now has **106 tests**, all passing in release mode; the twelve added regressions cover URL preservation, web-link isolation, rule ordering, forced prompts, missing/private/profile targets, successful remember replacement, invalid choices without mutation, persistence, and migration of existing rules. Routing with 50 rules measured a median 12.7 µs and p95 13.2 µs on this Mac.

Settings migrate to schema 2 when saved, retaining existing rules. Older apps reject the version rather than misapplying a file-only rule as a source-app rule. The app compiles with the updated rule editor, picker text, shortcuts, and native assertions. Computer use, desktop UI tests, browser handoff tests, and screenshot generation were explicitly skipped at the user's request; no new native UI pass is claimed for this change.

The **v1.1.0** [release workflow](https://github.com/maxyurk/browser-picker/actions/runs/39232807338) passed all 106 core tests on Apple Silicon and Intel, plus 27 release-tooling tests. Downloaded release checks passed SHA-256 verification, disk-image integrity, strict code-signature verification, both architectures, exact source/version metadata, and the ZIP's production Ed25519 signature. The live feed matched the verified published feed. These checks did not launch an app or interact with the desktop.

## Browser completion crash and duplicate installation (2026-10-20)

The user's macOS crash reports identified a Swift concurrency trap in `BrowserLauncher.open`: Launch Services called a completion on a background queue, while the release SDK allowed Swift to infer main-actor isolation before the callback's explicit task hop. The crash happened after opening the browser and before saving the remembered choice. Browser workspace completions now have an explicit Sendable boundary; process completions and updater KVO callbacks also explicitly avoid inherited isolation before hopping to the main actor.

The new headless launcher harness exercises the actual launcher with an injected workspace that delivers callbacks on a background queue. All **115 checks passed** locally, covering web/file success and failure, exact file URL delivery, preserved background options, remembered-choice persistence and reloading, and 100 repeated completions. It opens no app, browser, or desktop UI. CI now runs this harness with Xcode 16.4 on both architectures so it covers the release SDK rather than only the local development SDK. The app build passed; desktop UI and real browser handoff tests remain skipped as requested.

The obsolete v1.0.1 copy was moved to Trash, the installer image was ejected, and stale development app registrations were removed. Launch Services then listed one Browser Picker for HTTP/HTTPS, pointing to `/Applications/Browser Picker.app`. The settings file remained byte-for-byte unchanged. The source installer now checks both Applications folders before creating a copy.

The **v1.1.1** [release workflow](https://github.com/maxyurk/browser-picker/actions/runs/39406648578) passed **106 core tests and 115 background-callback checks on both architectures**, plus 27 release-tooling tests. Downloaded artifacts passed checksum, disk-image, universal architecture, code-signature, source metadata, production archive signature, and live-feed verification. The exact published app was installed at `/Applications/Browser Picker.app` with a recoverable backup of v1.1.0. Settings stayed byte-for-byte unchanged during replacement; every original rule was retained. Both web defaults and HTML registration point to the current app, with one running copy. The restarted app remained healthy and produced no v1.1.1 crash report. No computer-use or desktop UI tests were performed; restarting the user's repaired app was a normal installation step.

## Wildcard website rules (2026-10-28)

Leading `*.` patterns match subdomains at any depth and exclude the bare hostname. Plain hostname and Include subdomains behavior are unchanged. Domain normalization preserves IDNA, case, and trailing-dot handling; actual URL host normalization remains strict. Matching uses a literal dot-boundary suffix comparison rather than regex compilation or network access.

All **116 core tests** and **115 headless callback checks** passed locally, and the macOS app built successfully. Ten new tests cover nested subdomains, root exclusion, lookalikes, international domains, malformed patterns, optional conditions, file-URL isolation, routing order/forced prompts, remembered-host precedence, and persistence/migration. Existing schema 1/2 settings migrate to schema 3 on save; older apps reject the new format instead of recovering an older backup that discards wildcard rules. The 50-rule routing benchmark measured a median 13.2 µs and p95 13.3 µs. Computer-use, desktop UI, screenshot, and real browser-handoff tests remain skipped as requested.

The **v1.2.0** [release workflow](https://github.com/maxyurk/browser-picker/actions/runs/40645512424) passed 116 core tests and 115 callback checks on both architectures, plus 27 release-tooling tests. The published downloads passed checksums, disk-image integrity, universal architecture, strict code-signature verification, exact source/version metadata, production archive-signature verification, and live-feed verification. The exact published app was installed at `/Applications/Browser Picker.app` with a recoverable rollback. Settings and existing rules stayed byte-for-byte unchanged, HTTP/HTTPS and HTML associations were preserved, and one healthy copy was running after the normal update restart. No desktop UI tests were run.

## Faster Chromium profile handoffs (2026-12-21)

Profile/private routing previously spawned `open -n`, making Launch Services start another Chromium instance even when the selected app was already running. The warm foreground path now executes the selected bundle's executable directly with the same validated profile, private-mode, and URL arguments. Chromium forwards the request to its existing process. Cold and background launches use `NSWorkspace.openApplication` with explicit arguments, activation behavior, and no running-app substitution; plain browser choices keep their existing native URL/file-event handling.

The command runner reports spawn failures, nonzero exits, signals, and bounded timeouts exactly once on the main actor. If Chrome quits between the running-app check and execution, the child can become the actual browser; completion observes that exact PID and bundle becoming ready instead of waiting for the browser to exit. Neither timeout nor readiness terminates a browser process. No automatic retry can open the same link twice after an ambiguous failure.

All **116 release-mode core tests**, **338 headless launcher checks**, and **27 release-tooling tests** passed locally with Swift 6.4.2 on macOS 27.2. Launcher checks cover warm/cold/background profile and private routes, unchanged plain-browser routing, exact Unicode/file/URL arguments including shell metacharacters, removed and invalid profiles, background errors, repeated requests, real CLI spawn/exit/signal failures, browser-startup races, timeout handling, preserving child processes, and single completion after later exits. CLI fixtures replace actual browsers; the real Process runner completed 30 tiny CLI handoffs in about 49 ms total. That figure measures fixture dispatch, not Chrome opening or page-load time. The core 50-rule routing median was 9.8 µs.

The build and test scripts explicitly select SwiftPM's native build system so existing packaging and module-layout assumptions continue to work with Swift 6.4's changed default. Computer-use, desktop UI, screenshots, and actual browser handoffs remain disabled at the user's request. Visible bounce/focus behavior and end-to-end latency therefore remain unmeasured for this change.

The **v1.2.1** [release workflow](https://github.com/maxyurk/browser-picker/actions/runs/50755664106) passed all 116 core tests and 338 launcher checks on both architectures, plus 27 release-tooling tests. The app and documentation helper compiled locally; the helper was not run. The published DMG/ZIP, checksums, universal binary, strict code signature, source/version metadata, production archive signature, and live signed feed all passed verification. The exact published build 22 was installed at `/Applications/Browser Picker.app`, with v1.2.0 and a private settings snapshot retained for rollback. Settings and all existing rules stayed byte-for-byte unchanged through the restart. HTTP, HTTPS, and HTML defaults still point to the installed app; stale archived development registrations were removed, and one healthy installed copy was running after startup. No browser handoff or desktop UI test was performed.
