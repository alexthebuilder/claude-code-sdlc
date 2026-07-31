#!/usr/bin/env bash
# Daily upstream drift check for the two harness forks.
#
# Answers the question that actually matters: not "did upstream move?" but
# "did upstream move in files we have changed?" — because that is the only
# kind of drift that costs anything to reconcile later.
#
# Read-only. Fetches, reports, writes nothing to either repo.
#
# Usage:  bash scripts/check-upstream.sh
#         bash scripts/check-upstream.sh --quiet   # only print when there IS drift
set -uo pipefail

QUIET=0
[ "${1:-}" = "--quiet" ] && QUIET=1

REPOS=(
  "$HOME/Documents/claude-code-sdlc:master"
  "$HOME/Documents/intent-driven-development:main"
)

drift_found=0
report=""

for entry in "${REPOS[@]}"; do
  dir="${entry%%:*}"
  branch="${entry##*:}"
  name="$(basename "$dir")"

  [ -d "$dir/.git" ] || { report+="  $name: NOT A GIT REPO at $dir\n"; drift_found=1; continue; }
  cd "$dir" || continue

  git remote get-url upstream >/dev/null 2>&1 || {
    report+="  $name: no 'upstream' remote configured\n"; drift_found=1; continue; }

  git fetch -q upstream 2>/dev/null || {
    report+="  $name: FETCH FAILED (network?)\n"; drift_found=1; continue; }

  behind=$(git rev-list --count "$branch..upstream/$branch" 2>/dev/null || echo 0)
  ahead=$(git rev-list --count "upstream/$branch..$branch" 2>/dev/null || echo 0)

  if [ "$behind" -eq 0 ]; then
    report+="  $name: up to date with upstream (ours +$ahead)\n"
    continue
  fi

  drift_found=1
  report+="  $name: UPSTREAM MOVED — $behind new commit(s), ours +$ahead\n"

  # Files upstream touched
  up_files=$(git diff --name-only "$branch..upstream/$branch" 2>/dev/null | sort)
  # Files we changed relative to the merge base
  base=$(git merge-base "$branch" "upstream/$branch" 2>/dev/null)
  our_files=$(git diff --name-only "$base..$branch" 2>/dev/null | sort)

  overlap=$(comm -12 <(printf '%s\n' "$up_files") <(printf '%s\n' "$our_files"))

  if [ -n "$overlap" ]; then
    report+="    ⚠ COLLIDES with our changes:\n"
    while IFS= read -r f; do [ -n "$f" ] && report+="        $f\n"; done <<< "$overlap"
  else
    report+="    no overlap with our changes — a plain fast-forward would be clean\n"
  fi

  report+="    upstream commits:\n"
  while IFS= read -r l; do
    [ -n "$l" ] && report+="        $l\n"
  done <<< "$(git log --oneline --no-decorate -8 "$branch..upstream/$branch" 2>/dev/null)"
done

if [ "$drift_found" -eq 0 ] && [ "$QUIET" -eq 1 ]; then
  exit 0
fi

printf 'upstream drift check — %s\n\n' "$(date '+%Y-%m-%d %H:%M')"
printf '%b' "$report"
printf '\nTo take upstream changes:  git fetch upstream && git rebase upstream/<branch>\n'

exit 0
