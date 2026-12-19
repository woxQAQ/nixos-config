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

Keep the report scannable and readable inline (progressive disclosure): conclusions and counts up top, then units ordered from highest to lowest human attention, keeping unverified claims out of finding bullets.

**Formatting for readability:** write references as compact relative `` `path:line` `` only on unit headers and confirmed findings (skip markdown `[text](url/path)` links across prose unless the user asks). Quote the 1–3 offending lines inline for each confirmed defect so the reader sees the bug without clicking away. Keep **Neighbors**, **Code-only excluded**, and **Disclosed gaps** short (counts or short names, never exhaustive link lists).

````markdown
## Batch overview

- **Mode:** `full` / `incremental (<old_sha>..<new_sha>)` / `rewritten-history` | **Isolation:** `sub-agents` / `single-context fallback`
- **Range:** `<base>..<head>` (or `<merge-base> + working tree`) | **Reviewed head:** `<short SHA>` (`dirty: true|false`)
- **Goal:** <one sentence, or "no spec provided">
- **Done when:**
  1. <item> — <Proven / Thin / Missing / Out of date / Conflicting>
- **Prior findings (incremental only):** <resolved / still open / regressed counts>
- **Lanes:** Human required: N | Human suggested: N | Agentic: N | Static automation: N
- **Code-only excluded:** <count + category, e.g. "2 lockfiles", or "none">
- **Disclosed gaps:** <unverified claims count + categories, unmeasured blast radii, missing specs/checks, skipped sections>

## Units

### [Human required] <unit name> — `path:lines`

- **Why this lane:** <concrete Assess evidence / floor triggered>
- **Checkpoints:** <req → state>
- **Before you decide:** <one plain sentence naming what to verify and one concrete action>
- **Suggested review:** <request changes / needs human sign-off — never "approve">
- **Confirmed findings:**
  - `path:line` — <failure mode> (`<brief reason verified>`):
    ```<lang>
    <1–3 relevant lines>
    ```

### [Human suggested] <unit name> — `path:lines`

- **Why this lane:** ...
- **Agent verdict:** <approve / request changes>
- **Before you decide:** ...
- **Confirmed findings:** ... (or "none")

### [Agentic] <unit name> — `path:lines`

- **Why this lane:** ...
- **Agent verdict:** ...
- **Confirmed findings:** ... (or "none")

### [Static automation] <batch>

- **Scope:** <count + kind, e.g. "3 generated files">
- **Checks:** <observed status or "not run">
````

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
