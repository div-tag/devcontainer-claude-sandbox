# Style guide: JSON

## Adopted guide

[Google JSON style guide](https://google.github.io/styleguide/jsoncstyleguide.xml) for structure and naming, with these overrides:

- Formatting is whatever `prettier` produces; do not hand-format.
- `devcontainer.json` is read by both VS Code and Zed. Use only the spec subset listed in `docs/compatibility.md`, and no comments.

## Tooling

- `prettier --check` with `.prettierrc`, run by `tests/test-lint.sh` over `*.json` and `.prettierrc`.

## Conventions

- Two-space indentation, double quotes, no trailing commas.
- Keys follow the schema of the tool reading the file (for example `remoteUser` in `devcontainer.json`).
- VS Code-only settings go under `customizations.vscode`.

## Documentation

- JSON cannot hold comments. Explain any non-obvious setting in `docs/compatibility.md` or `docs/decisions.md`.
- Every `runArgs` entry must be explained in `docs/compatibility.md` (checked by `tests/test-docs.sh`).

## Examples

Good:

```json
{ "remoteUser": "dev" }
```

Bad:

```json
{ remoteUser: 'dev', }
```
