# Decisions

Newest last. Add an entry for any change to the Dockerfile, `devcontainer.json`, tooling, or conventions.

## 2027-01-02: Scope and deployment

- The repo root is the contents of a `.devcontainer/` folder. Projects add it with `git subtree` (recommended) or a submodule. There is no install script.
- Language-agnostic, single Dockerfile, no compose. Customization is by fork and edit.
- Maintainer files (AGENTS.md, docs/, tests/) stay at the root and land in the host's `.devcontainer/`, which is harmless.
- Hosts: Linux, macOS, Windows via WSL2. Host needs only git, Docker or Podman, and an editor.

## 2027-01-02: Base image

- `ubuntu:latest`, unpinned on purpose, as requested. Risk: a new LTS can rename packages or change defaults. `tests/test-verify.sh` is the canary. `hadolint` rules `DL3007`, `DL3008`, and `DL3016` are ignored for this reason.
- Non-root user `dev`; Ubuntu's built-in `ubuntu` user is renamed to it. No sudo.

## 2027-01-02: Nested containers

- Rootless Podman runs inside the container so the devcontainer can build and run itself (`tests/test-verify.sh`, subtree scenario tests).
- Chosen over Docker-in-Docker (needs `--privileged`) and a mounted host socket (effective host root).
- The outer runtime needs a few `runArgs`; see `docs/compatibility.md`. No `--privileged` and no added capabilities unless testing proves one necessary.

## 2027-01-02: Tooling

Each tool and why it is installed. The `DOC-TOOLS` line in the Dockerfile must match this list.

- `git`: version control and the subtree workflow.
- `curl`: fetches the `hadolint` binary at build time.
- `podman`: nested rootless containers.
- `fuse-overlayfs`: storage driver for rootless Podman.
- `slirp4netns`: rootless networking for Podman.
- `yamllint`: YAML linting for Compose files (apt).
- `shellcheck`: shell linting (apt).
- `shfmt`: shell formatting (apt).
- `hadolint`: Dockerfile linting; static binary, downloaded for amd64 and arm64.
- `nodejs`: runtime for the three npm tools below; kept in one isolated Dockerfile section.
- `prettier`: formatting check for JSON and Markdown.
- `markdownlint-cli`: Markdown structure lint.
- `@devcontainers/cli`: lets `tests/test-verify.sh` validate and start `devcontainer.json` the way editors do.

Revisit dropping Node if it proves heavy.

## 2027-01-02: Enforcement

- No git hooks and no CI. The agent or user manually runs `tests/test-lint.sh` and `tests/test-commit-msg.sh` before each commit; AGENTS.md makes this a rule. This avoids per-clone hook installation and host-side tool dependencies. Trade-off: nothing blocks a commit that skips the checks.
- `tests/test-lint.sh` is the single source of truth and must run inside the container.
- Commit messages follow Conventional Commits, checked by `tests/test-commit-msg.sh`.
- Every file must map to a guide in `docs/style/INDEX.md` or be exempt. Unknown languages require interviewing the user first.

## 2027-01-02: Tests live apart from production code

- All tests and checks are in the top-level `tests/` directory (renamed from `scripts/`): `run.sh` plus `test-<name>.sh`. This includes lint, style-index, docs, commit-message, and container verification.
- `tests/run.sh` is the single entry point. It fails if `tests/` holds a file not named `test-*.sh` (except `run.sh`), or if a `test-*.sh` exists outside `tests/`. `tests/test-docs.sh` fails if the Dockerfile or `devcontainer.json` references `tests/`.
- Tests still land in `.devcontainer/tests/` in host projects (separation is organizational only). `.dockerignore` keeps `tests/` and `docs/` out of the image build context.
- `docs/` and the linter configs stay where they are; they are not tests.

## 2027-01-02: Command-line launchers

- `bin/up` and `bin/down` start the container without an editor, on Linux or macOS with Docker or Podman (`CONTAINER_RUNTIME` forces one). `bin/up [--] [command...]` runs a command or a login shell; `bin/down` removes the container.
- The launchers read `runArgs` and `remoteUser` from `devcontainer.json` with `grep` and `sed`, as `tests/test-verify.sh` does. This keeps one source of truth. A shared environment variable was rejected: `${localEnv:X}` expands to one string, so it cannot carry several flags, an unset variable becomes an empty argument, and editors started from a GUI do not reliably inherit shell variables.
- `bin/up` builds the image on every launch and relies on layer caching, so Dockerfile edits always take effect.
- The container is named `<project>-devcontainer` and persists between `bin/up` calls (started with `sleep infinity`, then `exec`), so `bin/down` has something to remove. A project inside `.devcontainer/` mounts its parent at `/workspaces/<project>`.
- With Podman as the outer runtime, `--userns=keep-id` makes the mounted files writable by the `dev` user.
- `bin/` is in `.dockerignore`, and the launchers never reference `tests/`. Tests are in `tests/test-cli.sh`, which supports `UP_DRY_RUN=1` in the scripts to print commands instead of running them.

## 2027-01-02: Docker Compose and runtime selection

Supersedes "single Dockerfile, no compose" above.

- One definition for VS Code, Zed, and the CLI: `compose/compose.yaml`. Before, `devcontainer.json` (`build`, `runArgs`) and `bin/up` each described the container, and `bin/up` parsed the JSON. Cost: a Compose plugin is now a host prerequisite.
- Layout: all Docker and Compose files are in `compose/` (`Dockerfile`, `.dockerignore`, `compose.yaml`, `compose.dev.yaml`, `runtime/`). Only `devcontainer.json` stays at the root, because editors read it there. `compose.yaml` defines no services; it includes `compose.dev.yaml` (the `dev` service) and a generated `runtime.yaml` that overrides just the runtime and the settings that depend on it. List values in Compose files are appended when merged, so `compose.dev.yaml` sets no `devices` or `security_opt`.
- Runtime preference: Kata, then gVisor, then the engine's default runtime (no `runtime:` key, so it works for Docker's `runc` and Podman's `crun` alike). Stronger isolation is preferred when it works, and the fallback needs no hardcoded name. `bin/lib/detect-runtime.sh` asks the engine which runtimes are registered, then starts a throwaway container with each candidate's real settings and runs `podman info` inside, because a registered runtime can still fail (for example Kata without `/dev/kvm`).
- Per-runtime settings live in `compose/runtime/{default,kata,gvisor}.yaml`. Kata and gVisor use the `vfs` storage driver for nested Podman instead of `/dev/fuse`. These two are untested (see `docs/compatibility.md`).
- The detector runs from `initializeCommand` (editors) and from `bin/up`. It writes `runtime.yaml` outside the repo: `$XDG_RUNTIME_DIR/devcontainer/` (tmpfs), else `$XDG_CACHE_HOME/devcontainer/`, else `~/.cache/devcontainer/`. `compose.yaml` uses the same nested default in its `include` path and the detector writes exactly one file, so no stub file, `.env`, or `${localEnv}` is needed. The runtime is a property of the host, so there is one file per user. `bin/down` rewrites it with the default template when it is missing, since Compose needs it to exist.
- `initializeCommand` runs in the project folder, so it looks for the script in `.devcontainer/` and then the current folder (for working on this repo directly).
- `bin/up` exports `PROJECT_DIR` so the mount is the git toplevel even when this repo is used directly; editors get the default, the parent of the folder holding the repo. The mount path is fixed at `/workspaces/project`.
- `yamllint` lints Compose files (Prettier formats them); apt package, no extra runtime. Style rules are in `docs/style/yaml.md`. The rules come from Docker's conventions and common practice because there is no official Compose style guide.
