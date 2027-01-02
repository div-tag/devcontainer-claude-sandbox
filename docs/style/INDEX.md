# Style guide index

Every file in this repo must match a pattern under **Mapped** or **Exempt**. `tests/test-style-index.sh` enforces this. A file that matches neither means there is no style guide for its language: stop and interview the user before writing it (see AGENTS.md).

Format: one list entry per line, with the glob in backticks, then a colon, then the value. Globs use shell `case` matching, where `*` also matches `/`. Keep the section headings exactly as they are.

## Mapped

Value is the guide file in this directory.

- `*.sh`: shell.md
- `bin/up`: shell.md
- `bin/down`: shell.md
- `Dockerfile`: dockerfile.md
- `*.Dockerfile`: dockerfile.md
- `*.md`: markdown.md
- `*.json`: json.md
- `.prettierrc`: json.md

## Exempt

Value is the reason. Exempt files need no guide.

- `LICENSE`: license text, not authored style
- `.gitignore`: plain pattern list
- `.gitattributes`: plain attribute list
- `.editorconfig`: tool config, formatting is defined by the file itself
- `.hadolint.yaml`: tiny tool config, each ignore carries a comment
- `.dockerignore`: plain pattern list
