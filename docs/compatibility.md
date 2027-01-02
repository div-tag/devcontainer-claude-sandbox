# Compatibility

Status key: **tested** means verified by hand or by `tests/test-verify.sh`; **untested** means expected to work but not yet checked. Update this file whenever you test something.

## Editors

- VS Code with the Dev Containers extension: untested.
- Zed native devcontainer support: untested. Zed ignores `customizations.vscode`. Whether Zed honors `runArgs` is unverified.
- Allowed `devcontainer.json` fields: `name`, `build`, `remoteUser`, `runArgs`, and `customizations.vscode`. Adding others requires checking Zed support first and recording it here.
- Neither editor auto-detects a `devcontainer.json` at the repo root. It works once deployed at `.devcontainer/`. To work on this repo itself, use the devcontainer CLI with `--config`, as `tests/test-verify.sh` does.

## runArgs

These are needed so rootless Podman can run inside the container. The exact minimal set is determined by testing.

- `--device=/dev/fuse`: gives `fuse-overlayfs` the FUSE device for container storage.
- `--security-opt=seccomp=unconfined`: Docker's default seccomp profile blocks the user-namespace syscalls rootless Podman needs. A narrower profile may replace this.
- `--security-opt=apparmor=unconfined`: Ubuntu hosts restrict unprivileged user namespaces through AppArmor. Harmless on hosts without AppArmor.

## Host runtimes

- Linux with Docker Engine: untested.
- macOS with Docker Desktop or Colima, including Apple Silicon: untested. Nested Podman may need different settings.
- Windows with WSL2: untested. Keep the repo in the WSL filesystem, not under `/mnt/c`.
- Rootless Podman as the outer runtime: untested. UID mapping may differ from Docker.

## Command line

- `bin/up` and `bin/down` with Docker Engine on Linux: untested.
- `bin/up` and `bin/down` with Podman as the outer runtime (`--userns=keep-id`): untested.
- macOS hosts: untested.
- Dry-run checks of the generated commands pass in `tests/test-cli.sh`.
