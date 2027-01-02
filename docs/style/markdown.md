# Style guide: Markdown

## Adopted guide

[Google Markdown style guide](https://google.github.io/styleguide/docguide/style.html), with these overrides:

- Long lines are allowed (`MD013` is off). Write one paragraph per line, no hard wrapping.
- Lists use `-`; numbered lists use `1.`.

## Tooling

- `prettier --check` for formatting, configured by `.prettierrc`.
- `markdownlint` for structure, configured by `.markdownlint.json`.
- Both run from `tests/test-lint.sh` over `*.md`.

## Conventions

- One `#` heading per file, first line of the file. Do not skip heading levels.
- Blank lines around headings, lists, and code fences. Every fence has a language.
- Prefer lists over tables, because table alignment is reformatted by prettier.
- Write commands and file names in backticks. Use relative links between docs.

## Documentation

- Files in `docs/` are linked from README.md or AGENTS.md so they are discoverable.
- Decisions go in `docs/decisions.md`; compatibility facts go in `docs/compatibility.md`.

## Examples

Good:

```markdown
## Install

Run `git subtree add --prefix=.devcontainer <url> main --squash`.
```

Bad:

```markdown
Install
=======
run git subtree add...
```
