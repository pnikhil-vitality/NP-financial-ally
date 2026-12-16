#!/bin/bash
# Stop hook: when Claude finishes a turn after a major change, ask it to run
# the change-reviewer subagent.
#
# OPT-IN. It does nothing unless turned on for the session, either way:
#   - start Claude from a terminal with FINALLY_AUTO_REVIEW=1 claude
#   - or list the session's id, one per line, in .git/change-review-sessions
#     (inside .git, so it is never committed)
# The hook must also be registered, e.g. in .claude/settings.local.json:
#   {"hooks": {"Stop": [{"hooks": [{"type": "command",
#     "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/review-changes.sh"}]}]}}
#
# MAJOR CHANGES ONLY. A review is requested when, since the last review:
#   - planning/PLAN.md changed, or
#   - at least FINALLY_REVIEW_MIN_LINES lines changed (default 50), counting
#     tracked changes and new untracked files, excluding the review file itself
# Small changes add up until they cross the threshold. Committing resets it.

input=$(cat)

# Claude is already continuing because of a Stop hook: don't ask again.
if printf '%s' "$input" | grep -q '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
  exit 0
fi

cd "${CLAUDE_PROJECT_DIR:-.}" || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
gitdir=$(git rev-parse --git-dir)

# --- Opt-in check ---
session=$(printf '%s' "$input" | sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
enabled=0
[ "$FINALLY_AUTO_REVIEW" = "1" ] && enabled=1
if [ -n "$session" ] && grep -qxF "$session" "$gitdir/change-review-sessions" 2>/dev/null; then
  enabled=1
fi
[ "$enabled" = "1" ] || exit 0

# --- Measure the changes ---
min=${FINALLY_REVIEW_MIN_LINES:-50}
exclude=':!planning/CHANGE-REVIEW.md'
state="$gitdir/change-review-last"

tracked=$(git diff HEAD -M --numstat -- . "$exclude" | awk '{a += $1; d += $2} END {print a + d + 0}')
untracked=$(git ls-files -z --others --exclude-standard -- . "$exclude" | xargs -0 cat 2>/dev/null | wc -l | tr -d ' ')
total=$((tracked + untracked))
plan_hash=$(git diff HEAD -- planning/PLAN.md | shasum | cut -d' ' -f1)

# Clean tree (e.g. just committed): reset the baseline.
if [ "$total" -eq 0 ]; then
  printf '0 %s\n' "$plan_hash" > "$state"
  exit 0
fi

last_total=0
last_plan=""
if [ -f "$state" ]; then
  read -r last_total last_plan < "$state"
  case "$last_total" in ''|*[!0-9]*) last_total=0 ;; esac
fi

delta=$((total - last_total))
[ "$delta" -lt 0 ] && delta=$((-delta))

reason=""
if ! git diff --quiet HEAD -- planning/PLAN.md && [ "$plan_hash" != "$last_plan" ]; then
  reason="planning/PLAN.md changed"
elif [ "$delta" -ge "$min" ]; then
  reason="about $delta lines changed"
fi

[ -z "$reason" ] && exit 0

printf '%s %s\n' "$total" "$plan_hash" > "$state"

printf '{"decision": "block", "reason": "Major uncommitted change since the last review (%s). Run the change-reviewer subagent on the uncommitted changes now, then give the user a short summary of its findings (issue counts by severity and the most important issues)."}\n' "$reason"
