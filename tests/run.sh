#!/bin/sh
# Single entry point for all tests. Run inside the devcontainer.
# Usage: sh tests/run.sh [--e2e] [--msg "<commit message>"] [name ...]
#   (no names)  run every test except the slow and message-based ones
#   --e2e       also run the container build test (test-verify.sh)
#   --msg MSG   also check a commit message (test-commit-msg.sh)
#   name        run only tests/test-<name>.sh, e.g. `docs` or `lint`
# Every test is a file named tests/test-<name>.sh. Tests never live elsewhere.
set -eu

cd "$(dirname "$0")/.."

e2e=0
msg=""
names=""
while [ $# -gt 0 ]; do
  case "$1" in
    --e2e) e2e=1 ;;
    --msg)
      msg=${2:?--msg needs a message}
      shift
      ;;
    -h | --help)
      sed -n '2,9p' "$0"
      exit 0
      ;;
    -*)
      echo "run: unknown option $1" >&2
      exit 2
      ;;
    *) names="$names $1" ;;
  esac
  shift
done

# Temporary files go to the tmpfs or cache folder (see bin/lib/common.sh),
# never /tmp. Tests get one directory, TEST_TMP, removed on exit.
repo=$PWD
# shellcheck source=../bin/lib/common.sh
. bin/lib/common.sh
mkdir -p "$(state_dir)"
TEST_TMP=$(mktemp -d "$(state_dir)/test.XXXXXX")
export TEST_TMP
trap 'find "$TEST_TMP" -delete; prune_state' EXIT

layout_status=0
# Naming: everything in tests/ is run.sh or test-<name>.sh.
for f in tests/*; do
  case "$f" in
    tests/run.sh | tests/test-*.sh) ;;
    *)
      echo "run: '$f' must be named test-<name>.sh (or be tests/run.sh)" >&2
      layout_status=1
      ;;
  esac
done
# Location: test files exist only under tests/.
for f in $(git ls-files --cached --others --exclude-standard); do
  case "$f" in
    tests/*) ;;
    test-*.sh | */test-*.sh)
      echo "run: '$f' is a test outside tests/" >&2
      layout_status=1
      ;;
  esac
done

if [ -z "$names" ]; then
  for t in tests/test-*.sh; do
    n=${t#tests/test-}
    n=${n%.sh}
    case "$n" in
      verify) [ "$e2e" -eq 1 ] || continue ;;
      commit-msg) [ -n "$msg" ] || continue ;;
    esac
    names="$names $n"
  done
else
  case " $names " in *" verify "*) ;; *) [ "$e2e" -eq 0 ] || names="$names verify" ;; esac
  case " $names " in *" commit-msg "*) ;; *) [ -z "$msg" ] || names="$names commit-msg" ;; esac
fi

run_test() {
  case "$1" in
    commit-msg) sh "tests/test-$1.sh" "$msg" ;;
    cli) CLI_E2E="$e2e" sh "tests/test-$1.sh" ;;
    *) sh "tests/test-$1.sh" ;;
  esac
}

passed=0
failed=0
failed_names=""
for n in $names; do
  t="tests/test-$n.sh"
  if [ ! -f "$t" ]; then
    echo "run: no test named '$n'. Available:" >&2
    ls tests | sed -n 's/^test-\(.*\)\.sh$/  \1/p' >&2
    exit 2
  fi
  echo "=== $n"
  if run_test "$n"; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    failed_names="$failed_names $n"
  fi
done

if [ "$layout_status" -ne 0 ]; then
  failed=$((failed + 1))
  failed_names="$failed_names layout"
fi

echo "=== summary: $passed passed, $failed failed${failed_names:+ (}${failed_names# }${failed_names:+)}"
[ "$failed" -eq 0 ]
