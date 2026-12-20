---
name: laned-review
description: "Triage and review a Git diff or commit range by behavioral intent, risk lane, and independently verified claims. Runs blind Assess, scoped Review, and fresh-context Verify passes so unverified claims stay out of comments. Use for large diffs, risk-triaged reviews, lane-based review, or when the user asks to verify findings before reporting."
---

Risk-triaged code review built from three isolated passes over a **pinned** commit range, with optional local cycle state in `<git-common-dir>/laned-review/` so follow-up reviews stay incremental without manual SHA lookups.

1. **Blind `Assess`** records complexity, validation gaps, and blast radius without seeing the goal, prior findings, or lane.
2. **Scoped `Review`** checks owned sections across four axes (and prior open findings on follow-up cycles) and emits anchored claims.
3. **Fresh `Verify`** checks each claim against **pinned** source in a clean context; only **confirmed** claims become findings.

Separate contexts stop anchoring and hallucinated review comments. Read [`RUBRIC.md`](RUBRIC.md) before step 5 (Decide and Brief).

## Process

### 1. Precompute, Frame, Map, and Plan

1. **Check prior cycle state.** Compute `STATE="$(git rev-parse --git-common-dir)/laned-review/<key>.md"`, where `<key>` is the current branch with `/` and spaces replaced by `__` (or `detached-<short-sha>` on detached HEAD). Skip loading state only when the user passes an explicit range or requests a full review.
   - **No state file** → **full cycle** on `<base>..HEAD` (plus working-tree/untracked files if dirty).
   - **State exists and `dirty: false` and `reviewed_head == HEAD`** and working tree is clean → report `"no new changes since <short-sha>"` and stop.
   - **State exists and `git merge-base --is-ancestor <reviewed_head> HEAD` succeeds** → **incremental cycle** on `<reviewed_head>..HEAD` (plus working-tree/untracked files if dirty). Mark prior checkpoints on touched files (and callers affected by changed contracts) `Out of date`. Pass prior open findings and gaps **only to `Review`**, keeping `Assess` blind.
   - **State exists and `<reviewed_head>` is not an ancestor** (rebase / force-push) → disclose `"history rewritten since <short-sha>"`, then scope to changed patches via `git range-diff <base>...<reviewed_head> <base>...HEAD` or run a full `<base>..HEAD` review.
2. **Pin the range.** Confirm every ref resolves and the diff is non-empty before dispatching any sub-agent.
3. **Exclude pure noise.** Move lockfiles, generated code, vendored files, and mechanical snapshots into a `code-only` batch that no model reads. Record what was excluded.
4. **Frame.** Extract the change's **goal** and up to five checkable **Done when** conditions from commit messages, PR/issue text, or the user's prompt. On an incremental cycle, carry forward the prior goal and `Done when`, updating only what changed. When no external spec exists, record `"no spec provided"` rather than inventing one.
5. **Map.** Group every remaining changed file or hunk into **batches**, one behavioral intent or obligation per batch. Split a large hunk when it mixes unrelated intents. Lines from another batch shown for context are **read-only neighbors** and receive no verdict in this batch.
6. **Plan.** Pack each batch into bounded **reading groups** (small enough for one careful pass), ordered **riskiest first**: auth, data persistence, concurrency, migrations, public contracts, and config before internal refactors or UI copy.

**Done when:** the cycle mode (`full` / `incremental` / `rewritten-history`) is pinned, every changed file/hunk belongs to either the `code-only` batch or exactly one reading group, and groups are ordered riskiest first.

### 2. Run blind `Assess` (per reading group)

Dispatch a fresh sub-agent per reading group (parallel across groups). **Withhold the goal, `Done when` items, and lane names** so the assessment stays blind.

Include in its brief:

- The pinned revision (`base`, `head`) and the group's **owned** diff ranges (plus **read-only neighbor** labels where shown).
- Read-only repository access to trace callers and importers.
- Task: "For every owned section, record: (a) **impact** on existing behavior (`added`, `changed`, `narrowed`, `disabled`, `removed`); (b) **complexity evidence** (control flow, state mutation, concurrency, coupling, contract changes); (c) **validation requirements and gaps** (what must be observed to trust the change, and what is missing — treat test existence as context, never proof); (d) **blast radius** (callers reached, importers affected, or `unmeasured` when untraceable — never report zero for unknown). Report observations only; emit no verdict, score, or lane. Under 300 words."

**Done when:** every owned section in every reading group has impact, complexity evidence, validation gaps, and blast radius recorded.

### 3. Run scoped `Review` (per reading group, after `Assess`)

Dispatch a fresh sub-agent per reading group once its `Assess` completes.

Include in its brief:

- The pinned revision, the group's **owned** diff ranges, the **Frame** goal and `Done when` items, and that group's **`Assess` observations** (no grades or lanes).
- On incremental cycles: the prior cycle's **open findings** and **disclosed gaps** relevant to this group (or cross-cutting contract changes).
- Task: "Check owned sections on four axes using bounded lookups of surrounding committed code: (1) **Scope fit** — meets `Done when`, or flags what needs human judgment; (2) **Correctness** — traces changed code to a concrete observable failure; (3) **Risky edges** — data, auth, concurrency, error handling, public exports, config, wire formats; (4) **Tests & proof** — checks whether tests/evidence cover the right boundaries and error paths (flag shallow or misleading tests). On incremental cycles, classify each prior open finding as `resolved`, `still open`, or `regressed`, and flag any earlier unit impacted by changed contracts. Emit per-section status (`sound` / `defect claimed` / `needs human judgment`) and numbered **claims** anchored to exact `file:line` with the concrete failure mode. List defects spotted on changed lines outside your owned ranges separately as **out-of-group claims**. Under 400 words."

**Done when:** every owned section has a status across all four axes and every claim names an exact `file:line` and failure mode.

### 4. Run fresh `Verify` (only on claims)

Skip if `Review` produced zero claims. Otherwise dispatch one or more **fresh** sub-agents containing **only** each claim (`id`, `file:line`, stated failure mode) and the **pinned** revision (`base`, `head`) — omit the reviewer's narrative and persuasion.

Include in its brief:

- Task: "For each claim, read the pinned source, callers, types, tests, and config directly. Return exactly one verdict per claim: `confirmed` (directly demonstrated by pinned code or command output, cite exact lines), `refuted` (disproven by pinned code, cite the line ruling it out), or `unverified` (insufficient evidence here; name what is missing). Under 300 words."

**Done when:** every claim (including out-of-group claims) carries `confirmed`, `refuted`, or `unverified` with cited evidence or a missing-evidence reason.

### 5. Decide and Brief

Read [`RUBRIC.md`](RUBRIC.md) and apply it strictly:

- Assign each unit a **lane** from `Assess` evidence, **disclosed gaps**, and `Verify` outcomes. Treat test existence as context, never as proof that lowers a lane.
- Place **confirmed** claims in findings. Drop **refuted** claims. Record **unverified** claims **only as a count and category** under Disclosed Gaps (never as inline bug comments).
- Assign each validation requirement a checkpoint proof state.
- Present the report inline in progressive-disclosure order: Batch Overview → Units (highest human-attention lane first) → Disclosed Gaps. Keep exact `file:line` inside sub-agent passes for verification precision. In the final human report, put **one** plain `` `path:line` `` anchor at the start of each confirmed finding and keep prose **complete**: explain the mechanism, concrete impact, and any related/inconsistent counterpart by symbol or filename (omit line numbers inside prose and omit redundant "Verify confirmed at ..." tails since every bullet in that list is already verified). Include a short code snippet only when the code itself clarifies the bug.
- Write updated cycle state to `STATE` (`mkdir -p` first) using the format in [`RUBRIC.md`](RUBRIC.md), recording `reviewed_head: <HEAD SHA>` and `dirty: true|false` so the next follow-up does not miss uncommitted edits. End with one plain line confirming state was saved (no path or link unless asked).

**If the harness has no sub-agent tool:** execute steps 2, 3, and 4 sequentially as separate passes, re-reading pinned source fresh during step 4, and state `"single-context fallback"` in the overview header.
