# progress.md

Decision record and session history. Current feature status is in the README ("Implementation status"); requirements are in `PRD.md`.

## Current state (2026-12-31)
- The whole implementation is written and committed (`fce8399`, branch `refactor`) but has **never run on a real container engine**.
- Only static checks have been done (see the session log). No image has been built; neither compose file has been parsed by compose.

## Decisions and reasoning

| Decision | Why | Alternatives rejected |
|---|---|---|
| This repo is the `.devcontainer` directory (`git clone … .devcontainer`); `PROJECT_DIR` is its parent | Matches requirement 1; one install step | Files in a nested folder |
| Docker compose v2 for orchestration | Four cooperating containers; editors speak compose natively | Plain `docker run` scripts, single container (secrets and untrusted code would share a container) |
| Firewall = internal network + squid domain allowlist | Dev needs no `NET_ADMIN`; the firewall cannot be altered from inside | In-container iptables (weaker: the container holds the capability) |
| Secrets via a reverse proxy by default, mitmproxy optional (`SECRETS_MODE`) | Reverse proxy needs no CA in the sandbox and works for anything with a base URL; mitm covers clients that lack one | mitm only (heavier, CA trust everywhere) |
| Secrets delivered over stdin into proxy tmpfs | Not visible in env, `inspect`, argv or disk; vanish on stop | Compose secrets/files (need a host temp file), env vars |
| Stores: libsecret, macOS Keychain, file in `~/.config/devsandbox` | Requirement 5 plus macOS support; file is the universal fallback; loose permissions refused | Windows Credential Manager (WSL2 only is supported) |
| Runtime auto-detect kata → gVisor → engine default; Kata skipped without usable `/dev/kvm` | Requirement 2; Kata cannot start without KVM, so skipping avoids a broken start | Static override files per runtime |
| Sidecars run on the engine default runtime | They hold secrets but run no untrusted code; avoids Kata networking issues | Everything on Kata |
| No fixed IPs; project name from a hash of the project path | Requirement 8 without subnet collisions | Per-project fixed subnets |
| Sidecar IPs read after start and injected with `extra_hosts` | Docker's embedded DNS doesn't work in every runtime (Kata, gVisor) | Rely on service-name DNS |
| Sandbox network created by `bin/prepare` and declared `external` in compose | Lets `gateway_mode_ipv4=isolated` be used where supported and skipped where not (older Docker, podman) | Static `driver_opts` in compose (breaks on engines that reject the option) |
| Placeholders and proxy settings go in a generated `dev.env` (env_file) | Compose can't build env var *names* from config; keeps per-mode values out of `compose.yaml` | Hardcode in compose |
| Ephemeral state by default, `PERSIST_CLAUDE_STATE=1` to keep | Requirement 9; clean slate unless asked | Persist by default |
| Three project mount modes (`rw-protect-git` default, `rw`, `copy`) | User asked to choose in config; protecting hooks/config stops host-executed code planting | One fixed mode |
| `.git/hooks`/`.git/config` overlays use a variable mount target pointing to a harmless path when not applicable | Compose can't conditionally include a volume; a missing `.git` would otherwise create one in the project | Separate override files per mode |
| Passthrough env secrets opt-in via `~/.config/devsandbox/passthrough.env`, with warnings | Preserves the standard method without making it the default | Silent support, or blocking it |
| `initializeCommand` runs `bin/prepare`, which starts the sidecars but not `dev` | Secrets and runtime must exist before the editor starts `dev`; `bin/up` = `prepare` + start `dev` | Editors attach to a running container only; `prepare --up` (the editor would start a second `dev`) |
| Sidecars in `compose.sidecars.yaml`, `dev` alone in `compose.yaml`, no `depends_on` | An editor runs compose under its own project name; with `depends_on` it pulled in its own, unconfigured sidecars (theory for "egress unhealthy") and `bin/down` could not see them. `prepare` now waits for sidecar health itself | One file with `runServices` (depends_on still pulls the sidecars in) |
| Containers found by label `devsandbox.project`, not by compose project; sandbox-project volume has a fixed name | Works whatever project name started them; `bin/down` removes by label | Matching the editor's project name |
| `bin/watch` (AUTO_DOWN=1) runs `bin/down` ~30 s after `dev` stops | Editors can only stop containers; R9 wants nothing left behind. Polling, not `events`, for podman; a new `prepare` after dev vanished switches to the long start timeout so editor rebuilds are not cleaned up | A host hook (no editor offers one); documenting a manual `bin/down` |
| Secret values limited to `[A-Za-z0-9._~+/=:-]` | Values are rendered into nginx config and passed through a line protocol; excludes quote, `$`, `;`, whitespace | Escaping |
| Compose rendering done in `proxy/entrypoint.sh` (POSIX sh), not a template engine | No extra dependency; testable on the host with redirected paths | envsubst/python |
| Podman supported best-effort | Requested, but rootless uid mapping and runtime discovery are untested | Docker only |
| Interpretation of requirement 12: scripts need only an engine CLI/socket, with host path overrides | Cheapest safe reading; the dev container gets no engine | Mounting the host socket (breaks isolation); a nested daemon (unfinished design) |

## Open questions
- Requirement 12 as stated ("run inside itself") is **not met**: no sandbox can start another sandbox from inside its own dev container. Candidate designs: rootless podman inside the dev container; a Kata VM with its own engine. The host engine socket must not be mounted.
- Does the dev containers CLI honour `COMPOSE_PROJECT_NAME` from `.env`? Probably not; the design no longer depends on it. Was the "egress unhealthy" failure under Zed really a second sidecar set? Unconfirmed.
- Does Zed run `initializeCommand`?
- Is the Claude apt signer fingerprint in the Dockerfile correct?
- Does mitm mode work (CA bundle, upstream chaining through squid)?

## Next steps
1. On Fedora and Ubuntu: `docker compose config`, build every Dockerfile target, `bin/up`, `bin/verify` with runc.
2. Repeat with Kata and with gVisor.
3. Start two projects at once; run `bin/down` and check for residue.
4. VS Code and Zed flows; macOS, WSL2 and podman passes.
5. Design and test R12 nesting.
6. Check the watcher with a real editor: close Zed/VS Code, confirm cleanup after ~30 s; rebuild the container, confirm no cleanup.

## Session log (newest first)

### 2026-12-31 (Zed terminal: shell and internet)
- Problem (user report): Zed connects, but its terminal is bash/sh and `claude` there cannot reach the internet; `bin/up` + `bin/shell` works. Cause **unconfirmed** (user could not run diagnostics): the Zed terminal probably does not get the container env (proxy vars, `ANTHROPIC_BASE_URL`, placeholder token) and does not use the passwd shell.
- Decisions (interview): zsh when installed, else bash (a `Dockerfile` bashrc hand-over was tried and then reverted at the user's request); placeholder-only vars in `devcontainer.json` `remoteEnv` (invariant 1 intact).
- Changed: `devcontainer.json` `remoteEnv` gained the reverse-mode proxy vars, `ANTHROPIC_BASE_URL`, `CLAUDE_CONFIG_DIR`, `NODE_USE_ENV_PROXY` and `CLAUDE_CODE_OAUTH_TOKEN=placeholder`; comment in `compose.yaml` about the duplication; PRD risk and README status note. The shell problem (Zed terminal starts bash) is not fixed.
- Deviation from the plan: skipped the Dockerfile `ENV` idea. Image `ENV` is part of the same container env as `env_file`, so it would not help if the terminal drops container env. No `SHELL` in `remoteEnv` either (a static zsh path breaks `WITH_ZSH=0`).
- Known limitation: `remoteEnv` is static and overrides `dev.env`, so mitm mode and API-key auth do not work under an editor yet. `${containerEnv:VAR:default}` could fix that if Zed supports it (unknown).
- Tested: `jq` parses `devcontainer.json`. Not tested: image build, Zed. To verify after a rebuild, in the Zed terminal check `$SHELL`, `env | grep -iE 'proxy|ANTHROPIC'`, and run `claude`.

### 2026-12-31 (later): start/stop reliability and less duplication
- Problem: under Zed, egress was reported unhealthy and `bin/down` left the containers Zed started. Theory (not confirmed, no engine here): the devcontainer CLI runs compose under its own project name; `dev` had `depends_on` on the sidecars, so the editor created a second, unconfigured sidecar set that `bin/down` (project `dsb-<hash>`) could not see.
- Decisions (from an interview): no separate diagnosis step; `bin/prepare` and `bin/up` stay separate files (the editor needs `prepare` alone) and duplication moves into `lib/common.sh`; `bin/down` finds everything by label and closing the editor triggers automatic cleanup.
- Changed: `compose.yaml` is `dev` only (labels, no `depends_on`, fixed `sandbox-project` volume name, no `working_dir`); new `compose.sidecars.yaml`; `lib/common.sh` gained `init_env`, `dc_dev`/`dc_sidecars` (replace `dc`), `dev_id`/`dev_exec`/`dev_up`, `lock_acquire`, watcher helpers and the steps `prepare` used to inline (`collect_secrets`, `gen_dev_env`, `ensure_network`, `start_sidecars`, `seed_copy_volume`); `prepare` now waits for egress health itself (compose used to); `bin/shell|verify|sync-out|status|down` find `dev` by label; new `bin/watch` and `AUTO_DOWN` in `sandbox.conf`; `devcontainer.json` lost `remoteUser`.
- Deviations from the plan: `bin/secret` keeps its own setup (set/list/rm must work without an engine); `init_env` does not call `detect_runtime` (it warns and queries the engine), callers that start containers do; watcher gives up on a dev that never starts after 900 s and then runs `bin/down`.
- Tested with a stub engine only: `prepare` does not start `dev`; `up` does; watcher survives a short blip, cleans up after the grace period, survives an editor-style rebuild (prepare after dev vanished) and cleans up after the longer start timeout; `down` removes by label, stops the watcher and leaves no run files, lock or `.env`; `AUTO_DOWN=0` starts no watcher. `bash -n`/`sh -n` clean.
- Not tested: compose parsing of the two files, real health checks, any real editor. Learned: a watcher must tell "editor stopped dev" from "editor is rebuilding dev"; the `prepare` marker file versus the last-seen-running marker does that.


### 2026-12-31
- Interviewed on documentation, then wrote `CLAUDE.md`, `PRD.md` and this file; added an Implementation status section and a not-yet-verified banner to the README.
- Decisions: `CLAUDE.md` covers this repo only; the PRD is a full formal PRD; the README holds feature status, this file holds reasoning and history; Claude keeps both current each session.
- Recorded that requirement 12 is only partly addressed.
- Later in the session: the work was committed as `fce8399`; removed the stale "uncommitted" notes (current state and next steps).

### 2026-12-30
- Interviewed on the 13 requirements and architecture (answers are in the decision table above), wrote the plan, then implemented everything: `compose.yaml`, `Dockerfile`, `devcontainer.json`, `sandbox.conf`, `bin/*`, `lib/*`, `proxy/*`, `egress/*`, `dev/*`, README, `.gitignore`.
- Static checks only: `bash -n`/`sh -n` on every script; nginx location rendering run with redirected paths for oauth, API-key, custom-header and missing-secret rules (output as expected); runtime detection against a fake engine (picked gVisor); the file secret backend round-trip (mode 600 enforced, loose permissions refused); `bin/prepare` and `bin/down` against a stub `docker` (generated `.env`, `dev.env`, secret stream on stdin, passthrough warning, cleanup of generated files).
- Not possible on this machine: compose parsing, image builds, `nginx -t`, python compile of the mitm addon, shellcheck.
- Nothing committed at the end of this session (committed later as `fce8399`).
