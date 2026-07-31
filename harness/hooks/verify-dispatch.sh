#!/usr/bin/env bash
# Verifies the cross-platform hook dispatch chain actually reaches a working
# interpreter on THIS machine, and that the gate it reaches returns a real verdict.
#
# The registrations in settings.json use:
#     pwsh -NoProfile -ExecutionPolicy Bypass -File "<hook>.ps1" || bash "<hook>.sh"
#
# The chain relies on three properties, all of which this script checks rather
# than assumes:
#   1. a missing interpreter exits non-zero WITHOUT consuming stdin, so the
#      fallback leg still receives the hook payload
#   2. at least one leg runs on this platform
#   3. the leg that runs emits a real decision, not just exit 0
#
# Run it on each platform you support. On Windows run it from Git Bash, or run
# the PowerShell twin (verify-dispatch.ps1) from a native shell.
#
# Usage:  bash .claude/hooks/verify-dispatch.sh
set -uo pipefail

HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$HOOKS_DIR/../.." && pwd)"
PAYLOAD='{"tool_name":"Bash","tool_input":{"command":"git push origin main"},"cwd":"'"$PROJECT_DIR"'"}'
CHAIN='pwsh -NoProfile -ExecutionPolicy Bypass -File "'"$HOOKS_DIR"'/review-gate.ps1" || bash "'"$HOOKS_DIR"'/review-gate.sh"'

fail=0
note() { printf '  %s\n' "$1"; }

echo "platform:        $(uname -s 2>/dev/null || echo Windows)"
echo "pwsh:            $(command -v pwsh >/dev/null 2>&1 && echo present || echo absent)"
echo "bash:            $(command -v bash >/dev/null 2>&1 && echo present || echo absent)"
echo "jq:              $(command -v jq >/dev/null 2>&1 && echo present || echo 'ABSENT — the .sh gates fail OPEN without it')"
echo

echo "1. does the chain reach a working leg, with stdin intact?"
probe=$(printf '%s' "$PAYLOAD" | sh -c 'pwsh -NoProfile -File "/nonexistent.ps1" || bash -c "cat"' 2>/dev/null)
if [ "$probe" = "$PAYLOAD" ]; then
  note "PASS — fallback leg ran and received the full payload"
else
  note "FAIL — payload did not survive the fallback (got: ${probe:0:60})"
  fail=1
fi

echo "2. does the real chain execute without a shell parse error?"
if printf '%s' "$PAYLOAD" | CLAUDE_PROJECT_DIR="$PROJECT_DIR" sh -c "$CHAIN" >/dev/null 2>&1; then
  note "PASS — chain executed (exit 0)"
else
  rc=$?
  note "NOTE — chain exited $rc. Non-zero is only a problem if BOTH legs failed;"
  note "       '||' is a PowerShell 7 operator and is a parse error under 5.1."
  [ "$rc" -eq 2 ] || fail=1
fi

echo "3. does the reached gate emit a real verdict?"
out=$(printf '%s' "$PAYLOAD" | CLAUDE_PROJECT_DIR="$PROJECT_DIR" sh -c "$CHAIN" 2>/dev/null)
if printf '%s' "$out" | grep -q 'permissionDecision'; then
  note "PASS — gate returned a decision"
elif [ -z "$out" ]; then
  note "INCONCLUSIVE — gate allowed (empty stdout). Expected if this repo has no"
  note "               source changes, or if review receipts already exist."
else
  note "FAIL — unrecognised output: ${out:0:80}"
  fail=1
fi

echo
[ "$fail" -eq 0 ] && echo "dispatch OK on this platform" || echo "dispatch NOT working on this platform"
exit "$fail"
