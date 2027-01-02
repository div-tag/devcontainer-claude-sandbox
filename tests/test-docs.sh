#!/bin/sh
# Docs must agree with the actual config:
#   - the base image is recorded in docs/decisions.md
#   - remoteUser is stated in README.md
#   - every top-level devcontainer.json field is allowed in docs/compatibility.md
#   - every runtime setting in compose/runtime/ is explained there too
#   - production files do not reference tests/
#   - Docker and Compose files live in compose/ (except devcontainer.json)
#   - compose.dev.yaml holds no runtime-specific keys
#   - every tool in the Dockerfile DOC-TOOLS line is really installed and
#     explained in docs/decisions.md
set -eu

cd "$(dirname "$0")/.."

status=0
fail() {
  echo "check-docs: $1" >&2
  status=1
}

dockerfile=compose/Dockerfile

base=$(sed -n 's/^FROM \([^ ]*\).*/\1/p' "$dockerfile" | head -n 1)
grep -qF "\`$base\`" docs/decisions.md ||
  fail "base image '$base' is not recorded in docs/decisions.md"

user=$(sed -n 's/.*"remoteUser"[^"]*"\([^"]*\)".*/\1/p' devcontainer.json)
grep -qF "\`$user\`" README.md ||
  fail "remoteUser '$user' is not stated in README.md"

# Top-level fields (two-space indent, as prettier formats them).
for field in $(sed -n 's/^  "\([A-Za-z]*\)":.*/\1/p' devcontainer.json); do
  grep -qF "\`$field\`" docs/compatibility.md ||
    fail "devcontainer.json field '$field' is not allowed in docs/compatibility.md"
done

# List entries and environment keys in the runtime templates.
settings=$(sed -n 's/^      - \(.*\)/\1/p; s/^      \([A-Z_]*\):.*/\1/p' compose/runtime/*.yaml | sort -u)
for s in $settings; do
  grep -qF "\`$s\`" docs/compatibility.md ||
    fail "runtime setting '$s' is not explained in docs/compatibility.md"
done

# Production files must not depend on tests.
if grep -rn "tests/" compose devcontainer.json bin; then
  fail "production files (compose/, devcontainer.json, bin/) must not reference tests/"
fi

# Temporary files belong under state_dir (tmpfs or cache), made by common.sh.
if grep -rn '/tmp\|mktemp' bin | grep -v '^bin/lib/common.sh:'; then
  fail "bin/ must not use /tmp or mktemp outside bin/lib/common.sh"
fi
if grep -rn 'rm -rf\|rm -r ' bin; then
  fail "bin/ must delete files one by one, not recursively"
fi

# Docker and Compose files belong in compose/.
for f in $(git ls-files --cached --others --exclude-standard); do
  case "$f" in
    compose/*) ;;
    Dockerfile | */Dockerfile | *.Dockerfile | .dockerignore | */.dockerignore | compose*.y*ml | */compose*.y*ml | docker-compose*)
      fail "'$f' is a Docker or Compose file outside compose/"
      ;;
  esac
done

# Runtime-specific settings must come only from runtime.yaml.
if grep -nE '^ +(runtime|devices|security_opt):' compose/compose.dev.yaml; then
  fail "compose/compose.dev.yaml must not set runtime, devices or security_opt"
fi

tools=$(sed -n 's/^# DOC-TOOLS: *//p' "$dockerfile")
[ -n "$tools" ] || fail "$dockerfile has no '# DOC-TOOLS:' line"
for tool in $tools; do
  # Occurrences beyond the DOC-TOOLS line prove the tool is installed.
  [ "$(grep -cF -- "$tool" "$dockerfile")" -ge 2 ] ||
    fail "DOC-TOOLS lists '$tool' but the Dockerfile never installs it"
  grep -qF "\`$tool\`" docs/decisions.md ||
    fail "tool '$tool' is not explained in docs/decisions.md"
done

[ "$status" -eq 0 ] && echo "check-docs: OK"
exit "$status"
