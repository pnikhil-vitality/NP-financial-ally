# Change Review

Reviewed: 2026-12-16
Scope: changes since ff03347

## Summary
The changes are Claude Code tooling only and don't touch the app contract (Sections 6-9). Since the last review, `.claude/hooks/review-changes.sh` has been rewritten. It is now opt-in, through `FINALLY_AUTO_REVIEW=1` or a session id listed in `.git/change-review-sessions`. It requests a review only when PLAN.md changed or the change size crossed a threshold, and a header documents how to enable it. These changes resolve most of the earlier issues 1 and 2. The main new problem is how the change size is measured. It compares the net size of the diff against HEAD with the size at the last review, which is not the number of lines changed since that review. As a result, large rewrites can go unreviewed, and a partial commit can request a review when nothing new has changed.

## Changes reviewed
- `.claude/hooks/review-changes.sh` (new, untracked): rewritten since the last review. It is opt-in by environment variable or session id, triggers on PLAN.md changes or when the line-count delta is at least `FINALLY_REVIEW_MIN_LINES` (default 50), resets its state when the tree is clean, and has a header explaining how to enable it.
- `.claude/agents/plan-reviewer.md` -> `.claude/agents/change-reviewer.md`: renamed and rewritten. Unchanged since the last review.
- `.gitignore`: adds `.claude/settings.local.json`. Unchanged since the last review.
- `planning/PLAN-REVIEW.md` -> `planning/CHANGE-REVIEW.md`: staged rename. This review overwrites it.
- `.claude/settings.local.json` is gitignored and was not reviewed.

### Status of earlier issues
- **#1 (major, hook runs in every agent session in this checkout)**: mostly resolved. The hook now does nothing unless a session opts in. One gap remains with the environment-variable route (new issue 2).
- **#2 (minor, orphan script with no instructions)**: resolved. The header explains how to opt in and how to register the hook.
- **#3 (minor, Section 13 doesn't mention CHANGE-REVIEW.md or `.claude/` ownership)**: not resolved, because PLAN.md is unchanged. Carried forward as issue 4.
- **#4 (minor, state saved before the review runs)**: not resolved. Line 74 still writes the state before the review runs. Carried forward as issue 5.
- **#5 (minor, `xargs` without `-r`, portability)**: the `xargs` part is resolved. The script now uses `xargs -0 cat`. With empty input, GNU xargs runs `cat` once with stdin from `/dev/null`, which prints nothing, so the count stays 0. The portability part (bash and `shasum` required, no Windows support) is not resolved but is minor. It is folded into issue 6.
- **#6 (minor, unrestricted Bash for the reviewer)**: not resolved. Carried forward as issue 7.

## Issues
| # | Severity | File / Section | Issue | Suggested fix |
|---|----------|----------------|-------|---------------|
| 1 | major | `review-changes.sh` lines 44-46, 62-63 | The header promises a review when "at least FINALLY_REVIEW_MIN_LINES lines changed" since the last review. The code instead measures `delta = \|total - last_total\|`, where `total` is the size of the diff against HEAD. That is a net size, not churn since the last review, which causes two kinds of error. (a) **Missed reviews**: after a review at total 300, an agent can rewrite those same 300 changed lines, or revert 100 lines and add 100 new ones. `total` barely moves, so no review is requested. (b) **False triggers**: after a review at total 300, committing part of the work drops `total` to 100. The absolute value turns that into delta 200, which requests a review although nothing new was written. "Committing resets it" is only true when the commit leaves the tree clean. | At review time, record a snapshot tree instead of a count, for example `tmp=$(mktemp); cp "$gitdir/index" "$tmp"; GIT_INDEX_FILE=$tmp git add -A; GIT_INDEX_FILE=$tmp git write-tree`. Store the tree hash. Next time, build the current tree the same way and count lines with `git diff --numstat <saved-tree> <current-tree> -- . ':!planning/CHANGE-REVIEW.md'`. That counts real churn since the last review in both directions, and it covers untracked files. It also replaces the PLAN.md hash check: compare `planning/PLAN.md` between the two trees. |
| 2 | minor | `review-changes.sh` line 33; header line 6 | With `FINALLY_AUTO_REVIEW=1 claude`, the variable is in the environment of the lead session, and any process it spawns inherits it. That likely includes Agent Teams teammates or other `claude` processes started from that shell or session. Those processes would then opt in too, bringing back part of the earlier issue 1. The session-id route doesn't have this problem. | Recommend the session-id route in the header as the safe option for multi-agent runs, or have the lead's prompt `unset FINALLY_AUTO_REVIEW` before it starts teammates. Also see issue 3. |
| 3 | minor | `review-changes.sh` header lines 7-8 | It says to "list the session's id ... in .git/change-review-sessions", but not how to find the id. Also, a new or cleared session gets a new id, and the old line silently stops matching. | Document a way to get the id, for example by starting with `claude --session-id "$(uuidgen)"` and adding that id, or have the hook print the id somewhere the user can see it. |
| 4 | minor | PLAN.md Section 13 Coordination / Agents and Ownership | Carried over. `planning/CHANGE-REVIEW.md` isn't listed among the coordination files, and no owner is given for `.claude/` (agents, hooks, settings). | Propose to the user: "`planning/CHANGE-REVIEW.md`: written only by change-reviewer; agents raise fixes for other agents' files via `CHANGE_REQUESTS.md`". List `.claude/` as user-owned. |
| 5 | minor | `review-changes.sh` line 74 | Carried over. The state is written before the review runs. If the review is skipped or interrupted, those changes count as reviewed. | Accept this as the price of never looping, or record the state only after `CHANGE-REVIEW.md` has been updated. |
| 6 | minor | `review-changes.sh` lines 45, 47 | Small counting gaps. `wc -l` undercounts files that have no trailing newline. Binary files in `--numstat` show `-` and count as 0. The script needs bash and `shasum`, so it is macOS/Linux only, while Section 11 also supports Windows. | Note "macOS/Linux only" in the header. The snapshot-tree approach in issue 1 removes `shasum` and the `cat \| wc -l` count. |
| 7 | minor | `.claude/agents/change-reviewer.md` frontmatter | Carried over. `tools: ... Bash` gives the reviewer full Bash access, and "read-only git commands" is enforced only by the prompt. Since the hook is now opt-in, the risk is lower. | Accept the risk, or add allow rules for only `git status`, `git diff`, `git log` and `git show`. |

## Open questions
- Will the multi-agent build run in this one checkout or in separate worktrees? This decides whether issue 2 matters in practice.
- Should agents act on findings in `planning/CHANGE-REVIEW.md` directly, or should the user first triage them into `CHANGE_REQUESTS.md`?
