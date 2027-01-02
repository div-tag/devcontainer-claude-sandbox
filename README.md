# devcontainer

A minimal, language-agnostic development container for VS Code and Zed, based on Ubuntu. It runs as the non-root user `dev` and can run rootless Podman inside itself.

## Requirements

- git
- Docker or Podman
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

## Customize

Fork this repo and edit the files. There is no configuration layer.

## Nested containers

`devcontainer.json` passes a few `runArgs` so rootless Podman works inside. See [docs/compatibility.md](docs/compatibility.md) for why, and for tested platforms.

## Maintaining

See [AGENTS.md](AGENTS.md) for rules, [docs/decisions.md](docs/decisions.md) for the decision log, and [docs/style/INDEX.md](docs/style/INDEX.md) for style guides. Work inside the container and run `sh tests/run.sh` (add `--e2e` to build and test the container).
