# progress.md

Decision record and session history. Current feature status is in the README ("Implementation status"); requirements are in `PRD.md`.

## Current state (2026-12-31)
- The whole implementation is written and committed (`fce8399`, branch `refactor`) but has **never run on a real container engine**.
- Only static checks have been done (see the session log). No image has been built; `compose.yaml` has not been parsed by compose.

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
| `initializeCommand` runs `bin/prepare`, which also starts the sidecars | Secrets and runtime must exist before compose starts `dev`; same code path as `bin/up` | Editors attach to a running container only |
| Secret values limited to `[A-Za-z0-9._~+/=:-]` | Values are rendered into nginx config and passed through a line protocol; excludes quote, `$`, `;`, whitespace | Escaping |
| Compose rendering done in `proxy/entrypoint.sh` (POSIX sh), not a template engine | No extra dependency; testable on the host with redirected paths | envsubst/python |
| Podman supported best-effort | Requested, but rootless uid mapping and runtime discovery are untested | Docker only |
| Interpretation of requirement 12: scripts need only an engine CLI/socket, with host path overrides | Cheapest safe reading; the dev container gets no engine | Mounting the host socket (breaks isolation); a nested daemon (unfinished design) |

## Open questions
- Requirement 12 as stated ("run inside itself") is **not met**: no sandbox can start another sandbox from inside its own dev container. Candidate designs: rootless podman inside the dev container; a Kata VM with its own engine. The host engine socket must not be mounted.
- Does the dev containers CLI honour `COMPOSE_PROJECT_NAME` from `.env`? If not, dev and sidecars end up on different networks.
- Does Zed run `initializeCommand`?
- Is the Claude apt signer fingerprint in the Dockerfile correct?
- Does mitm mode work (CA bundle, upstream chaining through squid)?

## Next steps
1. On Fedora and Ubuntu: `docker compose config`, build every Dockerfile target, `bin/up`, `bin/verify` with runc.
2. Repeat with Kata and with gVisor.
3. Start two projects at once; run `bin/down` and check for residue.
4. VS Code and Zed flows; macOS, WSL2 and podman passes.
5. Design and test R12 nesting.

## Session log (newest first)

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
