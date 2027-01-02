#!/bin/sh
# Check a commit message subject against Conventional Commits.
# Usage: sh tests/test-commit-msg.sh "feat(docs): add thing"
#        sh tests/test-commit-msg.sh -f path/to/message-file
# Run before committing; there are no git hooks.
set -eu

if [ "${1:-}" = "-f" ]; then
  subject=$(head -n 1 "${2:?message file required}")
else
  subject=${1:?commit message required}
fi

case "$subject" in
  Merge\ * | Revert\ * | fixup!\ * | squash!\ *) exit 0 ;;
esac

pattern='^(feat|fix|docs|style|refactor|perf|test|build|ci|chore|revert)(\([a-z0-9._-]+\))?!?: .+'
if ! printf '%s\n' "$subject" | grep -Eq "$pattern"; then
  echo "commit message must follow Conventional Commits, e.g." >&2
  echo "  feat(docs): add style guide" >&2
  echo "  types: feat fix docs style refactor perf test build ci chore revert" >&2
  exit 1
fi
