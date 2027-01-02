# Compatibility

Status key: **tested** means verified by hand or by `tests/test-verify.sh`; **untested** means expected to work but not yet checked. Update this file whenever you test something.

## Editors

- VS Code with the Dev Containers extension: untested.
- Zed native devcontainer support: untested. Zed ignores `customizations.vscode`. Whether Zed honors Compose-based configs and `initializeCommand` is unverified.
- Allowed `devcontainer.json` fields: `name`, `dockerComposeFile`, `service`, `workspaceFolder`, `remoteUser`, `shutdownAction`, `initializeCommand`, and `customizations` (only `customizations.vscode`). Adding others requires checking Zed support first and recording it here.
- `initializeCommand` runs on the host, before the container is created, in the project folder. It runs `bin/lib/editor.sh init`, so it must stay POSIX `sh` and work on Linux, macOS, and WSL2.
- Editor cleanup: `shutdownAction` is `stopCompose`, which only stops the container. `editor.sh` starts a detached watcher that removes the stopped container, its image and network once the editor has stopped it, and every open first sweeps stopped containers of the project. If the watcher dies (editor kills the process group, reboot, logout), the next open or `bin/down` cleans up. Containers are found by the `devcontainer.local_folder` label that VS Code and the devcontainer CLI set; Zed support for the label, `shutdownAction` and the watcher is untested.
- Neither editor auto-detects a `devcontainer.json` at the repo root. It works once deployed at `.devcontainer/`. To work on this repo itself, use the devcontainer CLI with `--config`, as `tests/test-verify.sh` does.

## Compose

- Requires Docker Compose v2 with `include` that accepts a list of paths (v2.20 or later), or `podman compose` backed by it. `podman-compose` may not support `include`: untested.
- `compose/compose.yaml` includes `compose/compose.dev.yaml` (the `dev` service) and a generated `runtime.yaml` that overrides only runtime-dependent values. Each instance (`<project>-devcontainer-<kind>`, or `auto` for editors) has its own file, written to `$XDG_RUNTIME_DIR/devcontainer/<instance>/`, else `$XDG_CACHE_HOME/devcontainer/`, else `~/.cache/devcontainer/`. Both `bin/lib/common.sh` and `compose.yaml` use the same nested default rule, and all temporary files go there too.
- Whether `include` merges the listed files as base plus overrides, and resolves relative paths against `compose/`, is verified by `tests/test-verify.sh` on a host with Compose: untested until then.
- The project is mounted at `/workspaces/project`. Editors mount the parent of the folder holding this repo; `bin/up` passes `PROJECT_DIR` for the git toplevel.
- Several runtimes can run next to each other for one project. `bin/down` removes everything created by `bin/up`; the base image and build cache stay.

## Container runtimes

The detector prefers `kata`, then `gvisor` (`runsc`), then the engine's default runtime. A runtime is used only if it is registered and a throwaway container started with its settings can run `podman info`.

- Engine default (Docker `runc`, Podman `crun`): untested.
- Kata Containers: untested. Template `compose/runtime/kata.yaml`.
- gVisor: untested. Template `compose/runtime/gvisor.yaml`.
- Force one with `DEVCONTAINER_RUNTIME=default|kata|gvisor`.

## Runtime settings

These are needed so rootless Podman can run inside the container. The exact minimal set is determined by testing.

- `/dev/fuse`: gives `fuse-overlayfs` the FUSE device for container storage. Only in the default template; Kata and gVisor cannot pass it through usefully.
- `seccomp=unconfined`: Docker's default seccomp profile blocks the user-namespace syscalls rootless Podman needs. A narrower profile may replace this.
- `apparmor=unconfined`: Ubuntu hosts restrict unprivileged user namespaces through AppArmor. Harmless on hosts without AppArmor.
- `STORAGE_DRIVER`: set to `vfs` under Kata and gVisor, so nested Podman does not need `/dev/fuse`. Slower and uses more disk than overlay.

## Host runtimes

- Linux with Docker Engine: untested.
- macOS with Docker Desktop or Colima, including Apple Silicon: untested. Nested Podman may need different settings.
- Windows with WSL2: untested. Keep the repo in the WSL filesystem, not under `/mnt/c`.
- Rootless Podman as the outer runtime: untested. The detector adds `userns_mode: keep-id` to `runtime.yaml`; UID mapping may differ from Docker.

## Command line

- `bin/up` and `bin/down` with Docker Engine on Linux: untested.
- `bin/up` and `bin/down` with Podman as the outer runtime: untested.
- macOS hosts: untested.
- Dry-run checks of the generated commands, and the runtime detector against a stub engine, pass in `tests/test-cli.sh`.
