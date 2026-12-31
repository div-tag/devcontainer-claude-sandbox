# CLAUDE.md: developing devsandbox

This repo is a devcontainer sandbox. Users install it with `git clone <this repo> .devcontainer` from their project root,
so at runtime this repo is `<project>/.devcontainer` and `PROJECT_DIR` is its parent. This file is a guide for working **on
this repo**; it is not shipped into user projects. Product intent is in `PRD.md`, history and reasoning in `progress.md`,
user docs and the feature status table in `README.md`.

Ignore `/workspace/.devcontainer` completely.

## Layout
- `bin/prepare`: the single host-side entry point (engine/runtime detection, `.env`, sidecars, secret staging). It never starts `dev`: `bin/up` calls it and then starts `dev`; the editor's `initializeCommand` calls it and the editor starts `dev`. It also starts `bin/watch` (AUTO_DOWN), which runs `bin/down` after `dev` has stopped for a while.
- `bin/up|down|shell|status|secret|verify|sync-out`: terminal commands. `lib/common.sh` holds all shared helpers (`load_config`, `detect_engine`, `detect_runtime`, `setup_vars`, `init_env`, `dc_dev`/`dc_sidecars`, `dev_id`/`dev_exec`, the steps `prepare` calls, `write_env`, secret backends). `lib/verify-inside.sh` runs inside the sandbox.
- `compose.yaml`: only `dev` (an editor starts it under its own compose project name, so it must not depend on the sidecars). `compose.sidecars.yaml`: `secrets-proxy`, `egress`, `mitm` (profile); only `bin/prepare` starts them. Every container carries the label `devsandbox.project`; scripts find `dev` by that label, never by compose project. Variables come from the generated `.env`.
- `Dockerfile`: targets `dev`, `secrets-proxy`, `egress`, `mitm`, all `FROM ubuntu:latest`.
- `proxy/`: `rules.conf` (injection rules), `entrypoint.sh` (renders nginx), `inject.sh` (stdin to tmpfs), `mitm_addon.py`. `egress/`: squid config and allowlists. `dev/`: files baked into the dev image. `sandbox.conf`: defaults.

## Security invariants (never weaken; ask first)
1. No real secret in the dev container's env, files, `inspect` output, compose files, `.env`, or any argv. Secrets travel only over stdin into the proxy's tmpfs.
2. `dev` is only on the `internal` network: all caps dropped, `no-new-privileges`, no engine socket, not privileged, non-root.
3. `.devcontainer` is mounted read-only; the only host mount is the project (plus the read-only git overlays).
4. Passthrough of ordinary env secrets stays opt-in and always warns.
5. `bin/down` leaves no containers, networks, volumes or run files (images excepted).
6. Names, networks and volumes derive from the project-path hash; no published ports, no fixed IPs or subnets.
7. Nested use (requirement 12) must never be achieved by mounting the host engine socket or running privileged.

## Conventions
- Host scripts: bash 3.2 compatible (no `readlink -f`, `mapfile`, `${v,,}`, associative arrays), `set -euo pipefail`, portable `sha256sum`/`shasum`, `ls`-based permission checks. Source `lib/common.sh`.
- Scripts inside containers: POSIX `sh`.
- Keep host dependencies minimal: docker or podman with compose, bash, tar. `secret-tool`, Kata and gVisor are optional.

## Testing without a container engine
The dev machine has no docker, podman, python, shellcheck or nginx, so `bin/verify` and image builds can only run on a real host.
What can be checked here:
- `bash -n` on `bin/*` and `lib/*.sh`; `sh -n` on `proxy/*.sh` and `dev/dev-init`.
- Stub engine: put a fake `docker` (logs its args, answers `info`, `compose version`, `ps -q`, `inspect`) first in `PATH`, use a temp `HOME` and `XDG_RUNTIME_DIR`, then run `bin/prepare` and `bin/down`. Inspect the generated `.env`, `dev.env` and the log.
- Render nginx locations by running `proxy/entrypoint.sh` with its `/run/...` paths redirected and `nginx` stubbed.
- Round-trip the file secret backend with a temp `HOME`.
Remove the generated `.env` and `egress/allowlist.local.txt` afterwards if you don't want them left in the tree (both are git-ignored).

## Workflow
- At the end of every session add a dated entry to `progress.md` (decisions and why, what changed, what was learned). If any feature status changed, update the README "Implementation status" table in the same session. Never claim "Verified on a real host" without a real host run.
- Don't commit unless asked. When asked, end the commit message with the co-author line from the session's attribution instructions.
