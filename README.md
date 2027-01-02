# devcontainer

A minimal, language-agnostic development container for VS Code and Zed, based on Ubuntu. It runs as the non-root user `dev` and can run rootless Podman inside itself.

## Requirements

- git
- Docker or Podman, with the Compose plugin
- VS Code with the Dev Containers extension, or Zed

Works on Linux, macOS, and Windows via WSL2. On WSL2, keep your project in the WSL filesystem rather than under `/mnt/c`.

## Add to a project

Run these from the root of your project:

```sh
git subtree add --prefix=.devcontainer <repo-url> main --squash
```

Update later:

```sh
git subtree pull --prefix=.devcontainer <repo-url> main --squash
```

Or use a submodule:

```sh
git submodule add <repo-url> .devcontainer
```

Then open the project in VS Code and choose "Reopen in Container", or open it in Zed and accept the devcontainer prompt.

The repo also contains maintainer files (AGENTS.md, docs/, tests/). They land in `.devcontainer/` and are harmless.

## Run from the command line

Without an editor, run these on the host from anywhere inside the project:

```sh
.devcontainer/bin/up                # build, start, and open a shell as dev
.devcontainer/bin/up -- git status  # run one command instead
.devcontainer/bin/down              # stop and remove the container
```

`bin/up` uses Docker or Podman, whichever is installed (set `CONTAINER_RUNTIME` to choose), through the same Compose files as the editors. It picks the strongest container runtime that works (Kata, then gVisor, then the engine default; force one with `DEVCONTAINER_RUNTIME=default|kata|gvisor`), rebuilds the image every time so Dockerfile changes apply, and mounts the project at `/workspaces/project`.

## Customize

Fork this repo and edit the files (Docker and Compose files are in `compose/`). There is no configuration layer.

## Nested containers

The Compose files in `compose/` pass a few device and security settings so rootless Podman works inside. See [docs/compatibility.md](docs/compatibility.md) for why, for runtime selection, and for tested platforms.

## Maintaining

See [AGENTS.md](AGENTS.md) for rules, [docs/decisions.md](docs/decisions.md) for the decision log, and [docs/style/INDEX.md](docs/style/INDEX.md) for style guides. Work inside the container and run `sh tests/run.sh` (add `--e2e` to build and test the container).
