# AGENTS.md

Instructions for AI agents (and humans) maintaining this repo. `CLAUDE.md` imports this file.

## Purpose

This repo's root is the contents of a `.devcontainer/` folder. Projects add it via git subtree or submodule and open it in VS Code or Zed. It is a language-agnostic Ubuntu container with a non-root user and nested rootless Podman.

## Layout

- `devcontainer.json`, `compose/` (Compose files, `Dockerfile`, `.dockerignore`, runtime templates), `bin/`: the production container (`bin/up` and `bin/down` are the command-line launchers; `bin/lib/detect-runtime.sh` picks the runtime). They must never reference `tests/`. Only files that configure editors stay outside `compose/`.
- `tests/`: **all tests and nothing else.** `run.sh` is the single entry point; every test is `tests/test-<name>.sh`: `lint` (linters), `style-index`, `docs` (docs vs config, production-vs-tests separation), `commit-msg`, and `verify` (slow container build, run with `--e2e`).
- `docs/style/`: style guides and `INDEX.md`. `docs/decisions.md`: decision log. `docs/compatibility.md`: editor and runtime notes.

## Rules

1. Work inside the devcontainer, where the linters exist. There are no git hooks: checks run only when you run them.
2. **Style guides are mandatory.** Before writing or editing any file, find its type in `docs/style/INDEX.md` and follow the guide it names. If the file is neither mapped nor exempt, **stop and interview the user** before writing anything: which external guide to adopt, formatter and linter, naming and structure, documentation rules, examples. Then create `docs/style/<lang>.md` from `TEMPLATE.md`, add it to `INDEX.md`, and wire its tools into `tests/test-lint.sh`. `tests/test-style-index.sh` fails otherwise.
3. Scripts are POSIX `sh`, not bash. They must work on Linux and macOS.
4. `devcontainer.json` may use only the fields listed in `docs/compatibility.md`, and no comments. Editor-specific settings go under `customizations.vscode`.
5. Keep dependencies minimal. Prefer apt packages and static binaries. Every installed tool is listed on the Dockerfile `DOC-TOOLS` line and explained in `docs/decisions.md`.
6. Record every decision that changes the Dockerfile, `devcontainer.json`, tooling, or conventions in `docs/decisions.md`. Record test results in `docs/compatibility.md`.
7. Commit messages follow Conventional Commits, for example `feat(docs): add style guide` (checked manually, see rule 9).
8. **Tests are separate from production code.** Every test, check, and verification script goes in `tests/` and is named `test-<name>.sh`. Never put test code in production files or elsewhere in the repo, and never reference `tests/` from `compose/` or `devcontainer.json`. Add new tests as new `tests/test-<name>.sh` files; `tests/run.sh` discovers them. Always run tests through `sh tests/run.sh`, not by calling test files directly.
9. Before every commit, run `sh tests/run.sh --msg "<commit message>"`. Do not commit if it fails. After changing the Dockerfile or `devcontainer.json`, also run `sh tests/run.sh --e2e`.

## Adding a technology or language

1. Check `docs/style/INDEX.md`. If the language has no guide, interview the user (rule 2) and create one.
2. Install the tools in the Dockerfile, in a marked section. Support amd64 and arm64.
3. Add the tool names to the `DOC-TOOLS` line and explain each in `docs/decisions.md`.
4. Wire the linter and formatter into `tests/test-lint.sh` and add config files at the root.
5. Add the new file types to `docs/style/INDEX.md`.
6. Update `README.md` and `docs/compatibility.md` if user-visible behavior changes.
7. Run `sh tests/run.sh --e2e`.
