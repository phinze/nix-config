---
name: second-opinion
description: Run a read-only code review through a fresh agent CLI session (Claude by default) for jj or git working-copy, branch, or revision diffs. Use when the user asks for a second opinion, an independent or external review, a fresh-eyes review, or /second-opinion.
---

# Second Opinion

Ask a fresh agent session, one that hasn't seen this conversation, to review a
code change. Use the bundled runner so diff collection, project context, output
shape, and read-only flags stay consistent.

Claude is the only reviewer installed right now. The runner still knows how to
drive Codex, so `--reviewer codex` works again if Codex is ever reinstalled.

## Choose defaults

Infer parameters from the request and avoid questions when these defaults fit:

- Use the working-copy diff, a general review focus, and project context.
- Use the `claude` reviewer.
- If the user names a reviewer, scope, revision, base, focus, or context choice,
  honor it.
- If the user asks to compare reviewers and more than one is installed, run them
  in parallel and synthesize their agreements and disagreements.
- Ask only when a required revision/base is missing or the request is genuinely
  ambiguous. A bare `/second-opinion` should run with the defaults.

The reviewer gets read-only access to the repository plus an authoritative diff
snapshot that defines the review boundary. It may send files it inspects to the
chosen model provider. Never use it silently as part of an ordinary local review.

## Run the review

Resolve paths relative to this `SKILL.md`, then set `runner` to the absolute path
of `scripts/review.sh` in this skill directory.

Run the reviewer and capture its JSON before presenting it:

```bash
"$runner" \
  --reviewer claude \
  --scope working-copy \
  --focus general \
  > /tmp/second-opinion-claude.json
```

Supported scopes are `working-copy`, `branch`, and `revision`. For a branch
diff, add `--base <rev>` when the default `trunk()` or remote default branch is
not right. For one revision, add `--revision <rev>`. Reviewer values are `claude`
and `codex`. Focus values are `general`, `security`, `performance`,
`error-handling`, or free-form text.

Context defaults to `auto`, which points the reviewer at repo-root `AGENTS.md`
and `CLAUDE.md` when present. Use `--context none` or `--context <path>` to
override it. Use `--preview` only when you want to inspect the selected scope
without launching a reviewer. Large scopes run without a separate approval
gate; narrow them only when the user asks or a reviewer cannot finish.

For a comparison, invoke the runner twice in parallel with separate output
files. The reviewers are read-only and do not edit the workspace.

The runner prefers jj whenever `jj root` succeeds. It uses git only outside a jj
repository, including untracked files for git working-copy reviews. It snapshots
the exact diff before starting the reviewer, then lets the reviewer inspect that
boundary and explore related source, history, and tests with read-only tools.

## Triage the result

Treat the external review as evidence, not truth.

- Parse the JSON with `jq` and order findings by severity.
- Verify every finding against the current source and reachable behavior before
  presenting it. Drop stale, speculative, or incorrectly cited findings.
- Lead with actionable findings and file/line references. End with the reviewer's
  verdict and confidence.
- Attribute claims clearly when comparing reviewers. Call out agreement, useful
  disagreement, and false positives rather than pasting two opaque blobs.
- If there are no verified findings, say so plainly.
- Do not edit code, post comments, or otherwise act on a finding unless the user
  separately asks.

## Handle failures

- If the selected scope is empty, report that there are no changes to review.
- If a CLI is missing, report the missing command and use the other installed
  reviewer when that still satisfies the request.
- If authentication fails, report it. Do not silently switch accounts, models,
  or providers.
- If structured output is malformed, preserve the raw output, explain the parse
  failure, and review it manually.
- If a review times out, suggest a narrower scope. Do not weaken read-only flags
  to make it complete.

This skill is adapted from Trail of Bits' `second-opinion` skill. See
`LICENSE.md` for attribution and adaptation notes.
