---
name: discovery-validation-handoff
description: This skill defines how the Discovery Agent packages findings for Lead Validator review through build_review_package and submit_handoff, how decisions are recorded individually or in bulk, and how the approval gate releases confirmed scope to the Data Assessment Agent. Use this skill for any task involving discovery review packages, scope confirmation, disputed findings, decision history, or the V_CONFIRMED_SCOPE contract.
---

# Discovery Validation Handoff

## Overview

This skill covers the Hand-off phase. `build_review_package` turns the sweep into one finding per decision, each with a recommendation and evidence. The Lead Validator decides them; the agent never does.

## When to Use

- Build the scope review screen.
- Decide findings, including in bulk.
- Send the agent back for more evidence.
- Release scope to Data Assessment.

## Instructions

1. `build_review_package` refuses to run until extraction, catalog and dependency phases are finished. It then generates SCOPE, ORPHAN_CANDIDATE, REMOVAL, UNDOCUMENTED, UNRESOLVED_DEPENDENCY, PARTIAL_COVERAGE and CIRCULAR_DEPENDENCY findings, without duplicates on rerun. It closes the sweep as COMPLETED or PARTIAL and returns coverage, changes, inventory, dependencies, findings by type and the top 20 by priority.
2. SCOPE recommendations follow fixed rules:
    - LIKELY_OUT_OF_SCOPE when the name matches `.*(_BKP|_BAK|_BACKUP|_OLD|_TMP|_TEMP|_TEST|_COPY|_ARCHIVE|_DEPRECATED)[0-9_]*$` (case-insensitive);
    - INVESTIGATE for a native asset with no current edges and no recent access (usage evidence required);
    - IN_SCOPE otherwise.

   Priority is `LEAST(100, 10 × downstream + 5 × upstream + 10 if NEW + 5 if TABLE)`. Other findings use fixed priorities:

    | Finding | Priority |
    | --- | --- |
    | PARTIAL_COVERAGE | 90 |
    | CIRCULAR_DEPENDENCY | 70 |
    | REMOVAL | 60 |
    | UNRESOLVED_DEPENDENCY | 50 |
    | UNDOCUMENTED | 25 |
    | ORPHAN_CANDIDATE | 20 |
    | REQUIREMENT_COVERAGE_GAP from `add_finding` | 80 |

    UNDOCUMENTED and UNRESOLVED_DEPENDENCY are one finding per source, with a count and a sample of names.
3. A SCOPE finding is raised for an asset that is new, changed, or has never been confirmed or rejected, so already-settled assets do not come back every sweep.
4. The handoff payload contains `sweep_id`, `coverage`, `inventory`, `changes`, `dependencies`, `findings_by_type`, `top_findings`, `requirement_coverage_gaps`, `reviewer_comments_addressed` and `recommended_next_step`.
5. Decide findings:

        CALL <AGENT_DB>.DISCOVERY.SP_DECIDE_DISCOVERY_BULK('<SWEEP_ID>', 'SCOPE', 'IN_SCOPE', 'CONFIRMED', 'Reviewed list with client');
        CALL <AGENT_DB>.DISCOVERY.SP_DECIDE_DISCOVERY_FINDING('<FINDING_ID>', 'DISPUTED', 'Owner says this feeds payroll');

6. Decide the handoff with `CONTROL.SP_RECORD_DECISION`:
    - **MODIFY** when anything is DISPUTED or NEEDS_MORE_EVIDENCE. The agent opens a new sweep, gathers evidence, and adds findings.
    - **APPROVE** runs `SP_GATE_DISCOVERY`: every finding must be CONFIRMED or REJECTED, with at least one asset in scope.

7. Data Assessment reads `DISCOVERY.V_CONFIRMED_SCOPE`, the latest SCOPE decision per asset that equals CONFIRMED.

## Coding Conventions

- Keep agent recommendations (`DISCOVERY_FINDING`) separate from human decisions (`DECISIONS.DISCOVERY_DECISION`).
- Decisions are append-only; reversals are new rows.
- Label partial coverage plainly in the summary.
