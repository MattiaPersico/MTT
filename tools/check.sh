#!/bin/sh
# Checks Lua scripts the way an agent is asked to: syntax (luac -p) and the
# REAPER API argument check (argcheck.py of the local ai-docs server, the same
# engine as the `verify` tool of the docs MCP servers).
#
#   tools/check.sh                 Lua files changed against HEAD (staged or not)
#   tools/check.sh --all           every Lua file of the repository
#   tools/check.sh FILE...         these files
#
# Vendored code (dkjson, the socket module) is skipped. Exit code 1 when a file
# does not parse; argcheck findings are printed, not fatal: some are known false
# positives (see the audit notes), so a person or an agent reads them.
#
# AI_DOCS overrides where the ai-docs server lives (default ~/.hermes/ai-docs).

set -u
ROOT=$(git rev-parse --show-toplevel) || exit 2
cd "$ROOT" || exit 2

AI_DOCS=${AI_DOCS:-"$HOME/.hermes/ai-docs"}
PY="$AI_DOCS/server/.venv/bin/python"
ARGCHECK="$AI_DOCS/server/argcheck.py"

list=$(mktemp) || exit 2
trap 'rm -f "$list"' EXIT

if [ "${1:-}" = "--all" ]; then
  git ls-files -z '*.lua' | tr '\0' '\n' > "$list"
elif [ $# -gt 0 ]; then
  for f in "$@"; do printf '%s\n' "$f"; done > "$list"
else
  { git diff --name-only --diff-filter=d HEAD -- '*.lua'
    git ls-files --others --exclude-standard -- '*.lua'; } | sort -u > "$list"
fi

# Vendored libraries: not ours to fix.
grep -v -e 'socket module/' -e '/dkjson\.lua$' "$list" > "$list.f"; mv "$list.f" "$list"

if [ ! -s "$list" ]; then
  echo "No Lua file to check."
  exit 0
fi

status=0
echo "== syntax (luac -p)"
if command -v luac >/dev/null 2>&1; then
  while IFS= read -r f; do
    [ -f "$f" ] || continue
    out=$(luac -p "$f" 2>&1) || { echo "$out"; status=1; }
  done < "$list"
  [ $status -eq 0 ] && echo "ok"
else
  echo "luac not installed: syntax not checked"
fi

echo "== REAPER API arguments (argcheck)"
if [ -x "$PY" ] && [ -f "$ARGCHECK" ]; then
  # Absolute paths, NUL-separated: file names with spaces stay whole.
  while IFS= read -r f; do
    case "$f" in /*) printf '%s\0' "$f" ;; *) printf '%s\0' "$ROOT/$f" ;; esac
  done < "$list" | xargs -0 "$PY" -E -s "$ARGCHECK"
else
  echo "argcheck not found under $AI_DOCS: API names and arguments not checked"
fi

exit $status
