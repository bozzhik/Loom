#!/bin/bash
cd "$(dirname "$0")/.." || exit 1
if [ $# -lt 2 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  echo "usage: scripts/check-cost.sh <loomc before> <loomc after> [document.loom …]"
  echo "Counts the instructions of an ordinary compile and of loomc check with valgrind, for two release builds of loomc."
  echo "Without documents it takes the eight largest of the repository that compile without a host. LOOM_ARGS adds arguments to both, such as --profile <dir>."
  echo "Fails when an ordinary compile takes over 0.5 % more, or loomc check over 5 % more over all documents."
  exit 2
fi
command -v valgrind > /dev/null || { echo "valgrind is missing" >&2; exit 2; }
before=$(realpath "$1") after=$(realpath "$2")
shift 2
read -r -a extra <<< "$LOOM_ARGS"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ $# -eq 0 ]; then
  while IFS= read -r file; do
    "$before" "$file" -o "$work/probe.loomb" "${extra[@]}" > /dev/null 2>&1 && set -- "$@" "$file"
    [ $# -eq 8 ] && break
  done < <(find Sources Tests Benchmarks Devkit \( -name .build -o -name node_modules \) -prune -o -name '*.loom' ! -name '*.test.loom' ! -name '*.mock.loom' -printf '%s %p\n' | sort -k1,1nr -k2 | cut -d' ' -f2-)
fi
export SWIFT_DETERMINISTIC_HASHING=1
count() {
  valgrind --tool=callgrind --callgrind-out-file=/dev/null "$@" 2>&1 > /dev/null | awk '/Collected/ { print $4 }'
}
measure() {
  count "$2" "$4" -o "$work/$1.loomb" "${extra[@]}" > "$work/$1.compile"
  count "$2" check "$4" "${extra[@]}" > "$work/$1.check"
}
index=0
for file in "$@"; do
  measure "$index.before" "$before" - "$file" &
  measure "$index.after" "$after" - "$file" &
  index=$((index + 1))
  [ $((index % 2)) -eq 0 ] && wait
done
wait
index=0
for file in "$@"; do
  echo "$(cat "$work/$index.before.compile") $(cat "$work/$index.after.compile") $(cat "$work/$index.before.check") $(cat "$work/$index.after.check") $(wc -c < "$file") $file"
  index=$((index + 1))
done | awk '
  function change(a, b) { return a ? sprintf("%+.2f %%", (b - a) * 100 / a) : "?" }
  function row(name, size, a, b, c, d) { printf "%-44s %7s %13s %13s %9s %13s %13s %9s\n", name, size, a, b, a + 0 ? change(a, b) : "", c, d, c + 0 ? change(c, d) : "" }
  BEGIN { row("document", "bytes", "compile", "after", "", "check", "after", "") }
  NF < 6 { print "no count for " $NF; failed = 1; next }
  { a += $1; b += $2; c += $3; d += $4; size += $5; name = $6; sub(/.*\//, "", name); row(name, $5, $1, $2, $3, $4) }
  END { row("all", size, a, b, c, d); exit failed || !a || (b - a) * 100 / a > 0.5 || (d - c) * 100 / c > 5 }'
