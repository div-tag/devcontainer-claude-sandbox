#!/bin/sh
# Choose the container runtime (kata, then gVisor, then the engine default) and
# write compose's runtime.yaml for it. Run by bin/up and by devcontainer.json
# (initializeCommand) on the host. Usage: sh bin/lib/detect-runtime.sh
# Environment: CONTAINER_RUNTIME (docker or podman), DEVCONTAINER_RUNTIME
# (default, kata or gvisor: skip probing), UP_DRY_RUN=1 (probe nothing).
# The output path follows the same rule as compose/compose.yaml: the first set
# of XDG_RUNTIME_DIR, XDG_CACHE_HOME, then ~/.cache.
set -eu

repo=$(cd "$(dirname "$0")/../.." && pwd -P)
# shellcheck source=common.sh
. "$repo/bin/lib/common.sh"

out_dir="${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}/devcontainer"
out="$out_dir/runtime.yaml"

# Write runtime.yaml from the template for kind $1 with runtime name $2.
write() {
  mkdir -p "$out_dir" || {
    echo "detect-runtime: cannot create $out_dir" >&2
    exit 1
  }
  tmp=$(mktemp "$out_dir/runtime.XXXXXX") || exit 1
  sed "s|RUNTIME_NAME|$2|" "$repo/compose/runtime/$1.yaml" >"$tmp"
  # Rootless Podman outside: keep the host uid so the mount is writable.
  case "$(basename "$rt")" in podman) printf '    userns_mode: keep-id\n' >>"$tmp" ;; esac
  chmod 644 "$tmp"
  mv "$tmp" "$out"
}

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

if [ -n "${DEVCONTAINER_RUNTIME:-}" ]; then
  kind="$DEVCONTAINER_RUNTIME"
  case "$kind" in
    default) name="" ;;
    kata) name=$(registered kata | head -n 1) ;;
    gvisor) name=$(registered gvisor | head -n 1) ;;
    *)
      echo "detect-runtime: DEVCONTAINER_RUNTIME must be default, kata or gvisor" >&2
      exit 2
      ;;
  esac
  [ "$kind" = default ] || name=${name:-$(if [ "$kind" = kata ]; then echo kata; else echo runsc; fi)}
  write "$kind" "$name"
  echo "detect-runtime: $kind (forced), $out"
  exit 0
fi

if [ "${UP_DRY_RUN:-0}" = "1" ]; then
  echo "detect-runtime: dry run, would probe kata, gvisor, default; output $out"
  exit 0
fi

# The default runtime first: compose needs runtime.yaml to build the image.
write default ""
run "$rt" compose -p "$container" -f "$compose_file" build dev >&2

for kind in kata gvisor; do
  name=$(registered "$kind" | head -n 1)
  [ -n "$name" ] || continue
  write "$kind" "$name"
  # Same settings as the real container, including nested Podman.
  if "$rt" compose -p "$container" -f "$compose_file" run --rm --no-deps -T dev podman info >/dev/null 2>&1; then
    echo "detect-runtime: $kind ($name), $out"
    exit 0
  fi
  echo "detect-runtime: $kind ($name) is registered but failed the smoke test" >&2
done

write default ""
echo "detect-runtime: default, $out"
