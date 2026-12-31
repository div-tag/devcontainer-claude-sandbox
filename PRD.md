# PRD: devsandbox

Status of this document: living. Implementation status lives in `README.md`; decisions and history in `progress.md`.

## 1. Overview

Developers now run AI coding agents (Claude Code) and package managers (npm) that execute code they did not write. Today that
code runs with the developer's privileges: it can read API keys, SSH keys and other projects, reach the LAN and cloud metadata
services, and send data anywhere. Standard devcontainers help little: they usually share the host kernel, forward credentials,
and keep secrets in the container's environment.

**devsandbox** is a devcontainer that isolates such software. The project is mounted into a container that has no secrets,
no route to the host or LAN, and a domain-allowlist firewall as its only exit. Secrets are still *usable* (Claude Code works)
because small proxy containers add them to allowed requests on the way out. It is installed by
`git clone <repo> .devcontainer` in a project root and works from a terminal, VS Code or Zed.

## 2. Goals and non-goals

Goals
- G1 Untrusted code in the sandbox can read no real secret and reach nothing on the host except the project files.
- G2 The strongest available isolation is chosen automatically (Kata, then gVisor, then runc).
- G3 Real work stays possible: Claude Code, npm, git, an editor, on several projects at once.
- G4 Few host dependencies; Fedora and Ubuntu first, other platforms best-effort.
- G5 Leaves nothing behind when stopped.

Non-goals
- Defending against a compromised host, a malicious engine or kernel/VM escapes (use Kata or a VM for hostile code).
- Preventing misuse of quota through the proxy while the sandbox runs, or exfiltration through allowed hosts.
- Protecting host-side use of poisoned project files (`package.json` scripts, `.vscode/tasks.json`).
- A Windows-native (non-WSL2) experience.

## 3. Personas

| Persona | Needs | Key flows |
|---|---|---|
| Solo developer on Linux (Fedora/Ubuntu) | One-command start, Claude works without exposing the key, editor integration | `bin/secret login`, `bin/up`, `bin/shell` or Reopen in Container, `bin/down` |
| Security-conscious team member | Auditable guarantees, stronger runtime, a threat model, a self-check | Install Kata/gVisor, `bin/verify`, edit `proxy/rules.conf` and the allowlist |
| macOS / WSL2 user | Same commands, honest statement of weaker isolation | Docker Desktop/Colima or WSL2 with runc inside the VM |
| Maintainer / contributor | Clear invariants, a way to test without an engine, status and history | `CLAUDE.md`, stub-engine tests, `progress.md` |

## 4. Threat model

Assets: API keys and tokens; host files, services and network (LAN, metadata endpoints); other projects; the project itself.
Adversaries: a malicious or compromised npm package; Claude acting on prompt-injected content; a hostile repository.

| Threat | Mitigation | Residual |
|---|---|---|
| Read a key from env, files, `/proc`, `inspect` | Secrets only in proxy tmpfs, placeholders in dev | Passthrough (opt-in) is readable by design |
| Exfiltrate over the network | Internal network, squid allowlist, no raw IPs/private ranges, no external DNS | Any allowed host can receive data |
| Reach host services or LAN | No gateway (Docker 28+), no route, no host mounts | Docker < 28 exposes the bridge address |
| Use the API key with an attacker's requests | Reverse proxy limits upstream host and paths; client credentials dropped | Quota can be spent through the proxy |
| Tamper with the sandbox definition | `.devcontainer` read-only; non-root, no caps | Editor-side trust (VS Code) |
| Plant host-executed git hooks | `.git/hooks` and `.git/config` read-only (`rw-protect-git`) | Other host-executed project files |
| Kernel or container escape | Kata/gVisor when available | Plain runc shares the host kernel |

## 5. Functional requirements

IDs R1–R13 follow the original request. "Acceptance" is how it is shown to be met.

| ID | Requirement | Design | Acceptance |
|---|---|---|---|
| R1 | The project root is inside the deployed `.devcontainer`; no nested `.devcontainer` folder in the repo | Repo root holds `devcontainer.json`, `compose.yaml`, etc.; `PROJECT_DIR` is its parent | `git clone … .devcontainer` then Reopen in Container works |
| R2 | Runs on standard Docker with runc; uses Kata first, gVisor second if available | `detect_runtime` reads engine runtimes; Kata only with usable `/dev/kvm` | `bin/up` reports the runtime; runc fallback prints a warning |
| R3 | Cross-platform where possible, primarily Linux (Fedora, Ubuntu) | bash 3.2-safe scripts, portable helpers, podman detection | Works on Fedora and Ubuntu; macOS/WSL2 best-effort |
| R4 | Claude and other keys/secrets are not accessible inside the container | Secrets staged in proxy tmpfs over stdin; dev has placeholders | `bin/verify`: no real token in env, `/proc`, filesystem or `inspect` |
| R5 | Secrets optionally in the host keyring, or a secrets file in the home directory | `secret-tool`, macOS Keychain, `~/.config/devsandbox/secrets` (mode 600) | `bin/secret set/list/rm` work with each backend; loose file permissions are refused |
| R6 | Scripts to manually start and stop from a terminal | `bin/up`, `bin/down`, `bin/shell`, `bin/status` | Start, shell and stop with no editor |
| R7 | Works terminal-only, in VS Code, and in Zed | `devcontainer.json` with `initializeCommand: bin/prepare`; `bin/up` then attach as fallback | All three flows start a working sandbox |
| R8 | Several devcontainers can run at once without interfering | Project name from a hash of the project path; no published ports or fixed IPs | Two projects up together with distinct names/networks; neither affects the other |
| R9 | Completely cleans up when shut down | `bin/down` removes containers (found by label, whoever started them), network, volumes, tmpfs, run dir, `.env`; `bin/watch` runs it automatically after `dev` stops; state ephemeral by default | `docker ps -a`, `network ls`, `volume ls` show nothing for the project (images aside) |
| R10 | Minimal dependencies | docker/podman + compose, bash, tar, sha256sum/shasum; optional extras | Dependency budget in section 6 holds |
| R11 | Runs `ubuntu:latest` | All Dockerfile targets build `FROM ubuntu:latest` | `bin/verify`/image inspection |
| R12 | Can be deployed and run inside itself, or on bare metal | Scripts need only an engine CLI/socket; host path overrides (`SANDBOX_HOST_PROJECT_DIR`, `SANDBOX_HOST_DIR`); runtime fallback. **Self-nesting from inside a dev container is not designed yet** (see section 11) | Bare metal and from a VM: start works. Nested: a sandbox can start another sandbox from inside the dev container without mounting the host engine socket or running privileged |
| R13 | Security: (a) nothing on the host accessible except project files; (b) `.devcontainer` read-only; (c) a firewall; (d) the standard way of passing secrets preserved; (e) a general-purpose method to use secrets without exposing them; (f) Claude Code runs without the key accessible, via (e) | (a) only host mount is the project; (b) `:ro` bind; (c) internal network + squid allowlist; (d) opt-in `passthrough.env` with warnings; (e) `proxy/rules.conf` reverse proxy + optional mitm substitution; (f) the default `anthropic` rule | `bin/verify` checks each item; `bin/secret` + rules documented |

## 6. Non-functional requirements

- Security: invariants listed in `CLAUDE.md`; secrets never in argv, env or disk of the dev container.
- Portability: Fedora and Ubuntu primary; macOS (Docker Desktop/Colima), WSL2, podman best-effort.
- Dependency budget: required on host: docker (Engine 28+ recommended) or podman, compose v2, bash, tar, sha256sum or shasum. Optional: `secret-tool`, Kata, gVisor. In images: ubuntu packages, the Node official image (build-time), Anthropic's signed apt repo, Oh My Zsh (build-time).
- Usability: one command to start and stop; clear warnings for weaker isolation, passthrough, and missing secrets.

## 7. Architecture summary

```
dev (no secrets) ──▶ secrets-proxy ──▶ allowed upstream API   (adds real credential)
      │            └▶ mitm (optional) ─▶ egress ─▶ allowlist   (swaps placeholders)
      └──────────▶ egress (squid) ───▶ allowlisted hosts
```
- Services: `dev` (`compose.yaml`), `secrets-proxy` (nginx), `egress` (squid), `mitm` (mitmproxy, optional) (`compose.sidecars.yaml`). Sidecars run read-only with no capabilities. Editors start only `dev`, under their own compose project name; `bin/prepare` starts the sidecars and waits until they are healthy. All containers carry the label `devsandbox.project`, which `bin/down`, `bin/shell`, `bin/verify` use to find them.
- Cleanup: an editor only stops containers, so `bin/prepare` starts `bin/watch` (`AUTO_DOWN=1`); once `dev` has been stopped for ~30 s it runs `bin/down`.
- Secret lifecycle: host backend → `bin/prepare` memory → stdin → `inject` → proxy tmpfs → rendered config. Restarting a sidecar clears its secrets; `prepare` re-stages them.
- Runtime selection: Kata (needs `/dev/kvm`) → gVisor → engine default. Sidecars use the engine default unless `SIDECAR_RUNTIME` is set.
- Networking: network created by `prepare` (`--internal`, `gateway_mode_ipv4=isolated` where supported) and removed by `down`; sidecar IPs injected via `extra_hosts` so Kata/gVisor need no embedded DNS.
- Project mount modes: `rw-protect-git` (default), `rw`, `copy` (+ `bin/sync-out`).

## 8. Success metrics and release criteria

Security acceptance (all must pass on Fedora and Ubuntu, with runc and with Kata or gVisor): `bin/verify` reports no FAIL; independent check that no secret value appears in `docker inspect`, process environments, or the dev filesystem.

Operational: cold start after images are built under 30 s (target); at least 3 sandboxes running concurrently without conflicts; zero residue after `bin/down`; `bin/up` idempotent on a running sandbox.

Dependency budget: nothing beyond section 6 required on the host.

Compatibility matrix (target support level):

| | Fedora | Ubuntu | macOS | WSL2 |
|---|---|---|---|---|
| runc | supported | supported | best-effort (VM) | best-effort |
| Kata | supported | supported | n/a | n/a |
| gVisor | supported | supported | n/a | n/a |
| Terminal | supported | supported | best-effort | best-effort |
| VS Code | supported | supported | best-effort | best-effort |
| Zed | supported (if `initializeCommand` runs, else `bin/up` first) | same | best-effort | best-effort |
| podman | best-effort | best-effort | n/a | n/a |

## 9. Traceability

| Requirement | Main files | Verified by |
|---|---|---|
| R1, R7 | `devcontainer.json`, `bin/prepare` | editor flows |
| R2 | `lib/common.sh` (`detect_runtime`) | `bin/up` output, `bin/verify` host view |
| R3, R10 | `lib/common.sh`, `sandbox.conf`, README | cross-platform runs |
| R4, R5, R13(e,f) | `bin/secret`, `bin/prepare`, `proxy/*`, `lib/common.sh` | `bin/verify`, stub tests |
| R6 | `bin/*` | terminal run |
| R8, R9 | `lib/common.sh` (`setup_vars`), `bin/down` | concurrent run, residue check |
| R11 | `Dockerfile` | image build |
| R12 | `lib/common.sh`, `bin/prepare` (host path overrides) | nested run (not yet possible) |
| R13(a–c) | `compose.yaml`, `egress/*`, `lib/verify-inside.sh` | `bin/verify` |
| R13(d) | `bin/prepare`, `compose.yaml` env_file | `bin/verify` passthrough check |

## 10. Milestones

1. Core: compose, images, prepare/up/down/shell, reverse secret proxy, firewall.
2. Secrets: keyring and file backends, `bin/secret`, rules, passthrough.
3. Verification: `bin/verify` on Fedora and Ubuntu with runc, then Kata/gVisor.
4. Editors: VS Code and Zed flows; concurrent sandboxes.
5. Modes: mitm substitution, `copy` mount, persistence.
6. Nesting (R12) design and verification; macOS/WSL2/podman pass.

## 11. Risks and open questions

- **R12 self-nesting.** The dev container deliberately has no engine. Options: rootless podman inside the dev container, or a Kata VM with its own engine; the host engine socket must never be mounted. Needs a design decision and test.
- The devcontainer CLI probably ignores `COMPOSE_PROJECT_NAME` from `.env` and uses its own project name. The design no longer depends on it (labels, sidecars in a separate compose file, fixed volume name), but it has not been confirmed on a real host.
- `bin/watch` cleans up after any stop of `dev` (also a manual `docker stop`), and a first start that takes longer than `DSB_WATCH_START` (900 s) is cleaned up too. Behaviour unconfirmed with real editors.
- Zed may not run `initializeCommand`.
- Zed's terminal may not inherit the container env or the passwd shell; `remoteEnv` for the env is a guess, unconfirmed; the shell is not fixed. `remoteEnv` blocks mitm mode and API-key auth under editors.
- The Claude apt signer fingerprint in the Dockerfile is unverified.
- Docker below 28 cannot hide the bridge address.
- Rootless podman needs uid mapping and runtime discovery work.
- `inject.sh` accepts only `[A-Za-z0-9._~+/=:-]` in secret values; other tokens are rejected.
- mitm mode (CA handling, upstream chaining through squid) has never run.
