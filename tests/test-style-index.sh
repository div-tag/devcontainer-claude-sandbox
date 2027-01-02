#!/bin/sh
# Every file must be mapped to a style guide or explicitly exempt in
# docs/style/INDEX.md, and every guide must contain the sections required
# by docs/style/TEMPLATE.md.
set -eu

cd "$(dirname "$0")/.."

index=docs/style/INDEX.md
status=0

# Print "pattern guide" (mapped) or "pattern reason" (exempt) for a section.
entries() {
  awk -v sec="$1" '
    /^## / { cur = $2 }
    cur == sec && /^- `/ {
      split($0, a, "`")
      rest = a[3]
      sub(/^: */, "", rest)
      print a[2] "\t" rest
    }' "$index"
}

mapped=$(entries Mapped)
exempt=$(entries Exempt)
tab=$(printf '\t')

matches() { # $1 = file, $2 = list of "pattern<TAB>value" lines
  printf '%s\n' "$2" | while IFS="$tab" read -r pattern _; do
    [ -n "$pattern" ] || continue
    # shellcheck disable=SC2254 # glob pattern from the index is intended
    case "$1" in $pattern) echo match && break ;; esac
  done
}

for f in $(git ls-files --cached --others --exclude-standard); do
  [ -n "$(matches "$f" "$mapped")" ] && continue
  [ -n "$(matches "$f" "$exempt")" ] && continue
  echo "style-index: no style guide for '$f'." >&2
  echo "  STOP: do not write code in this language yet." >&2
  echo "  Interview the user (external guide to adopt, tooling, naming," >&2
  echo "  documentation rules, examples), create docs/style/<lang>.md from" >&2
  echo "  TEMPLATE.md, and add it to $index (see AGENTS.md)." >&2
  status=1
done

# Guides named in the index must exist and have the required sections.
guides=$(printf '%s\n' "$mapped" | awk -F'\t' 'NF > 1 { print $2 }' | sort -u)
for g in $guides; do
  if [ ! -f "docs/style/$g" ]; then
    echo "style-index: guide docs/style/$g is listed but missing." >&2
    status=1
    continue
  fi
  for name in "Adopted guide" "Tooling" "Conventions" "Documentation" "Examples"; do
    if ! grep -qx "## $name" "docs/style/$g"; then
      echo "style-index: docs/style/$g lacks required section '## $name'." >&2
      status=1
    fi
  done
done

[ "$status" -eq 0 ] && echo "style-index: OK"
exit "$status"
