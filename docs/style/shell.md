# Style guide: shell

## Adopted guide

[Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html), with these overrides:

- Target POSIX `sh` (`#!/bin/sh`), not bash. No arrays, `[[ ]]`, `local`, or process substitution. Scripts must run on macOS and Ubuntu without extra installs.
- Two-space indentation, as set in `.editorconfig`.

## Tooling

- `shellcheck -s sh` for linting.
- `shfmt -ln posix -d` for formatting, reading indentation from `.editorconfig`.
- Both run from `tests/test-lint.sh` over `*.sh`.

## Conventions

- Start with a one-line purpose comment, then `set -eu`.
- Scripts in `tests/` change to the repo root with `cd "$(dirname "$0")/.."`.
- Quote every expansion. Use `printf` over `echo` for anything but plain messages.
- Errors go to stderr and exit non-zero with a message saying what to do next.
- Files are named in lowercase with hyphens, for example `test-docs.sh`.

## Documentation

- Every script opens with a comment stating what it does and where it must run.
- Environment variables a script reads are listed in that header comment.
- New scripts are mentioned in AGENTS.md if agents are expected to run them.

## Examples

Good:

```sh
#!/bin/sh
# Print the repo root. Runs anywhere git is installed.
set -eu
git rev-parse --show-toplevel
```

Bad:

```bash
#!/bin/bash
files=(a b c)
[[ -n $1 ]] && echo ${files[@]}
```
