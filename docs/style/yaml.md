# Style guide: YAML (Compose files)

## Adopted guide

The [Compose Specification](https://compose-spec.io/) for structure, with Docker's convention of naming the entry point `compose.yaml`. There is no official Compose style guide, so the conventions below were collected from Docker's documentation and common practice; re-check them against the specification when they look wrong. Local overrides:

- Formatting is whatever `prettier` produces; do not hand-format.
- No top-level `version:` key (obsolete).

## Tooling

- `prettier --check` (formatting) and `yamllint -c .yamllint.yaml` (lint), run by `tests/test-lint.sh` over `*.yaml` and `*.yml`. `yamllint` is installed in the Dockerfile linters section.
- `docker compose config -q` validates `compose/compose.yaml` when Docker is available (`tests/test-lint.sh`).

## Conventions

- Name the entry point `compose.yaml` and included parts `compose.<name>.yaml`. Compose files live in `compose/`.
- Two-space indentation, spaces only, LF line endings (matches `.editorconfig`). Quote `a:b` scalars such as ports and volume mappings.
- Service key order: `build` or `image`, `command` or `entrypoint`, `runtime`, `devices` and `security_opt`, `environment`, then `volumes`. Top-level `volumes:` comes last.
- No secrets in Compose files. Pin image tags, except where `docs/decisions.md` justifies otherwise.
- Settings that depend on the container runtime go in `compose/runtime/*.yaml`, never in `compose.dev.yaml`.

## Documentation

- Start each file with a comment saying what it is and which script writes or reads it.
- Explain non-obvious settings in `docs/compatibility.md` or `docs/decisions.md`.

## Examples

Good:

```yaml
services:
  dev:
    command: sleep infinity
    volumes:
      - "../..:/workspaces/project"
```

Bad:

```yaml
version: "3"
services:
    dev:
        ports: [8080:8080]
```
