---
name: assessment-data-model
description: This skill defines every table, view, policy, and seed row the Data Assessment Agent needs, as the contract Cortex Code builds from. Use this skill for any task involving creating, changing, or querying the Data Assessment Agent's working tables, human decision tables, or downstream views.
---

# Data Assessment Agent Data Model

## Overview

Cortex Code first creates the agent's working schema with the standard agent-schema grant pattern from the platform environment setup, then creates these objects in `<AGENT_DB>` with `CREATE ... IF NOT EXISTS`, running as `FW_ADMIN`. Working tables go in the agent's own schema, where `FW_AGENT_SERVICE` has full DML. Human-owned tables go in `DECISIONS`, where the agent role can only read and `FW_LEAD_VALIDATOR` can only insert. That split is what keeps approval in human hands.

## When to Use

- Generate or review the DDL for this agent.
- Add a column or view without breaking the contracts other agents read.
- Write queries for the app or for audits.

## Tables

**`ASSESSMENT.ASSESSMENT_QUEUE`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_SYSTEM VARCHAR NOT NULL
    OBJECT_FQN VARCHAR  -- NULL when the data is not in Snowflake yet
    DATA_OWNER VARCHAR
    QUEUE_STATUS VARCHAR NOT NULL  -- PENDING | DONE | FAILED | NOT_EVALUATED
    STATUS_REASON VARCHAR
    ENQUEUED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (RUN_ID, SOURCE_ID)

**`ASSESSMENT.ASSESSMENT_RUNS`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    STAGE VARCHAR NOT NULL  -- PROFILE | CLASSIFY | SCORE
    STATUS VARCHAR NOT NULL  -- RUNNING | COMPLETED | FAILED | SKIPPED
    FAILURE_REASON VARCHAR
    STARTED_AT TIMESTAMP_NTZ
    COMPLETED_AT TIMESTAMP_NTZ

**`ASSESSMENT.PROFILE_RESULTS`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    COLUMN_NAME VARCHAR NOT NULL
    DATA_TYPE VARCHAR
    ROW_COUNT NUMBER
    NULL_PCT NUMBER(6,2)
    DISTINCT_COUNT NUMBER
    IS_APPROX BOOLEAN DEFAULT TRUE
    SAMPLE_PCT NUMBER(5,2)
    PROFILED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`ASSESSMENT.RULE_RESULTS`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    RULE_TYPE VARCHAR NOT NULL  -- KEY_UNIQUENESS | FORMAT | ACCEPTED_VALUES | REFERENTIAL | VOLUME_RANGE
    RULE_TARGET VARCHAR NOT NULL
    RULE_ORIGIN VARCHAR NOT NULL  -- CONFIGURED | DECLARED | INFERRED | DEFAULT
    STATUS VARCHAR NOT NULL  -- EVALUATED | NOT_EVALUATED
    RECORDS_CHECKED NUMBER
    RECORDS_FAILED NUMBER
    DETAIL VARCHAR
    EVALUATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`ASSESSMENT.SENSITIVITY_FINDINGS`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    COLUMN_NAME VARCHAR NOT NULL
    SEMANTIC_CATEGORY VARCHAR
    PRIVACY_CATEGORY VARCHAR  -- IDENTIFIER | QUASI_IDENTIFIER | SENSITIVE | UNKNOWN
    CONFIDENCE VARCHAR
    NEEDS_MANUAL_REVIEW BOOLEAN DEFAULT FALSE
    REVIEW_REASON VARCHAR
    CLASSIFIED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`ASSESSMENT.DIMENSION_SCORES`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    SOURCE_SYSTEM VARCHAR NOT NULL
    COMPLETENESS_SCORE NUMBER(5,1)
    CONSISTENCY_SCORE NUMBER(5,1)
    VOLUME_SCORE NUMBER(5,1)
    RISK_LEVEL VARCHAR
    MISSING_DIMENSIONS ARRAY
    DRIVERS ARRAY
    CALCULATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`ASSESSMENT.ASSESSMENT_SCORES`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_SYSTEM VARCHAR NOT NULL
    OBJECT_FQN VARCHAR
    COMPLETENESS_SCORE NUMBER(5,1)
    CONSISTENCY_SCORE NUMBER(5,1)
    VOLUME_SCORE NUMBER(5,1)
    READINESS_SCORE NUMBER(5,1)
    RISK_LEVEL VARCHAR
    READINESS_BAND VARCHAR  -- READY | CONDITIONAL | NOT_READY
    NOT_READY_REASON VARCHAR
    DRIVERS ARRAY
    AGENT_RECOMMENDATION VARCHAR  -- ACCEPT | DOWNGRADE | RETURN_FOR_REMEDIATION (agent's, not a decision)
    RECOMMENDATION_RATIONALE VARCHAR
    SCORE_VERSION VARCHAR NOT NULL
    SCORED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (RUN_ID, SOURCE_ID)

**`DECISIONS.ASSESSMENT_SCORING_CONFIG`**

    SCORE_VERSION VARCHAR NOT NULL
    W_COMPLETENESS NUMBER(3,2) NOT NULL
    W_CONSISTENCY NUMBER(3,2) NOT NULL
    W_VOLUME NUMBER(3,2) NOT NULL
    NOT_READY_BELOW NUMBER(5,1) NOT NULL
    READY_AT_OR_ABOVE NUMBER(5,1) NOT NULL
    CONFIGURED_BY VARCHAR DEFAULT CURRENT_USER()
    CONFIGURED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DECISIONS.SOURCE_ASSESSMENT_CONFIG`**

    SOURCE_ID VARCHAR NOT NULL
    LANDED_OBJECT_FQN VARCHAR  -- Snowflake copy of a non-Snowflake source (e.g. landed by Openflow)
    REQUIRED_COLUMNS ARRAY
    KEY_COLUMNS ARRAY
    EXPECTED_MIN_ROWS NUMBER
    EXPECTED_MAX_ROWS NUMBER
    ACCEPTED_VALUES OBJECT  -- {"STATUS": ["A","I"]}
    FORMAT_RULES OBJECT  -- {"EMAIL": "^[^@]+@[^@]+$"}
    REFERENTIAL_RULES ARRAY  -- [{"column":"CUSTOMER_ID","parent_fqn":"DB.S.CUSTOMERS","parent_column":"ID"}]
    SAMPLE_PCT NUMBER(5,2)  -- NULL = full table
    CONFIGURED_BY VARCHAR DEFAULT CURRENT_USER()
    CONFIGURED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DECISIONS.ASSESSMENT_DECISION`**

    RUN_ID VARCHAR NOT NULL
    SOURCE_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    DECISION VARCHAR NOT NULL  -- ACCEPT | DOWNGRADE | RETURN_FOR_REMEDIATION
    FINAL_BAND VARCHAR NOT NULL
    RATIONALE VARCHAR NOT NULL
    CONDITIONS VARCHAR  -- conditions for downstream use / required fixes
    DECIDED_BY VARCHAR NOT NULL DEFAULT CURRENT_USER()
    DECIDED_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE()

## Views, Services and Policies

- `V_SOURCE_CONFIG`: the latest `SOURCE_ASSESSMENT_CONFIG` row per SOURCE_ID.
- `V_ACTIVE_SCORING_CONFIG`: the latest `ASSESSMENT_SCORING_CONFIG` row.
- `V_APPROVED_SOURCES` (downstream contract for Segment 2): the latest decision per source is ACCEPT or DOWNGRADE, joined to that run's score row, with conditions.
- `V_REVIEWED_SENSITIVE_FIELDS` (input for the Governance Agent): sensitivity findings for approved sources.
- `V_REVIEW_PACKAGE`: per run and source, the scores, band, risk, drivers, an array of NOT_EVALUATED checks, an array of sensitive fields, the agent recommendation and any decision.
- Semantic view `READINESS_SV` over `ASSESSMENT_SCORES`:
    - facts: readiness, completeness, consistency and volume scores;
    - dimensions: project, run, source, object, source system, risk, band, score version, scored time;
    - metrics: average readiness and source count.

    Grant SELECT to `FW_AGENT_SERVICE` and `FW_READER`.
- Seed: one `ASSESSMENT_SCORING_CONFIG` row: `v1`, 0.45 / 0.45 / 0.10, NOT_READY_BELOW 60, READY_AT_OR_ABOVE 85.
- Keys: RUN_ID is the orchestrator run id, and SOURCE_ID is the Discovery ASSET_ID.

## Coding Conventions

- Use `TIMESTAMP_NTZ` in UTC (`SYSDATE()`); uppercase identifiers; fully qualified names.
- Make DDL rerun-safe: `IF NOT EXISTS`, `CREATE OR REPLACE VIEW`, MERGE for seeds, `FORCE` when setting masking policies.
- Keep decision tables append-only; never grant UPDATE or DELETE on them.
- Never rename a column used by a downstream view without updating every reader.
