> **Not yet verified on a real container engine.** Everything below is written and partly statically tested; see [Implementation status](#implementation-status).

# devsandbox: a devcontainer that keeps Claude Code, npm and friends away from your host and your secrets

```
 sandbox network (internal: no internet, LAN or host)
┌───────────────────────────┐
│ dev: you, Claude, npm     │──▶ secrets-proxy ──▶ api.anthropic.com   (adds the real key)
│ holds only placeholders   │──▶ egress (squid) ──▶ hosts in allowlist.txt
│                           │──▶ mitm (optional) ─▶ egress             (swaps placeholders)
└───────────────────────────┘
```

## Install

From your project root:

```sh
git clone <this repo> .devcontainer
echo '.devcontainer/' >> .gitignore      # or add it as a git submodule
.devcontainer/bin/secret set CLAUDE_TOKEN   # or: .devcontainer/bin/secret login
```

Requirements: Linux (Fedora, Ubuntu), macOS or Windows WSL2; `docker` with compose v2 (or `podman compose`),
`bash`, `tar`, `sha256sum`/`shasum`. Optional: `secret-tool` (libsecret) for the keyring; Kata or gVisor for stronger isolation.

## Use

| Terminal | |
|---|---|
| `.devcontainer/bin/up [--build]` | start (detects runtime, stages secrets, starts sidecars + dev) |
| `.devcontainer/bin/shell [cmd]` | shell or command inside the sandbox |
| `.devcontainer/bin/down [--purge] [--images]` | stop and delete containers, networks, volumes, run files |
| `.devcontainer/bin/status` · `bin/verify` | what is running · security self-check |

**VS Code / Zed:** "Reopen in Container". `devcontainer.json` runs `bin/prepare` on the host first (it does what `bin/up`
does, minus starting `dev`; the editor starts that). If your editor does not run `initializeCommand` (Zed support is unverified), run `bin/up` first and attach.
The editor only stops the containers, so `bin/prepare` also starts a small background watcher (`bin/watch`): about 30 s after `dev` stops it runs `bin/down` for a full cleanup. Turn that off with `AUTO_DOWN=0`; `bin/down` also works by hand and finds containers however they were started.

Several projects can run at once: every name, network and volume is derived from a hash of the project path, and nothing
publishes ports or uses fixed addresses.

## Secrets

Real secrets live on the host (keyring first, then `~/.config/devsandbox/secrets`, mode 600, `NAME=value` lines;
order is `SECRET_BACKENDS` in `sandbox.conf`). `bin/prepare` streams only the secrets named in `proxy/rules.conf`
over stdin into a tmpfs inside the proxy container. They are never in an env var, a file in your project, or `docker inspect`.

- **Claude Code:** the default `anthropic` rule. The sandbox gets `ANTHROPIC_BASE_URL=http://secrets-proxy:8080/anthropic` and a
  placeholder token; the proxy adds the real subscription token (`sk-ant-oat…`, from `bin/secret login`) or API key (`sk-ant-api…`).
- **Any other API (reverse mode):** add a line to `proxy/rules.conf`, `bin/secret set NAME`, point the client at
  `http://secrets-proxy:8080/<rule>/…`. Only the listed upstream host and path pattern are reachable; client credentials are dropped.
- **Any client (`SECRETS_MODE=mitm|both`):** for tools without a base-URL setting. Add the optional 6th column
  (an env var name); the sandbox gets `VAR=placeholder:SECRET`, and the mitmproxy sidecar swaps it for the real value, headers only
  (including HTTP Basic), on the rule's host only. A per-run CA is trusted inside the sandbox; other hosts are tunnelled untouched.
- **Standard passing (opt-in, not protected):** put `KEY=value` lines in `~/.config/devsandbox/passthrough.env`.
  They become ordinary environment variables in the container, so anything running there can read them.
  `bin/up` warns and `bin/verify` flags them.

## Isolation

- Runtime: Kata, else gVisor (`runsc`), else the engine default (with a warning). Kata is skipped without usable `/dev/kvm`.
  Sidecars use the engine default unless `SIDECAR_RUNTIME` is set. macOS/WSL2 run inside the engine's VM.
- Network: the dev container only sits on an `internal` network (no gateway address on Docker 28+). Its only exits are the
  proxies; `egress` allows HTTPS to hosts in `egress/allowlist.txt` + your `egress/allowlist.local.txt` and refuses raw IPs and private ranges.
- Dev container: non-root, all capabilities dropped, `no-new-privileges`, no sudo, no ssh client, no engine socket,
  no host mounts except the project. `.devcontainer` is mounted read-only (including its `.git`); by default so are `.git/hooks`
  and `.git/config` (`PROJECT_MOUNT`: `rw-protect-git`, `rw`, or `copy` + `bin/sync-out`).
- npm: install scripts off and a 3-day minimum package age, set by env so a repo's `.npmrc` can't undo it.
- Cleanup: `bin/down` removes containers, networks, volumes, secrets tmpfs and run files. Claude state is deleted too,
  unless `PERSIST_CLAUDE_STATE=1`. Built images are kept (rebuild/remove with `--build` / `--images`).

Settings: `sandbox.conf` (defaults), overridden by `~/.config/devsandbox/config` or `sandbox.local.conf`.
Extra image setup: put a shell script at `local/build-extra.sh`; it runs as root during the build.

## What this does not stop

- **Spending your quota.** Code in the sandbox can't read the key but can use the proxy while it runs. Set spend limits.
- **Leaking source code** through any allowed host, or through the Claude API itself.
- **Poisoned project files** that run when *you* use them on the host (`package.json` scripts, `.vscode/tasks.json`, …).
  Run git and builds inside the sandbox.
- **The editor.** VS Code trusts its remote side and forwards your SSH agent and git credentials by default: set
  `dev.containers.copyGitConfig: false` and `dev.containers.gitCredentialHelperConfigLocation: none`, and start it without an agent.
- **Kernel/runtime bugs.** With plain runc the kernel is shared with the host. For hostile code use Kata or a VM.
- Docker older than 28 can't hide the bridge address from the sandbox; firewall host services accordingly.

## Running inside another container or VM

Everything needs only an engine CLI/socket, so it works on bare metal or from a VM. When the scripts run in a container that talks to
a host engine, set `SANDBOX_HOST_PROJECT_DIR` and `SANDBOX_HOST_DIR` to the host-side paths of the project and of `.devcontainer`.
Kata/gVisor are used only when the engine reports them (nested VMs usually lack `/dev/kvm`, so you get a warning and the default runtime).

## Implementation status

Levels: **Not started** · **Written** (code exists, never run) · **Statically tested** (`bash -n`, stub engine, rendered nginx config) · **Verified on a real host** (ran on a real engine and `bin/verify` passed).
Nothing is verified on a real host yet. Detail and reasoning: [progress.md](progress.md).

| Feature | Level | Notes |
|---|---|---|
| Runtime selection (Kata → gVisor → default) | Statically tested | Detection logic run against a fake engine; no real runtime started |
| Internal network + egress firewall (squid allowlist) | Written | Config and network creation written; squid never started |
| Reverse secret proxy (Claude Code and other APIs) | Statically tested | nginx locations rendered for several rule types; nginx never run |
| mitm substitution mode | Written | Addon and entrypoint written; no python or engine here to run them |
| Secret stores (keyring, macOS Keychain, file) | Statically tested | File backend round-trip tested; `secret-tool` and Keychain paths not run |
| Standard secret passthrough (opt-in, warns) | Statically tested | Env file and warning generated by the stub run |
| Project mount modes (`rw-protect-git`, `rw`, `copy`) | Written | Variables generated; mounts never applied; `copy` and `bin/sync-out` untested |
| Read-only `.devcontainer`, hardened dev container | Written | In `compose.yaml`; `bin/verify` never run |
| `bin/up` / `down` / `shell` / `status` / `secret` / `verify` | Statically tested | `prepare`, `up`, `down`, `shell`, `status` run against a stub engine; `secret`, `verify`, `sync-out` syntax-checked only |
| Cleanup and concurrent sandboxes | Statically tested | Names derive from the project path hash; stub `down` removes containers by label (also ones started under an editor project name) and generated files; no real residue check |
| Auto cleanup watcher (`bin/watch`, `AUTO_DOWN`) | Statically tested | Stub engine: waits for dev, tolerates a short blip, cleans up after the grace period, survives an editor rebuild; never run against a real editor |
| Editor flows (VS Code, Zed) | Written | Zed terminal env fix (`remoteEnv`) added, unconfirmed; Zed terminal still starts bash; `dev` is alone in `compose.yaml` and the sidecars in `compose.sidecars.yaml`, so an editor cannot start a second set; relies on `initializeCommand`; Zed unverified |
| Run within itself (requirement 12) | Written (partial) | Works from a VM or container with host path overrides; a sandbox starting another from inside the dev container is Not started |
| Image builds (`Dockerfile`, all targets) | Written | Never built; Claude apt signer fingerprint unchecked |
| Platforms: Fedora, Ubuntu | Written | Primary targets, not yet run |
| Platforms: macOS, WSL2, podman | Written | Best-effort; podman uid mapping and runtime discovery untested |

## Project docs

- [CLAUDE.md](CLAUDE.md): guide and invariants for working on this repo
- [PRD.md](PRD.md): requirements, threat model, acceptance criteria
- [progress.md](progress.md): decisions, reasoning and session history
