#!/bin/sh
# Docs must agree with the actual config:
#   - the base image is recorded in docs/decisions.md
#   - remoteUser is stated in README.md
#   - every runArgs entry is explained in docs/compatibility.md
#   - production files do not reference tests/
#   - every tool in the Dockerfile DOC-TOOLS line is really installed and
#     explained in docs/decisions.md
set -eu

cd "$(dirname "$0")/.."

status=0
fail() {
  echo "check-docs: $1" >&2
  status=1
}

base=$(sed -n 's/^FROM \([^ ]*\).*/\1/p' Dockerfile | head -n 1)
grep -qF "\`$base\`" docs/decisions.md ||
  fail "base image '$base' is not recorded in docs/decisions.md"

user=$(sed -n 's/.*"remoteUser"[^"]*"\([^"]*\)".*/\1/p' devcontainer.json)
grep -qF "\`$user\`" README.md ||
  fail "remoteUser '$user' is not stated in README.md"

for arg in $(grep -o '"--[^"]*"' devcontainer.json | tr -d '"'); do
  grep -qF "\`$arg\`" docs/compatibility.md ||
    fail "runArgs entry '$arg' is not explained in docs/compatibility.md"
done

# Production files must not depend on tests.
if grep -rn "tests/" Dockerfile devcontainer.json bin; then
  fail "production files (Dockerfile, devcontainer.json, bin/) must not reference tests/"
fi

tools=$(sed -n 's/^# DOC-TOOLS: *//p' Dockerfile)
[ -n "$tools" ] || fail "Dockerfile has no '# DOC-TOOLS:' line"
for tool in $tools; do
  # Occurrences beyond the DOC-TOOLS line prove the tool is installed.
  [ "$(grep -cF -- "$tool" Dockerfile)" -ge 2 ] ||
    fail "DOC-TOOLS lists '$tool' but the Dockerfile never installs it"
  grep -qF "\`$tool\`" docs/decisions.md ||
    fail "tool '$tool' is not explained in docs/decisions.md"
done

[ "$status" -eq 0 ] && echo "check-docs: OK"
exit "$status"
