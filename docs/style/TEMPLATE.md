# Style guide: LANGUAGE

Copy this file to `docs/style/<lang>.md`, fill in every section, and add the language to `INDEX.md`. The section headings below are required and checked by `tests/test-style-index.sh`.

## Adopted guide

Name and link the established external guide this language follows, then list local overrides of it.

## Tooling

Formatter and linter names, the config file that enforces them, and where they are wired into `tests/test-lint.sh`. The tools must be installed in the Dockerfile and listed in its `DOC-TOOLS` line.

## Conventions

Naming, file layout, and anything the tools cannot check.

## Documentation

What must be documented for code in this language: file headers, usage comments, README entries.

## Examples

Short good and bad snippets an agent can pattern-match against.
