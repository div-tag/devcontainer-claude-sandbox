#!/bin/sh
# Check the command-line launchers bin/up and bin/down. Runs anywhere; the
# dry-run checks need no container runtime. With CLI_E2E=1 (set by
# `tests/run.sh --e2e`) it also starts a real container, and needs docker or
# podman. Set CONTAINER_RUNTIME to force a runtime.
set -eu

cd "$(dirname "$0")/.."

status=0
fail() {
  echo "cli: $1" >&2
  status=1
}

for f in bin/up bin/down bin/lib/common.sh; do
  sh -n "$f" || fail "$f has a syntax error"
done
for f in bin/up bin/down; do
  [ -x "$f" ] || fail "$f is not executable"
  sh "$f" --help >/dev/null || fail "$f --help failed"
done

out=$(UP_DRY_RUN=1 CONTAINER_RUNTIME=docker sh bin/up -- id -u) ||
  fail "bin/up dry run failed"

# Every runArgs entry of devcontainer.json must reach the run command.
for arg in $(grep -o '"--[^"]*"' devcontainer.json | tr -d '"'); do
  printf '%s\n' "$out" | grep -F " run " | grep -qF -- " $arg " ||
    fail "bin/up does not pass runArgs entry '$arg'"
done
printf '%s\n' "$out" | grep -qF " exec " || fail "bin/up does not exec a command"

out=$(UP_DRY_RUN=1 CONTAINER_RUNTIME=podman sh bin/up) ||
  fail "bin/up podman dry run failed"
printf '%s\n' "$out" | grep -qF -- "--userns=keep-id" ||
  fail "bin/up does not add --userns=keep-id for podman"

UP_DRY_RUN=1 CONTAINER_RUNTIME=docker sh bin/down >/dev/null ||
  fail "bin/down dry run failed"

if [ "${CLI_E2E:-0}" = "1" ]; then
  echo "== real up and down"
  got=$(sh bin/up -- id -u) || fail "bin/up failed"
  [ "$got" != "0" ] || fail "bin/up runs as root"
  [ "$got" = "" ] && fail "bin/up printed no uid"
  sh bin/down || fail "bin/down failed"
fi

[ "$status" -eq 0 ] && echo "cli: OK"
exit "$status"
