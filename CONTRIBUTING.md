# Contributing

Thanks for helping. Xcrew is small on purpose: one Swift package does the work, and every other file is a thin way to reach it.

## The short version

- **A plain report is welcome.** Two lines is enough: what you expected, what happened. `xcrew doctor`'s output helps, and isn't required.
- **Reports from use are the scarcest thing this project has.** A report that starts *"I was building with Claude and…"* is worth more than a well-formed proposal.
- **Discussions are open** for anything that isn't yet a bug or a proposal.

## Set up

macOS 26 or later with Xcode 27 or later, and Claude Code.

Clone the repository, then work from its folder:

```sh
git clone https://github.com/breferrari/xcrew
cd xcrew
```

```sh
swift test                # CLI, core, shim and manifest-parity tests
claude plugin test .      # the mod's tests, against Claude Code's own engine
scripts/distribution.sh marketplace listing techpack   # every channel xcrew ships through
mcs pack validate .       # when the mcs CLI is installed
claude --plugin-dir .     # try your checkout in a real session
scripts/api-types.sh      # lays the API types the typecheck reads, without a login
scripts/typecheck.sh      # the mod's types
```

`scripts/typecheck.sh` runs the TypeScript compiler at the version it pins, which `npx` fetches from npm on its first run. It reads the API types Claude Code writes into `.claude-plugin/types/` when an interactive session loads the mod. `scripts/api-types.sh` lays them from the `claude` on your `PATH`, without a login and without touching your own config, by starting `claude --plugin-dir .` under a pseudo-terminal and stopping it once they're written. CI runs both on every pull request against the Claude Code version `ci.yml` pins, and the weekly canary against the newest.

## How changes are made

- **Test first.** Write the test for the behaviour you're adding, watch it fail for the reason you expect, then write the code that passes it. Pull requests say which tests were seen failing first.
- **Keep install paths in step.** The plugin and the mcs techpack name the same hooks, checks and setup questions as the Swift code; `Tests/ManifestTests` fails when they drift, so a red parity test usually means a second file to update.
- **Prefer discovering to hard-coding.** If a value can change with a new Xcode, simulator lineup or server release, read it at runtime.
- **The test bed lives in its own repository.** [xcrew-testbed](https://github.com/breferrari/xcrew-testbed) holds one app as every project form xcrew reads (a classic project, buildable folders, the JSON format, Tuist and XcodeGen, each at the root and under `ios/`), plus projects shaped to trip xcrew up, each with the `expect.xcrew.json` that `TestbedTests` checks it against. Clone it beside this repository to run those tests, or name another clone in `XCREW_TESTBED`; without one they're skipped. CI checks it out at the commit `ci.yml` pins, so a change there lands as a new pin in a pull request of its own. The mod's replay tests (`hooks/mod/replay.test.ts`) feed it real MobileBuildMCP runs from the test bed's raw captures, with what `xcrew report` answers for each kept in `hooks/mod/replays.ts`. When a capture or that answer changes, `TestbedReplayTests` fails until `scripts/replays.sh` rewrites them. `GoldenOutputTests` holds every CLI output the report's code reaches, for every capture, byte for byte, to a golden under `Tests/XcrewCLITests/Goldens`: a change that means to move code changes none, and one that changes output on purpose, or a new test-bed pin, re-records them with `XCREW_RECORD_GOLDENS=1 swift test --filter GoldenOutputTests`, the diff read in its pull request.
- **The README's images live in [xcrew-assets](https://github.com/breferrari/xcrew-assets)**, so installs don't copy them. The README names each one at a commit of that repository, and CI checks the same commit out. To change an image, open a pull request there. Once it's merged and tagged, move the commit in every image URL in `README.md` and in `ci.yml`'s three checkouts, with the tag beside it, in a pull request of its own. `Tests/ManifestTests` fails until they all name the same commit, and the weekly canary fetches each image.
- **No dependencies, no unsafe code.** See [CLAUDE.md](.claude/CLAUDE.md) for the full conventions; they apply to people as much as to Claude.

## House rules

- **Titles say what to fix or what to build.** One imperative clause, no "because"; the explanation goes in the body. Start a pull request title with its kind: `fix:` for a defect or `feat:` for a new feature that users get, otherwise `ci:`, `docs:`, `test:` or `chore:`. Issue titles are imperative too, without the prefix.
- **A pull request carries its release note.** The template's last section is one line for someone who has never opened this repository, saying what changed for them, or `none` for internal work. The same line goes under `## Unreleased` in `CHANGELOG.md`, placed by what a reader notices first rather than at the top or the end, so a release ships the changelog as it stands.
- **A Markdown-only pull request skips the test jobs.** They report as skipped, which satisfies the required checks. `CHANGELOG.md`, skills and the session briefing (`context/`) count as code, since the tests read them. The README is what the plugin directory lists, so a change to it runs the Distribution job, which checks every channel xcrew ships through.
- **Numbers or it didn't happen.** A test plan says what ran and how it went, with counts and timings; a single green run of something flaky isn't evidence.
- **Every number has a basis.** A number that decides what a person or Claude sees is measured, cited from the platform that sets it, replaced by an event, or marked where it's set as a chosen value, saying what it can't tell. [docs/findings.md](docs/findings.md) has each kind: measured in *How long CI's jobs take*, cited in *Disk space*, an event in *How long a finished run stays*, and chosen in *No budgets* (*Chosen values*).
- **CI's jobs and scripts set no time of their own.** No workflow, step or script wait carries a time of xcrew's: a job runs to its end under GitHub Actions' own limit, and its times are kept as evidence, not limits (*How long CI's jobs take* in [docs/findings.md](docs/findings.md)). `noCIJobOrScriptWaitsOnATimeOfItsOwn` looks for one in the workflows and the release and check scripts it lists.
- **Logic goes in Swift, not in the mod.** The mod hooks, draws and keeps state; anything that parses what the servers print as text, reads a file or runs a program is a Swift command the mod calls. [docs/architecture.md](docs/architecture.md) (*The mod's boundary*) has the line, and `ModBoundaryTests` holds it.
- **Don't hard-wrap prose.** One paragraph is one line in markdown, PR bodies and commit bodies, because GitHub renders a single newline as a line break.

[docs/architecture.md](docs/architecture.md) shows where things live and how to add a check, a command, a setup question or a mod behaviour.

## Releasing

Claude Code keeps people on a plugin's `version` until it changes, so every release bumps it. `scripts/release.sh <version>` does the whole release; it needs `gh`, signed in with write access:

1. It turns off auto-merge on every other open pull request, and turns it back on when it ends, however it ends. A feature merging between the bump and the tag ships in a version whose changelog doesn't list it, which is how 0.6.5's and 0.6.6's entries once landed under each other's headings.
2. In a throwaway worktree, so your clone is untouched, it sets the version in `Sources/XcrewCore/XcrewVersion.swift` and `.claude-plugin/plugin.json` and turns `## Unreleased` into `## <version> — <date>`. `ManifestTests` fails until they agree.
3. It opens the `chore: release <version>` pull request, merges it once it's green, and brings it up to date whenever `main` moves ahead of it.
4. It tags the merge commit `v<version>` and waits for the release workflow. The workflow refuses a tag that doesn't match the declared version, or one whose commit isn't exactly what a pull request tested and passed, then publishes the release with its changelog entry. It doesn't test again: CI runs once per change, on its pull request, and the ruleset only merges one that is green and up to date with `main`.
5. Installs follow the `stable` branch, which the marketplace entry names as its `ref`. The workflow's last step, after every check and the publish passed, fast-forwards `stable` to the tag's commit, so a refused tag never reaches installs and a failed release leaves them on the last good one. A ruleset keeps `stable` from being deleted or rewound. The script confirms `stable` reached the tag; if the workflow refused it, the script stops there and says what to do.

Every step can run again: after a failure, run `scripts/release.sh <version>` again, and it finds the tag and goes on from the release workflow.

The weekly canary fails, and opens an issue, when `stable` is behind the latest release though that release's run has ended, or holds commits no release has: it reads how things stand, never the clock.

After a release, check that a fresh install lands on the tag without touching your own install: run `claude plugin marketplace add breferrari/xcrew` and `claude plugin install xcrew@breferrari --scope user` with `CLAUDE_CONFIG_DIR` set to a new temporary folder, and compare `gitCommitSha` in that folder's `plugins/installed_plugins.json` with the tag's commit, which `stable` points at.

Before a release that changes what Claude sees from a build or test, run the checks in [docs/live-check.md](docs/live-check.md) in a real project.

Between releases, `main` moves ahead of the version people have installed; that's expected. The marketplace installs the `stable` branch, which holds the latest release, never `main`.

## Reporting a problem

Open an issue; the form asks for what you expected and what happened, and optionally for `/xcrew doctor`'s output and your versions. Security issues go through [SECURITY.md](SECURITY.md) instead.

## Licence

By contributing you agree that your contribution is licensed under the same terms as the project.
