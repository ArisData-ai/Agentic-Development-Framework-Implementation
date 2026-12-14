---
name: lead-validator-handoff
description: This skill defines how the Data Assessment Agent records its per-source recommendations, submits the assessment handoff, and how the Lead Validator decides sources, passes the approval gate, and releases accepted sources and reviewed sensitive fields to Segment 2, with Cortex Analyst answering readiness questions. Use this skill for any task involving assessment review packages, validator decisions, remediation loops, downstream views, or the readiness semantic view.
---

# Lead Validator Handoff

## Overview

This skill covers the Hand-off phase. The agent's recommendation and the human decision are stored separately and labelled as such.

## When to Use

- Build the assessment review screen.
- Decide sources and approve the stage.
- Send sources back for remediation and reassess them.
- Ask readiness questions in plain language.

## Instructions

1. After `get_assessment_results`, the agent saves one recommendation per source:

        [{"source_id": "AST-...", "recommended_action": "DOWNGRADE",
          "rationale": "92 readiness but EMAIL and FULL_NAME are identifiers; mask in design"}]

2. Reviewers use `ASSESSMENT.V_REVIEW_PACKAGE`. It shows identity and owner, score version, dimension scores, band, risk, drivers, checks not evaluated, sensitive fields, the agent recommendation, and any decision already made.
3. The handoff payload contains `run_id`, `score_version`, `by_band_and_risk`, `sources`, `sensitive_field_summary`, `not_evaluated`, `reviewer_comments_addressed` and `recommended_next_step`.
4. Decide each source (append-only, rationale required; conditions required for remediation):

        CALL <AGENT_DB>.ASSESSMENT.SP_DECIDE_ASSESSMENT('<RUN_ID>', '<SOURCE_ID>', 'ACCEPT', 'READY', 'Meets thresholds');
        CALL <AGENT_DB>.ASSESSMENT.SP_DECIDE_ASSESSMENT('<RUN_ID>', '<SOURCE_ID>', 'RETURN_FOR_REMEDIATION', 'NOT_READY',
             'Duplicate keys', 'Client to dedupe CUSTOMER_ID and reload');

5. Approve the handoff with `CONTROL.SP_RECORD_DECISION`. `SP_GATE_ASSESSMENT` requires a decision on every source in the run, with at least one accepted or downgraded. The project then waits for Segment 2.
6. Downstream contracts: `V_APPROVED_SOURCES` (latest decision per source is ACCEPT or DOWNGRADE, with conditions) and `V_REVIEWED_SENSITIVE_FIELDS`.
7. `READINESS_SV` backs the agent's `readiness_analyst` tool and can be used in Snowflake Intelligence. Example questions: which sources are not ready, how readiness differs by source system, and how scores changed across runs.

## Coding Conventions

- Require a rationale and a named decision maker for every decision.
- Never overwrite a decision; add a new row.
- Report current readiness from the latest RUN_ID per source.
- Limit review data to each reviewer's access level.
