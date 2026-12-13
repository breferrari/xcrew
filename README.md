<!-- The images are breferrari/xcrew-assets at 86181c830a76ac26555b8cb2f8d86686ed55ae8e (v0.2.0). To change one, see CONTRIBUTING.md. -->
<div align="center">

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/banner-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/banner.png">
  <img src="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/banner.png" alt="Xcrew: a brushed-steel screw with a copper-orange X in its head" width="100%">
</picture>

### Your **Xcode** crew inside **Claude Code**.

**Three MCP servers working as one, with live build progress and test reports Claude can act on.**

[![ci](https://img.shields.io/github/actions/workflow/status/breferrari/xcrew/ci.yml?branch=main&event=push&style=for-the-badge&label=ci&labelColor=0d1117)](https://github.com/breferrari/xcrew/actions/workflows/ci.yml) [![canary](https://img.shields.io/github/actions/workflow/status/breferrari/xcrew/canary.yml?branch=main&style=for-the-badge&label=canary&labelColor=0d1117)](https://github.com/breferrari/xcrew/actions/workflows/canary.yml) [![swift](https://img.shields.io/badge/swift-6.2%2B-f85149?style=for-the-badge&logo=swift&logoColor=white&labelColor=0d1117)](Package.swift) [![xcode](https://img.shields.io/badge/xcode-26.3%2B-39c5cf?style=for-the-badge&logo=xcode&logoColor=white&labelColor=0d1117)](https://developer.apple.com/xcode/) [![macos](https://img.shields.io/badge/macos-26%2B-8b949e?style=for-the-badge&logo=apple&logoColor=white&labelColor=0d1117)](#quick-start)

</div>

---

Claude Code can build, test and preview Apple apps through Apple's Xcode MCP and MobileBuildMCP, and read Apple's docs through Sosumi. On their own, the three overlap, misroute and bury Claude in output. **Xcrew turns them into one setup, and adds what none of them has.**

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/band-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/band.png">
  <img src="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/band.png" alt="The line above Claude Code's prompt: a test run with its elapsed time, a gauge and the phase; then a passing run, a failing run and a failed build, each against its usual time" width="100%">
</picture>

| | On their own | With Xcrew |
| --- | --- | --- |
| **Setup** | Three servers to install and register; Claude can pick the wrong one | One install; every session knows which server does what |
| **A build or test run** | A spinner until it ends | [Live progress](#builds-and-tests-you-can-watch): time, a gauge against the usual, the phase |
| **A failing 961-test run** | ~80,000 characters, cut short by Claude Code | [~1,000 characters](#test-results-claude-can-act-on): the failures and the summary |
| **Where a test failed** | Not reported on parallel simulators | The file's absolute path and line |
| **A crash** | The test's name | The exception and the crashed thread's top frames |
| **`XcodeWrite` in a Tuist or XcodeGen project** | Re-saves the whole generated `.pbxproj` | [You're asked first](#a-guard-for-generated-projects); otherwise Claude writes the file itself |
| **An edit to a generated file** | Lost on the next generate | You're asked first, with the manifest to edit instead |
| **A build after a manifest edit** | Builds the project as it was, with errors that don't say why | [Refused once](#a-guard-for-generated-projects), with the generate command to run first |

**Why three servers?** None of them covers everything on its own:

- **MobileBuildMCP** builds and tests with its own DerivedData, so it never touches your Xcode window, and adds coverage, simulators and LLDB.
- **The Xcode MCP** has Xcode's real build settings, for one file's errors, SwiftUI previews and physical devices.
- **Sosumi** answers documentation questions briefly, with each API's minimum OS version.

[docs/findings.md](docs/findings.md) has the measurements.

Works in any Apple-platform project: plain Xcode, Tuist or XcodeGen. [Install it in two minutes ↓](#quick-start)

## Quick start

You need macOS 26 or later, Xcode 26.3 or later, [Homebrew](https://brew.sh) and [Claude Code](https://claude.com/claude-code) 2.1.333 or later. With Xcode 26, the Xcode MCP works while your project is open in Xcode; Xcode 27 also runs it with Xcode closed.

1. **Install the plugin** in your project. Use project or local scope, since its servers are only useful in Apple-platform projects:

   ```sh
   claude plugin marketplace add breferrari/xcrew
   claude plugin install xcrew@breferrari --scope project   # or --scope local: this project, only you
   ```

2. **Prepare the Mac**, once:

   ```sh
   brew install getsentry/xcodebuildmcp/mobilebuildmcp
   sudo xcrun mcp-server enable   # on Xcode 27 or later
   ```

3. **Restart Claude Code** in your project and run `/xcrew:setup`. The first run builds Xcrew's small Swift CLI, 10 to 20 seconds, once per version.

4. **Approve Claude Code in Xcode's dialog** the first time Claude calls the Xcode MCP.

With the [mcs CLI](https://github.com/mcs-cli/mcs) 2026.10.30 or later, `mcs pack add breferrari/xcrew --ref stable && mcs sync` installs the plugin and MobileBuildMCP and asks which workspace to build; a project the pack set up before switches to `xcrew@breferrari` after `mcs pack update xcrew && mcs sync`. On Xcode 27 or later, run `sudo xcrun mcp-server enable`. Then run `/xcrew:setup` once in Claude Code, which picks the schemes and simulators: mcs shows none of setup's own messages.

## What you get

### Builds and tests you can watch

A line above the prompt follows every build and test:

- **While it runs:** elapsed time, a gauge against how long that scheme and test selection usually take, and the phase (`compiling Payments`, `testing 431 of 959`).
- **When it ends:** the outcome, compared with recent runs, and what failed.
- **A long run** also sends a notification.
- **A run a subagent started** carries its description, on the line and on its row in the transcript: `· by "Fix login tests"`.
- **Runs in other worktrees** show on a line of their own under it, behind a dim label: `elsewhere: feature · test_sim · testing 120 of 959`.
- **Where the line can't draw**, such as VS Code, the status line counts and a toast reports the outcome.

The [image at the top](#your-xcode-crew-inside-claude-code) shows all four states.

### Test results Claude can act on

A MobileBuildMCP result for a failing run of a large suite runs to about 80,000 characters, mostly passing tests. Claude gets the short version:

- **Failures**, each with its file and line, read from the run's result bundle, since xcodebuild logs none for tests on parallel simulators.
- **A crash's exception and top frames**, from the crash log the result bundle attaches.
- **A failed test's images**: a snapshot test's reference, failing render and difference, or a UI test's screenshots, saved where Claude can open them and listed under the test, a few at most. A reference is re-recorded only when you agree the new render is right.
- **Skipped tests with their reasons**, and **expected failures** that MobileBuildMCP's counts leave out.
- **A warning when a filter matched no tests**, which MobileBuildMCP reports as a success.
- **Flaky or real**: a test repeated with `-test-iterations` comes back with a verdict for each test. It's flaky when it failed some runs and passed others. One that failed every run is said to have failed all of them, as a few runs can't tell a real failure from a test that fails most of the time.
- **Warnings in lines your branch changed**, named apart from the rest of a build's warnings.
- **The changed lines a test run didn't run**, from its coverage, on a run with coverage on.
- **The second full run**: when a scope's whole suite runs a second time in a session and the change can break fewer tests than the suite, Claude is sent to them.
- **A build that failed because of the Mac**, not the code, such as a corrupt module cache or a simulator that's gone: the cause, and the fix to run, named but never run. A failure the Mac doesn't explain gets no such note.
- **Compile errors counted once.**
- **Passing tests left out**, with the full list a file read away.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/test-result-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/test-result.png">
  <img src="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/test-result.png" alt="What Claude reads from a failing test run: two failures, one with its file and line, one a crash with its exception and top frames; a skipped test with its reason; and the summary" width="100%">
</picture>

### The last failures beside the chat

After a failing run, the line above the prompt ends with `/xcrew failures`, or the toast does where that line can't draw. It opens the failures pane, with every failing test and compile error of the last failing run, led by the Mac's cause and its fix when `xcrew why` found one, as Claude read it.

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/failures-pane-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/failures-pane.png">
  <img src="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/failures-pane.png" alt="The failures pane beside the chat, listing each failing test with its file, line and message" width="100%">
</picture>

### Commands

#### In the chat

You need only `/xcrew:setup`, once. Everything else runs on its own, or is here for when you want to look.

**Setting up**

| Command | What it does |
| --- | --- |
| `/xcrew:setup` | Writes MobileBuildMCP's profiles to `.mobilebuildmcp/config.yaml`, kept out of git ([details](#configuration)) |
| `/xcrew setup` | The same as a form in a pane: pick the container, the app, UI-test and unit-test schemes, the bundle ID, installed simulators, the debugger backend and, in git, whether to keep only the newest test run's own bundle, then write. It shows what each scheme builds and how many test targets it runs, and marks a simulator with two displays |

**Around a run**

| Command | What it does |
| --- | --- |
| `/xcrew failures` | Opens the failures pane, with every failing test and compile error of the last failing run, led by the Mac's cause when `xcrew why` found one. After a failing run the line above the prompt ends with `/xcrew failures`, or the toast does where that line can't draw |
| `/xcrew close` | Closes the failures pane |
| `/xcrew timings` | Lists the build, test and run calls that waited a second or more before they reached their server, with how long each step before the call took |
| `/xcrew ledger` | The tests seen failing and then passing on the branch checked out, each with the run where it failed and the run that passed it, and those still failing. Claude reads the same through a tool of the mod's, for a pull request's test plan |
| `/xcrew flaky` | The tests the ledger marks flaky on the branch checked out, each with how many of its runs failed and the repeated run that found it flaky, and how many of the passes in a row it needs it has: enough that, failing at any rate its runs allow, it would pass them all under 5% of the time |
| `/xcrew evidence` | The branch's evidence for a pull request: the tests it took from red to green, with their failing run's images, those still red, and the coverage and warnings of the lines it changed, as a block to paste into the pull request. The images come after it, for you to attach or leave out; their paths never go in the block. Claude can offer you the same when it writes a pull request's body |
| `/xcrew history` | Each tool's usual duration and its passed and failed runs, per scheme, with the scheme's test selections under it; lines no run has updated for weeks are dropped |

**When something's off**

| Command | What it does |
| --- | --- |
| `/xcrew doctor` | The doctor's report, with the fix for anything wrong |
| `/xcrew xcode` | Which Xcode is which: those installed, the selected one, the project's pin, CI's, and the one open |

The `/xcrew` commands answer without a turn for Claude.

#### The CLI

`xcrew` is the command-line tool the plugin ships. Claude, the mod and the skills run it, and in Claude Code you run any of its commands after `/xcrew`, as in `/xcrew affected`; Claude reads what it prints.

| Command | What it does |
| --- | --- |
| `xcrew affected` | The tests your branch's changes can break |
| `xcrew concurrency` | A build's Swift concurrency diagnostics by compiler group and module, from its log |
| `xcrew graph` | The project's modules counted, and where each import of one in your own sources lands; `--owner` names the targets that build a file |
| `xcrew why` | Why the last build failed, when the cause is this Mac rather than the code, and the fix |
| `xcrew xcode-skills` | Copies the agent skills your Xcode ships into the project |

### The right server for each job

Every session in an Apple-platform project starts with this routing, plus anything the project or Mac still lacks:

| Job | Server | Why |
| --- | --- | --- |
| Build, test, coverage, simulators, UI automation, LLDB | MobileBuildMCP | Runs `xcodebuild` with its own DerivedData, so it never fights Xcode's; switchable profiles; test filtering |
| One file's compile errors, SwiftUI previews, code snippets, crash logs, physical devices | Xcode MCP | Uses Xcode's real build settings, which a plain language server can't read in an Xcode project |
| Apple documentation | Sosumi | Short results with each API's minimum OS version |
| Writing files | Claude's own tools | `XcodeWrite` rewrites the whole project file; in a generated project you're asked first |

- **When MobileBuildMCP isn't usable**, because it's missing or older than Xcrew needs, the session sends builds to the Xcode MCP's `BuildProject` and tests to `RunAllTests`. They work through the open Xcode, its active scheme and its own DerivedData, and Claude tells you once what's lost meanwhile: coverage, simulator control, UI automation and LLDB.
- **Simulators already booted** are named at the start, so Claude reuses one rather than booting another.
- **A card at session start:** each conversation starts with a short card in Claude's context: the tests still failing on the branch, flaky ones marked, and, when a full test run is slow, the selections run before. It's built from what Xcrew already recorded, sent once per conversation, and kept to a few lines.

[docs/findings.md](docs/findings.md) has the evidence behind each choice, and what was tried and rejected.

### A guard for generated projects

- **In a Tuist or XcodeGen project:** the Xcode MCP's `XcodeWrite` re-saves the whole generated `.pbxproj`, so Xcrew asks you before it runs, and points Claude at its own Write tool if you say no.
- **Edits to what a generator writes:** before Claude edits a file inside a generated `.xcodeproj` or `.xcworkspace`, or in Tuist's `Derived` folder, Xcrew asks you: the next generate overwrites the edit. Say no, and Claude is told to edit the manifest instead, named, and the generate command to run. Where nobody can be asked, as in `claude -p`, the edit is refused with that reason.
- **In a classic Xcode project:** it stays allowed, since that's how a new file joins its target.
- **After Claude edits a manifest** (`Project.swift`, `Tuist.swift`, `project.yml` and the like): the next build or test, or a run that builds first, is refused once, with the command that regenerates the project, such as `tuist generate --no-open`. Once that command succeeds, builds run again. If you generated in your own terminal, the next attempt goes through.

### Setup and doctor

- **`/xcrew:setup`** writes MobileBuildMCP's per-project profiles from your schemes and installed simulators.
- **`/xcrew doctor`** checks what xcrew can't run without, its installation and the toolchain, and prints the fix for anything wrong. It walks no disk and reaches no network, and runs at session start, after setup and when you ask. What it doesn't check is said where it explains something: on the failed build it may have caused, in `xcrew space`, or by setup.
- **Anything wrong** shows in the line above the prompt: a failing check or a warning until the doctor next runs and finds it fixed. The doctor runs at session start, after setup, on `/xcrew doctor`, and on the first prompt after a `/clear`, `/resume` or compaction; while it has something on the line, also when a build or test ends and after a generate run from Claude's shell, either of which may have fixed it. A workspace the project generates that isn't generated in this checkout yet shows only in `xcrew doctor`, as Claude or the project's own hook usually generates it within a minute. Which Xcode builds is your own choice, so a pinned Xcode that isn't the one building shows only in `xcrew doctor`, and, once a session, in the notes of a build or test that fails with an error another SDK or toolchain gives, as a possible cause. When setup or `mcs sync` changed the config after MobileBuildMCP started, the line asks you to restart Claude Code until you do. After an update reached xcrew, it says Claude still has the earlier version's rules until the doctor finds them current, as after a restart, after any failing check, and a finished build or test shows over it.
- **`/xcrew xcode`** says which Xcode is which: those installed, the selected one, the project's `.xcode-version` pin, CI's, and the one open. A pinned Xcode is the one MobileBuildMCP builds and tests with.
- **`/xcrew xcode-skills`** copies the agent skills your Xcode ships (SwiftUI, accessibility, device interaction) into the project. Run it again after an Xcode update.
- **`xcrew space`** shows what MobileBuildMCP and Xcode keep on this Mac: this project's MobileBuildMCP storage, its total and the class that takes the most, and any left by a project that's gone, Xcode's DerivedData by the workspace it served, simulator runtimes and devices, the simulators `setup --worktree` made that a removed worktree left behind, and the installed Xcodes, each with the command that would reclaim it. It deletes nothing, never offers the selected or pinned Xcode or your archives, and runs only when you ask.
- **`xcrew plans`** lists every test plan the project's schemes name that runs each test under several configurations, with the schemes that run it by default and those that name it besides their own. The session briefing names every plan run by default with its configurations, counts each one's schemes and points here for their names; a test run that ran no tests names its plan's schemes.
- **`xcrew affected`** lists the tests your branch's changes can break: the test targets of every target that owns a changed file or depends on one, at any depth, as the project declares them. When a change touches what it can't read (the project file, a scheme, an `.xcconfig`, a package or a manifest), it says to run everything, and why. It also names the shared schemes that test only those targets, such as a module's own scheme, since `-only-testing:` on a scheme that tests every module still builds them all; when the change reaches most of the suite, it names the one scheme that tests all of it instead. Claude can ask it too, through a tool of the mod's.
- **`xcrew concurrency`** counts a build's Swift concurrency diagnostics by the compiler's own group (`SendableClosureCaptures`, `MutableGlobalVariable`…), with each group's title from your Xcode's docs, and by module. It says how many are in lines your branch changed (`--changed` keeps only those), and how many carry no group. It reads MobileBuildMCP's newest build log for the project, or `--log <file>`, each diagnostic once however often the log repeats it.
  After a build whose log holds many of them, Claude reads their count in one note, once per scheme a session and again when it rises by a share the mod sets.
- **`xcrew graph`** counts the project's modules as its projects declare them, and places each import of one in your own sources: on a direct dependency, on one reached only through others, on a module it doesn't depend on at all, or on one that depends on it. It states each as a fact, and lists those that aren't on a direct dependency. Other projects' code, such as the packages Tuist checks out under `Tuist/.build`, is counted, not audited. `--owner <file>` names the targets that build a file, and `--json` gives the whole graph, each module's dependencies and tests included.

```
ok    mobilebuildmcp/version             version 2.7.1
ok    mobilebuildmcp/no-legacy-binary    none
ok    mobilebuildmcp/project-config      .mobilebuildmcp/config.yaml
ok    mobilebuildmcp/config-loaded       loaded at its start
ok    mobilebuildmcp/simulators          iPhone 17
ok    xcode-mcp/headless-enabled         enabled
ok    xcode-mcp/handshake                a new Xcode MCP bridge answers: xcode-tools 25464
ok    xcode/pin                          Xcode 27.2, at /Applications/Xcode-27.2.app
warn  xcode-mcp/claude-approved          not approved yet: have Claude call XcodeOpenWorkspace, then allow it in Xcode's dialog
ok    xcrew/briefing-current             the running xcrew's
ok    xcrew/mod-loaded                   reported in this session
```

## How it works

<picture>
  <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/architecture-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/architecture.png">
  <img src="https://raw.githubusercontent.com/breferrari/xcrew-assets/86181c830a76ac26555b8cb2f8d86686ed55ae8e/architecture.png" alt="Claude Code loads the plugin's four pieces: the manifest starts the three MCP servers; the session hook, the mod and the skills call the Swift CLI, which the mcs techpack calls too" width="100%">
</picture>

| Piece | What it does |
| --- | --- |
| MCP servers | MobileBuildMCP (started in your project, telemetry off, with the project's pinned Xcode), the Xcode MCP (`xcrun mcpbridge`), Sosumi |
| Session briefing | The routing rules in [`context/routing.md`](context/routing.md), plus what this project or Mac still lacks, the pinned Xcode, the simulators booted, the test plans that run each test under several configurations, and where builds go when MobileBuildMCP isn't usable; silent outside Apple-platform projects. `xcrew hook` writes it |
| Mod | The live line above the prompt, the failures pane, the project card, the `XcodeWrite` and generated-file guards and a note in `XcodeWrite`'s description (in generated projects), the refusal of a build after a manifest edit, the `/xcrew` command, and the `affected`, ledger, `look` and `evidence` tools Claude asks. It hands each result to the CLI and passes on what the CLI makes of it |
| Skills | `/xcrew:setup`, and `xcrew:reference`, which Claude loads when something fails (it isn't in the `/` menu) |
| CLI | `xcrew setup`, `doctor`, `xcode`, `affected`, `graph`, `concurrency`, `why`, `look`, `plans`, `space`, `worktree`, `xcode-skills`, which you run after `/xcrew` and Claude by its path in the plugin's `libexec/`; `report`, `note`, `session`, `phase`, `runs` and `project`, which read the servers' output and the project for the mod and the skills, `card`, which keeps the mod's project card for the session-start hook, `flaky`, which works out the ledger's flaky marks after a repeated run, `gone`, which tells the mod which checkouts it kept runs for are gone, `tidy`, which drops the older test runs' own bundles after each run once setup chose to, and `evidence`, which writes a pull request's evidence from the mod's ledger |

- **One implementation.** All logic lives in one dependency-free Swift package; the plugin, the mod and mcs call its CLI.
- **No drift.** `Tests/ManifestTests` fails when an install path disagrees with the CLI.
- **Organizations that allow only their own mods.** The servers, the session briefing and the skills still load. The mod doesn't, so the line above the prompt, shortened results, the build guard and the notes on tools go; Claude Code names that refusal below the prompt.
- **More:** [docs/architecture.md](docs/architecture.md) walks through the layout.

## Reference

### Configuration

- **Profiles:** `.mobilebuildmcp/config.yaml` holds `unit` for the scheme that runs your unit tests, which setup finds itself, plus `app` and `ui` for your app and UI-test schemes: `/xcrew:setup` picks those from your schemes and asks you to confirm, and `xcrew setup` takes them as `--app-scheme` and `--ui-scheme`. Each has its scheme and simulator, so it can build as soon as it's active. `--debugger-backend lldb-cli` writes MobileBuildMCP's CLI debugger backend, which runs LLDB commands such as `expr`, and later runs of setup keep it. `--finished-test-bundles drop` keeps only the newest finished test run's own MobileBuildMCP test products: MobileBuildMCP copies several gigabytes per run and keeps them for days, though only the newest, which its result names, is one a later call may run from. The mod deletes the older ones after each test run, in this checkout only, and never touches a run still going or a `build_sim` bundle another call may run from. It's recorded in the repository's git folder for every checkout, later runs of setup keep it, and `keep` turns it off.
  - Rerun `/xcrew:setup`, or pick them in the form `/xcrew setup` opens, to change them.
  - A config Xcrew didn't write, or whose tool groups or server settings you edited, is left alone, unless you tell `/xcrew:setup` to replace it, which keeps a backup. Session defaults MobileBuildMCP saved into it since are rewritten without asking, keeping your active profile, and the old config is kept as a backup beside it. A profile MobileBuildMCP saved isn't carried into setup's profiles. Backups aren't removed.
  - Its paths are written from the project root, so a copy in another worktree builds that worktree. It still names this Mac's simulators by ID, and MobileBuildMCP may keep DerivedData beside it, so setup keeps `.mobilebuildmcp/` out of git through `.git/info/exclude`.
- **Your own server entries:** Claude Code prefers your `xcode` and `MobileBuildMCP` entries over the plugin's. Remove yours with `claude mcp remove <name>`, or keep them: the mod works with either.

### Troubleshooting

Run `/xcrew doctor` first; every line that isn't `ok` names its fix. Beyond that:

| Symptom | Cause | Fix |
| --- | --- | --- |
| Every Xcode MCP call fails with "not approved" | Xcode asks once per agent | Have Claude call `XcodeOpenWorkspace`; allow it in Xcode's dialog |
| MobileBuildMCP has only simulator tools | No `.mobilebuildmcp/config.yaml` in the project, or it was written after MobileBuildMCP started | `/xcrew:setup`, then restart Claude Code for the tool groups; builds and tests take setup's profiles at once |
| `No such module 'UIKit'` from SourceKit | Claude Code's language server can't read Xcode projects | Ignore it; the Xcode MCP's diagnostics are the real ones |
| A build fails with "produced malformed response" | Usually a macro plugin macOS killed. Tuist before 4.203 generated a phase that overwrites plugins in place | Upgrade Tuist to 4.203 or later and regenerate. Until then, clean the build folder and rebuild |
| A session starts with an `xcrew: building the CLI` error | The Swift toolchain is older than 6.2, or Xcode's command-line tools aren't selected | `xcode-select -p` should point into Xcode 27; `sudo xcode-select -s /Applications/Xcode.app` |
| A hand edit to `.mobilebuildmcp/config.yaml` seems ignored | MobileBuildMCP reads it only when it starts, and xcrew can't tell your edit from MobileBuildMCP saving its own defaults | Restart Claude Code |
| `project-config` warns the config points at a missing workspace | The project moved or the workspace was renamed | `/xcrew:setup` |

### Updating and removing

**Updating**

Installs follow the `stable` branch, which moves only when a version is released, so updates arrive with each release, not with each change merged.

- **Automatically:** `/plugin` → **Marketplaces** → `breferrari` → **Enable auto-update**. Claude Code leaves it off for marketplaces like this one.
- **By hand:** `claude plugin marketplace update breferrari && claude plugin update xcrew@breferrari`.
- **With the mcs CLI:** mcs turns on auto-update for the `breferrari` marketplace when it adds it; a marketplace you had already added keeps your setting. `mcs update` also moves the plugin to the latest release.
- After an update, the CLI rebuilds once for the new version.

**Removing**

1. `/plugin uninstall xcrew@breferrari`, or remove the pack with the mcs CLI.
2. Optionally, `rm -rf .mobilebuildmcp` in each project (and its line in `.git/info/exclude`), `rm -rf ~/Library/Caches/xcrew`, and `brew uninstall mobilebuildmcp`.
3. To revoke Claude Code's access to Xcode: find its id in `xcrun mcp-server status`, then `sudo xcrun mcp-server deny <id>`. `sudo xcrun mcp-server disable` turns headless mode off.

### Privacy

Everything Xcrew reads, runs, changes and sends on your Mac. Nothing in it reads a token, a key or a password, and it never runs anything with `sudo`: the one `sudo` command, in *Quick start*, is yours to run.

**The mod**, which runs inside Claude Code:

| | |
| --- | --- |
| **Reads** | Every tool call Claude makes, with its arguments and result, and for one a subagent makes, that subagent's own description, because it hooks `tool.call`. It acts only on the Xcode MCP's and MobileBuildMCP's tools by their names, on Write and Edit calls to a file a generator reads or writes, and on Bash commands that run setup or a generate, and passes every other call on untouched. It keeps, in Claude Code's own store, each build, test and run's recent durations, by the repository it ran in, with the failed runs' durations kept apart and when each last ran, how many tests each test run ran, the build of the Xcode it last ran with, and whether its server writes a log to follow, and each branch's red-to-green ledger of tests, with flaky tests marked, dropped once no run has written it for weeks. For the session only, it keeps the run in progress, the runs going in the project's other worktrees, the last failing run's failures, how many whole-suite runs each scope has had, the doctor's latest problems, which build of the CLI to run, each build or test result's row, the generate command a manifest edit is waiting on, with the app's generate time as the edit read it, whether a build or test has looked for a scheme to build with, the setup form's choices and picks, and whether Claude has yet to be told the form wrote a config |
| **Hooks** | `tool.check`: the refusal of a build after a manifest edit, decided after the project's own pre-build hooks ran. `tool.run`: a note of each call to the Xcode MCP's or MobileBuildMCP's tools that Claude Code let run, so a build or test refused anywhere before it, by a hook, a permission rule or you at the prompt, isn't kept as a failed run. `tool.call`: Claude Code's own result put back for a call refused elsewhere, the `XcodeWrite` guard, the question before an edit to a generated file, the line after a build that ran without a generate, the `affected`, ledger, `look` and `evidence` tools' answers, timing for builds, tests and runs, and, after a setup or generate command in Bash, a look for problems and whether the project is up to date. `tool.describe`: the guard's line in `XcodeWrite`'s description. `ui.render`: the line above the prompt, the failures pane, and the row a build or test result shows in the transcript. `command.run`: `/xcrew`. `prompt.submit`: hands Claude the setup fact once after a config write, and reads the other worktrees' runs for the line above the prompt. The doctor is asked here only on the first prompt after a `/clear`, `/resume` or compaction: otherwise it runs at session start, after setup and on `/xcrew doctor`. `session.start`: registers `/xcrew` and the ledger, `affected`, `look` and `evidence` tools Claude reads, saves the project card through the CLI, which it also saves after each run, and asks the doctor what's missing. `session.end`: after a `/clear` or `/resume`, forgets what the old conversation was told, so the pin and the doctor's warnings are named again. `session.compact`: after the main conversation's compaction, which briefs Claude again, has the next prompt ask the doctor |
| **Changes** | In a Tuist or XcodeGen project, it holds `XcodeWrite`, also when MobileBuildMCP forwards it, and Write or Edit of a file the generator writes, to ask you, and refuses the call if you say no or nobody can be asked; it says so in `XcodeWrite`'s description. After Claude edits a manifest, it refuses the next build or test, or a run that builds first, once, and adds a line to the edit's result naming the generate command. After a build or test call, Claude reads the CLI's shorter result and notes in place of the server's. A build or test call moved to the background shows as neither passed nor failed until its task ends, and is never timed or recorded. With the conversation's first MobileBuildMCP build or test, while MobileBuildMCP has no scheme to build with, it adds a line saying `/xcrew:setup` can be offered. After each run and at session start, it saves a short card through the CLI, which adds it to Claude's context at the start of each conversation: the tests still failing on the branch and, when a full test run is slow, the selections run before, from its own store, and how old they are. Nothing else |
| **Shows** | The line above the prompt, the failures pane, a row with each build or test result, a toast or the status line where the line can't draw, and a notification after a long run |
| **Starts** | Only Xcrew's CLI: `libexec/xcrew`, or the build it names |
| **Sends** | Nothing. The mod makes no network request |

**The CLI**, which the mod, the session hook, the skills, the MobileBuildMCP launcher and mcs run:

| | |
| --- | --- |
| **Builds** | Itself, from this repository's Swift source, with `swift build` into `~/Library/Caches/xcrew`, on first use. It has no dependencies, so the build needs no network |
| **Starts** | `xcrun`, to list simulators (`simctl`), check the Xcode MCP (`mcp-server status`), read a test run's result bundle (`xcresulttool`) and its coverage (`xccov`), and find the skills Xcode ships (`mcpbridge`). `defaults`, in setup, to read whether Xcode accepts unsigned agents. `git`, to find `.git/info/exclude`, to name the branch or commit checked out, for the ledger, to list what the branch changed since it left the main branch (`merge-base`, `diff`), for affected tests and for warnings and coverage in changed lines. `mdfind` (Spotlight) and `xcode-select -p`, to find the installed Xcodes and the selected one. `ps` and `lsof`, to find the MobileBuildMCP serving this project, when it started, whether Xcode started it, and the open Xcode. `whoami`, to find Xcode's saved state for your account, as MobileBuildMCP does. `pgrep`, to see whether any simulator runs before listing the booted ones. `plutil`, to read how many displays a simulator has. `mobilebuildmcp --version`, for the doctor's check. `sysctl`, for how many performance cores the Mac has, to read a test run's coverage that many at once. `mobilebuildmcp purge --report`, for every workspace in `xcrew space`, never at session start. For `xcrew space` only, when you run it: `xcrun simctl runtime list` and `list devices`, `du` and `mdls` (Spotlight), to size what MobileBuildMCP and Xcode keep; it deletes nothing. |
| **Reads** | MobileBuildMCP's run logs, a failing or skipped test run's result bundle and a test run's coverage, `.mobilebuildmcp/config.yaml`, your project's manifests and Xcode project files, to tell what kind of project it is, its `.xcode-version` and CI workflows, each installed Xcode's version from its bundle, and, when Xcode started MobileBuildMCP, the scheme selected in Xcode's saved state for the workspace (`UserInterfaceState.xcuserstate`) |
| **Writes** | In `xcrew setup`: `.mobilebuildmcp/config.yaml`, with `--worktree` a record of the simulators it made, by id and worktree, in the repository's git folder (`xcrew/worktree-simulators`), a `.xcrew-managed` marker beside it with the config's fingerprint, a `.xcrew-server` marker with the fingerprint of the part only a restart loads, a dated backup of any config it replaces that differs from what it last wrote, and a line in `.git/info/exclude`. A linked worktree's session does the same as `xcrew setup --worktree` on its own, the config before MobileBuildMCP starts, with a `.xcrew-copied` marker beside it, and simulators of its own just after, when the main checkout's config is xcrew's and unedited. In `xcrew xcode-skills`: the skills Xcode ships, into `.claude/skills`. In `~/Library/Caches/xcrew`: its own build, for each Claude Code session the xcrew version whose rules its start hook gave and whether the mod reported, removed when the session ends, the installed MobileBuildMCP's version, kept until MobileBuildMCP changes, and the project card, a file per folder and branch under `cards/`, each dropped once its oldest line is older than the mod keeps its history. A failed test's images, under `images/`, each run's dropped after as long as an unused build is kept, or sooner, oldest first, once all of them pass 200 MB. While reading a crashed or failed test, a temporary folder of its attachments, removed once read. Nothing else |
| **Sends** | Nothing. No telemetry |

**The MCP servers**, which the plugin's manifest (`plugin.json`) starts: Apple's `xcrun mcpbridge`, through `libexec/xcode-mcp-server`; Homebrew's `mobilebuildmcp`, through `libexec/mobilebuildmcp-server`, which starts it in your project with Homebrew's folders on `PATH`, and with its telemetry turned off; and Sosumi over HTTPS. In a linked worktree with no config, whose main checkout has xcrew's, the launcher asks `git rev-parse` where the main checkout is and the CLI to copy its config (`xcrew setup --worktree --no-simulator --auto`) before MobileBuildMCP starts. When the project pins an Xcode in `.xcode-version`, the launcher asks the CLI for that Xcode (`xcrew xcode --developer-dir`) and starts MobileBuildMCP with `DEVELOPER_DIR` set to it; it writes what came of that to `~/Library/Caches/xcrew/launches`, which the doctor reads. Sosumi is a third-party documentation service that receives your documentation searches; see [sosumi.ai](https://sosumi.ai). What the servers reach: Sosumi, `sosumi.ai`, the one host the manifest declares; MobileBuildMCP, none as xcrew sets it up, with its telemetry off and the tools that download from GitHub, project scaffolding and incremental builds, left off; the Xcode MCP, unknown: a closed Apple binary.

### Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) has the setup, the tests and how to add a check, a command or a mod behaviour.

## License

[MIT](LICENSE).
