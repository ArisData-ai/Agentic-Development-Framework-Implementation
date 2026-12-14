---
name: data-assessment-agent
description: This skill defines the Data Assessment Agent, a Cortex Agent that autonomously profiles, classifies, and scores every source confirmed in scope by Discovery, recommends an action per source, and hands scored findings to the Lead Validator through Snowpark tools, Snowflake Horizon classification, and Cortex Analyst. Use this skill for any task involving deploying, running, chaining, or troubleshooting the Data Assessment Agent, migration readiness scoring, sensitivity findings, calibration, or releasing sources to Architect & Design.
---

# Data Assessment Agent

## Overview

The Data Assessment Agent is the third agent in Segment 1. It is created as `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT` and runs after the Lead Validator approves Discovery scope.

It queues every confirmed in-scope table and view. It profiles completeness and volume, runs consistency checks, classifies sensitive columns, and scores readiness and risk with the Lead Validator's calibrated weights. It then reasons over the results to recommend ACCEPT, DOWNGRADE or RETURN_FOR_REMEDIATION for each source. The orchestrator RUN_ID is the assessment RUN_ID, so every reassessment keeps earlier results.

### Implementation Note

- Defaults (weights 0.45/0.45/0.10, thresholds 60/85, risk rules, sensitive-name patterns, inferred-key rules) are starting points. Calibrate them with the Lead Validator through `SP_SET_SCORING_CONFIG` and `SP_SET_SOURCE_CONFIG` before relying on bands.
- Without a per-source config, completeness uses all columns, keys are taken from declared primary keys or inferred from `*_ID` columns, and volume is a non-empty check. Every default is listed as a driver.
- Non-Snowflake sources are assessed only after their data lands in Snowflake (set `landed_object_fqn`). Until then they are NOT_EVALUATED.
- Test in a non-production account first. Confirm the `SYSTEM$CLASSIFY` output format, the edition needed for classification, and semantic view privileges.

## When to Use

- Deploy or redeploy the Data Assessment Agent.
- Calibrate scoring or set per-source expectations.
- Review and decide sources as the Lead Validator.
- Investigate a failed or NOT_READY source.

## Instructions

1. Build with Cortex Code after the platform orchestration exists, in this order:
    - objects from `references/assessment-data-model.md`;
    - tool procedures from `references/assessment-agent-specification.md`, with behaviour from the profiling, classification, scoring and handoff references;
    - human-side procedures and the gate `SP_GATE_ASSESSMENT` from `references/lead-validator-handoff.md`;
    - the CREATE AGENT statement from `references/assessment-agent-specification.md`.

2. Optionally set per-source inputs before the run:

        CALL <AGENT_DB>.ASSESSMENT.SP_SET_SOURCE_CONFIG('<ASSET_ID>',
             '{"key_columns":["CUSTOMER_ID"],"expected_min_rows":1000,"expected_max_rows":5000000}');

3. The agent runs this sequence:

        get_project_context -> enqueue_confirmed_scope -> assess_queue (repeat while remaining > 0)
        -> get_assessment_results -> save_recommendations -> [readiness_analyst] -> submit_handoff

    REVISION runs use scope `NOT_YET_ACCEPTED`, or `ALL` after recalibration.

4. The Lead Validator decides every source in the run:

        CALL <AGENT_DB>.ASSESSMENT.SP_DECIDE_ASSESSMENT('<RUN_ID>', '<SOURCE_ID>', 'DOWNGRADE', 'CONDITIONAL',
             'Usable with masking', 'Mask EMAIL and FULL_NAME; dedupe CUSTOMER_ID');

5. Approving the handoff runs `SP_GATE_ASSESSMENT`: every source must be decided, and at least one must be accepted or downgraded. Sources then appear in `ASSESSMENT.V_APPROVED_SOURCES` for Segment 2, and their reviewed sensitive fields appear in `V_REVIEWED_SENSITIVE_FIELDS` for the Governance Agent.
6. RETURN_FOR_REMEDIATION sources are reassessed under a new RUN_ID after fixes (`CONTROL.SP_RETRY_AGENT` or MODIFY).

## Coding Conventions

- Key results by RUN_ID and SOURCE_ID; never overwrite earlier runs.
- Assess sources independently; one failure never stops the queue.
- Never mark a source ready when a stage failed, was skipped or was not evaluated.
- Never store sample values; keep metrics, column names and categories only.
- Read-only access to sources; never fix data during assessment.

## References

- `references/assessment-review-screen.md`: Review app screen `readiness_review`: setup, review and settings pages.
- `references/assessment-data-model.md`: Tables, views, semantic view and seed rows.
- `references/assessment-agent-specification.md`: CREATE AGENT contract, instructions, tools, procedure signatures.
- `references/data-source-profiling.md`: Profiling, consistency checks, per-source config.
- `references/data-sensitivity-classification.md`: Horizon classification, manual-review rules.
- `references/migration-readiness-scoring.md`: Dimensions, risk, bands, calibration.
- `references/lead-validator-handoff.md`: Recommendations, decisions, gate, downstream views, Cortex Analyst.
