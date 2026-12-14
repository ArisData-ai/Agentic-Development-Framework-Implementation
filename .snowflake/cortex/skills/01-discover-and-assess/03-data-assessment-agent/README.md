# Data Assessment Agent

**Segment 1: Discover & Assess · Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT`**

The Data Assessment Agent tells the team what is usable before design starts. It assesses every source Discovery confirmed, recommends what to do with each, and stops at the Lead Validator, who decides what moves to Architect & Design.

## How It Works

| Phase | What the agent does | Tools |
| --- | --- | --- |
| Sense | Queues confirmed in-scope tables and views; non-Snowflake data is flagged NOT_EVALUATED | `enqueue_confirmed_scope` |
| Act | Profiles, runs consistency checks, classifies sensitivity, scores readiness and risk | `assess_queue` |
| Hand off | Reviews results, recommends ACCEPT / DOWNGRADE / RETURN_FOR_REMEDIATION, submits | `get_assessment_results`, `save_recommendations`, `readiness_analyst`, `submit_handoff` |

## Scoring at a Glance

| Dimension | Default |
| --- | --- |
| Completeness | 100 − average null % over required columns (all columns if not configured) |
| Consistency | % of checked records passing key, format, accepted-value and referential checks |
| Volume | 100 in range, 50 out of range, 0 empty (non-empty check if no range is set) |
| Readiness | 0.45 × completeness + 0.45 × consistency + 0.10 × volume |
| Band | NOT_READY < 60 ≤ CONDITIONAL < 85 ≤ READY; HIGH risk caps at CONDITIONAL; any failed stage or missing dimension is NOT_READY |
| Risk | HIGH for IDENTIFIER, SENSITIVE or UNKNOWN; MEDIUM for QUASI_IDENTIFIER; else LOW |

## Folder Structure

    03-data-assessment-agent/
    ├── README.md
    ├── SKILL.md
    └── references/
        ├── assessment-agent-specification.md
        ├── assessment-data-model.md
        ├── assessment-review-screen.md
        ├── data-sensitivity-classification.md
        ├── data-source-profiling.md
        ├── lead-validator-handoff.md
        └── migration-readiness-scoring.md

## Prerequisites

- Platform orchestration deployed; Discovery scope approved.
- `FW_AGENT_SERVICE` has SELECT on in-scope source objects and the `SNOWFLAKE.CLASSIFICATION_ADMIN` database role (plus `APPLY TAG` if auto-tagging is wanted).
- Scoring calibrated with the Lead Validator for the engagement.

## Outputs

- Profile, rule, sensitivity and score tables keyed by RUN_ID and SOURCE_ID
- Agent recommendations with rationale
- Lead Validator decisions; `V_APPROVED_SOURCES` and `V_REVIEWED_SENSITIVE_FIELDS` for Segment 2
- `READINESS_SV` semantic view for plain-language readiness questions

## Human Accountability

Recommendations are labelled as the agent's. Only the Lead Validator's decision releases a source to design, and the agent's role cannot write decisions.
