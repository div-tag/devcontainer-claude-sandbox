#!/bin/sh
# Choose the container runtime (kata, then gVisor, then the engine default) and
# write the runtime.yaml that compose/compose.yaml includes. Usage:
#   sh bin/lib/detect-runtime.sh          for editors: writes the "auto" instance
#   sh bin/lib/detect-runtime.sh --cli    for bin/up: writes this project's
#                                         instance for the chosen kind
# Prints the chosen kind (default, kata or gvisor) on stdout; everything else
# goes to stderr.
# Environment: CONTAINER_RUNTIME (docker or podman), DEVCONTAINER_RUNTIME
# (default, kata or gvisor: skip probing), UP_DRY_RUN=1 (write nothing).
set -eu

repo=$(cd "$(dirname "$0")/../.." && pwd -P)
# shellcheck source=common.sh
. "$repo/bin/lib/common.sh"
help_flag "$@"
need_engine
exec 3>&1 1>&2

# Print the runtime name the engine registers for kind $1, if any.
registered() {
  case "$(basename "$rt")" in
    podman)
      case "$1" in
        kata) command -v kata-runtime || command -v kata ;;
        gvisor) command -v runsc ;;
      esac
      ;;
    *)
      "$rt" info --format '{{json .Runtimes}}' 2>/dev/null |
        grep -o '"[A-Za-z0-9_.-]*":{' | tr -d '":{' |
        case "$1" in
          kata) grep -m1 -E '^(kata|io\.containerd\.kata)' ;;
          gvisor) grep -m1 -E '^(runsc|gvisor)' ;;
        esac
      ;;
  esac 2>/dev/null || true
}

# Write the runtime file of the final instance and report the choice.
finish() { # $1 = kind, $2 = runtime name
  _kind=$1
  if [ "$mode" = "--cli" ]; then _rid=$(instance_id "$_kind"); else _rid=auto; fi
  write_runtime "$_rid" "$_kind" "$2"
  echo "detect-runtime: $_kind ${2:+($2) }-> $(runtime_file "$_rid")"
  printf '%s\n' "$_kind" >&3
  exit 0
}

mode="${1:-}"

if [ -n "${DEVCONTAINER_RUNTIME:-}" ]; then
  case "$DEVCONTAINER_RUNTIME" in
    default) finish default "" ;;
    kata | gvisor)
      found=$(registered "$DEVCONTAINER_RUNTIME" | head -n 1)
      if [ "$DEVCONTAINER_RUNTIME" = kata ]; then fallback=kata; else fallback=runsc; fi
      finish "$DEVCONTAINER_RUNTIME" "${found:-$fallback}"
      ;;
    *)
      echo "detect-runtime: DEVCONTAINER_RUNTIME must be default, kata or gvisor" >&2
      exit 2
      ;;
  esac
fi

if [ "${UP_DRY_RUN:-0}" = "1" ]; then
  echo "detect-runtime: dry run, would probe kata, gvisor, default"
  finish default ""
fi

# Candidates are tried under a throwaway instance that is always removed.
probe="$prefix-probe-$$"
trap 'remove_instance "$probe" || true' EXIT
trap 'exit 1' INT TERM HUP

# The image builds the same whatever the runtime, and compose needs a file.
write_runtime "$probe" default ""
compose "$probe" build dev

for kind in kata gvisor; do
  found=$(registered "$kind" | head -n 1)
  [ -n "$found" ] || continue
  write_runtime "$probe" "$kind" "$found"
  # Same settings as the real container, including nested Podman.
  if compose "$probe" run --rm --no-deps -T dev podman info >/dev/null 2>&1; then
    finish "$kind" "$found"
  fi
  echo "detect-runtime: $kind ($found) is registered but failed the smoke test"
done

finish default ""
