# Laned review rubric and output template

Reference for step 5 (Decide and Brief) of [`SKILL.md`](SKILL.md).

## 1. Lane matrix

Combine `Assess` sections within a file that share a lane into one **review unit**. Choose the highest-attention lane triggered by any rule below (never downgrade).

| Lane                  | When it applies                                                                                                                                                                                                                                            | Approval boundary                                                                     |
| --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| **Human required**    | High complexity and hard to validate; security, auth, data-loss, migration, or public-contract break; **any** `unverified` claim, **any** assessment gap preventing confidence, `unmeasured` blast radius on a risky change, or skipped/incomplete section | Agent **never** approves. Prepare a suggested review and concrete check actions only. |
| **Human suggested**   | Moderate complexity or judgment call (API ergonomics, UX, partial proof) with complete assessment and no unresolved `Human required` trigger                                                                                                               | Agent gives a verdict; human agrees or overrides.                                     |
| **Agentic**           | Low-to-moderate complexity, straightforward to validate, zero unresolved risky edges, no missing high-impact proof                                                                                                                                         | Agent verdict stands unless a human challenges it or adds next-cycle context.         |
| **Static automation** | Pure `code-only` excluded files (lockfiles, generated/vendored artifacts) or trivial mechanical edits fully covered by deterministic checks                                                                                                                | Report pass/fail check status only.                                                   |

**Escalation floors:**

- Test existence or a test calling changed code is a context hint — it **never** lifts a gap or lowers a lane.
- When uncertain between two lanes, pick the higher-attention lane.
- A section skipped due to size/budget limits defaults to **Human required** with note `"no agent decision in this run"`.

## 2. Checkpoint proof states

For each `Done when` item or implied validation requirement on a unit, assign one state based on evidence actually observed in this session or repo:

| State           | Meaning                                                                                                         |
| --------------- | --------------------------------------------------------------------------------------------------------------- |
| **Proven**      | Two or more agreeing kinds of current proof (e.g., passing targeted test run plus typecheck/log/runtime check). |
| **Thin**        | Single kind of current proof, or partial boundary coverage.                                                     |
| **Missing**     | No observed proof for this requirement (unmet).                                                                 |
| **Out of date** | Proof belongs to an earlier commit/state superseded by owned edits (unmet).                                     |
| **Conflicting** | Observed checks or signals disagree (unmet).                                                                    |

Any `Missing`, `Out of date`, or `Conflicting` checkpoint stays visible as a disclosed gap.

## 3. Output template

Keep the report scannable and complete inline (progressive disclosure): conclusions and reasoned checkpoint states up top, then units ordered from highest to lowest human attention, keeping unverified claims out of finding bullets.

**Readability without losing rigor:**

- Anchor each confirmed finding with **one** plain `` `path:line` `` at the start of the bullet (avoid markdown `[label](path)` links across prose unless asked).
- Explain every finding completely: write 1–3 clear sentences covering **mechanism**, **concrete failure/impact**, and **related or inconsistent counterparts** — name symbols and files directly in prose without repeating line numbers inside sentences.
- Omit redundant `"Verify checked file:line and confirmed"` tails: every bullet under **Confirmed findings** is already confirmed (note verification method only when it came from a command/CI run rather than source reading).
- Include a short code snippet **only** when the literal code reveals the bug faster than prose (e.g., a subtle predicate, regex, or ordering bug); skip snippets for missing fields, missing guards, or cross-file mismatches.
- Give each `Done when` state a brief one-clause reason explaining what supports or contradicts it.
- Keep `Disclosed gaps` and `Code-only excluded` concrete (counts, named categories, and specific untested scenarios).

```markdown
## Batch overview

- **Mode:** `full` / `incremental (<old_sha>..<new_sha>)` / `rewritten-history` | **Isolation:** `sub-agents` / `single-context fallback`
- **Range:** `<base>..<head>` (or `<merge-base> + working tree`) | **Reviewed head:** `<short SHA>` (`dirty: true|false`)
- **Goal:** <one sentence, or "no spec provided">
- **Done when:**
  1. <item> — **<Proven / Thin / Missing / Out of date / Conflicting>** (<brief reason: what passed and what contradicts/is missing>)
- **Prior findings (incremental only):** <resolved / still open / regressed counts and brief refs>
- **Lanes:** Human required: N | Human suggested: N | Agentic: N | Static automation: N
- **Code-only excluded:** <count + category or short names, e.g. "2 lockfiles, 2 generated dbgen files, 349 legacy deletions">
- **Disclosed gaps:** <unverified claims count + categories, unmeasured blast radii, missing specs/checks, key untested scenarios>

## Units

### [Human required] <unit name> — `path:lines`

- **Why this lane:** <concrete Assess evidence / floor triggered>
- **Neighbors (when cross-cutting):** <plain package/module names, omit if none>
- **Checkpoints:** <req → state>
- **Before you decide:** <one plain sentence naming what to verify and one concrete action>
- **Suggested review:** <request changes / needs human sign-off — never "approve">
- **Confirmed findings:**
  - `path:line` — <mechanism, concrete impact, and related/inconsistent counterparts named by symbol/file; add a short snippet only if the code itself clarifies the bug>.
  - _(Note)_ <optional non-defect architectural tradeoff worth the reviewer's awareness>

### [Human suggested] <unit name> — `path:lines`

- **Why this lane:** ...
- **Agent verdict:** <approve / approve with follow-ups / request changes>
- **Before you decide:** ...
- **Confirmed findings:** ... (or "none")

### [Agentic] <unit name> — `path:lines`

- **Why this lane:** ...
- **Agent verdict:** ...
- **Confirmed findings:** ... (or "none")

### [Static automation] <batch>

- **Scope:** <count + kind, e.g. "2 lockfiles, 3 generated files">
- **Checks:** <observed status, key timings/run id, or "not run">
```

Omit empty lane sections. Mention `refuted` claims only if the user asks; mention `unverified` claims only by count and category in **Disclosed gaps** (offer to expand them on request).

## 4. Cycle state file

Saved at `$(git rev-parse --git-common-dir)/laned-review/<key>.md` (stays inside `.git/`, invisible to `git status`, shared across worktrees; clear anytime with `rm -rf "$(git rev-parse --git-common-dir)/laned-review"`).

Overwrite after each completed run using this compact schema:

```markdown
---
base: <base ref or commit>
reviewed_head: <full 40-char HEAD SHA>
dirty: <true|false>
updated_at: <ISO-8601 timestamp>
---

## Goal

<one sentence, or "no spec provided">

## Done when

1. <item> — <Proven / Thin / Missing / Out of date / Conflicting>

## Units

- [<lane>] `<file:lines>` — <verdict or "suggested review only">

## Open findings

- `<file:line>` — <short failure mode>

## Disclosed gaps

- <unverified count + category, unmeasured blast radii, missing specs/checks>
```

Keep unmodified units from the prior state only with their original status; flip any unit's checkpoint to `Out of date` when its files or upstream contracts change.
