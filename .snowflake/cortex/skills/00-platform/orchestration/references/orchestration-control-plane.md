---
name: orchestration-control-plane
description: This skill defines the shared control tables, stream, configuration seeds, and status views that every agent in every segment, the orchestrator, and the review app use. Use this skill for any task involving generating or changing projects, agent registry, routing, run queue, runs, threads, handoffs, approvals, audit log, or framework configuration.
---

# Orchestration Control Plane

## Overview

These objects live in `<AGENT_DB>.CONTROL`, except `APPROVALS`, which lives in `<AGENT_DB>.DECISIONS`. They are the only shared contract between agents, segments and the review app, so their names and columns must not drift. They hold no segment-specific data: each segment adds its own rows to `SEGMENT`, `AGENT_REGISTRY` and `SEGMENT_ROUTING`.

## When to Use

- Generate the control-plane DDL.
- Build app screens for project status and review.
- Query runs, threads, handoffs or audit history.

## Tables

**`CONTROL.FRAMEWORK_CONFIG`**

    CONFIG_KEY VARCHAR NOT NULL
    CONFIG_VALUE VARIANT NOT NULL
    DESCRIPTION VARCHAR
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (CONFIG_KEY)

**`CONTROL.PROJECT`**

    PROJECT_ID VARCHAR NOT NULL
    PROJECT_NAME VARCHAR NOT NULL
    CLIENT_NAME VARCHAR NOT NULL
    DESCRIPTION VARCHAR
    STATUS VARCHAR NOT NULL DEFAULT 'ACTIVE'  -- ACTIVE | ON_HOLD | AWAITING_NEXT_SEGMENT | COMPLETED
    CURRENT_SEGMENT NUMBER NOT NULL DEFAULT 1
    CREATED_BY VARCHAR DEFAULT CURRENT_USER()
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (PROJECT_ID)

**`CONTROL.PROJECT_ROLE_MAP`**

    PROJECT_ID VARCHAR NOT NULL
    ROLE_NAME VARCHAR NOT NULL
    PRIMARY KEY (PROJECT_ID, ROLE_NAME)

**`CONTROL.AGENT_REGISTRY`**

    AGENT_NAME VARCHAR NOT NULL  -- e.g. REQUIREMENTS_AGENT
    AGENT_FQN VARCHAR NOT NULL  -- passed to DATA_AGENT_RUN
    DISPLAY_NAME VARCHAR NOT NULL
    SEGMENT_NO NUMBER NOT NULL
    SEQUENCE_NO NUMBER NOT NULL
    APPROVER_ROLE VARCHAR NOT NULL  -- role that must be in session to decide
    GATE_PROCEDURE VARCHAR  -- domain checks run before APPROVE is accepted
    TASK_PROMPT VARCHAR  -- appended to every run message
    REVIEW_SCREEN VARCHAR  -- review app screen key for this agent's handoffs, e.g. requirements_review
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (AGENT_NAME)

**`CONTROL.SEGMENT`**

    SEGMENT_NO NUMBER NOT NULL
    SEGMENT_NAME VARCHAR NOT NULL  -- e.g. Discover & Assess
    OWNER_ROLE VARCHAR NOT NULL  -- segment owner role, e.g. FW_LEAD_VALIDATOR
    DESCRIPTION VARCHAR
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE
    PRIMARY KEY (SEGMENT_NO)

**`CONTROL.SEGMENT_ROUTING`**

    FROM_AGENT VARCHAR NOT NULL  -- 'START' for the entry point
    TO_AGENT VARCHAR NOT NULL
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE
    PRIMARY KEY (FROM_AGENT, TO_AGENT)

**`CONTROL.AGENT_RUN_REQUEST`**

    REQUEST_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    RUN_MODE VARCHAR NOT NULL DEFAULT 'INITIAL'  -- INITIAL | REVISION | REOPEN
    REVIEWER_COMMENTS VARCHAR
    REQUESTED_BY VARCHAR DEFAULT CURRENT_USER()
    REQUESTED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (REQUEST_ID)

**`CONTROL.DISPATCH_LOG`**

    REQUEST_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    RUN_MODE VARCHAR NOT NULL
    REVIEWER_COMMENTS VARCHAR
    REQUESTED_BY VARCHAR
    REQUESTED_AT TIMESTAMP_NTZ
    PICKED_AT TIMESTAMP_NTZ
    RUN_ID VARCHAR
    OUTCOME VARCHAR  -- NULL until processed
    DETAIL VARCHAR
    PRIMARY KEY (REQUEST_ID)

**`CONTROL.AGENT_RUNS`**

    RUN_ID VARCHAR NOT NULL
    REQUEST_ID VARCHAR
    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    RUN_MODE VARCHAR NOT NULL
    ATTEMPT_NO NUMBER NOT NULL
    STATUS VARCHAR NOT NULL  -- RUNNING | COMPLETED | NO_HANDOFF | FAILED
    THREAD_ID NUMBER
    PARENT_MESSAGE_ID NUMBER
    REQUEST_BODY VARIANT
    RESPONSE VARIANT
    RESPONSE_TEXT VARCHAR
    ERROR_MESSAGE VARCHAR
    STARTED_AT TIMESTAMP_NTZ
    COMPLETED_AT TIMESTAMP_NTZ
    PRIMARY KEY (RUN_ID)

**`CONTROL.AGENT_THREADS`**

    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    THREAD_ID NUMBER NOT NULL
    LAST_ASSISTANT_MESSAGE_ID NUMBER NOT NULL
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (PROJECT_ID, AGENT_NAME)

**`CONTROL.HANDOFFS`**

    HANDOFF_ID VARCHAR NOT NULL
    RUN_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    OUTCOME VARCHAR NOT NULL  -- COMPLETE | PARTIAL | BLOCKED
    SUMMARY VARCHAR NOT NULL
    PAYLOAD VARIANT
    OPEN_QUESTIONS VARIANT
    SUBMITTED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (HANDOFF_ID)

**`CONTROL.AUDIT_LOG`**

    EVENT_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR
    RUN_ID VARCHAR
    AGENT_NAME VARCHAR
    ACTOR VARCHAR DEFAULT CURRENT_USER()
    ACTOR_ROLE VARCHAR DEFAULT CURRENT_ROLE()
    EVENT_TYPE VARCHAR NOT NULL
    DETAIL VARIANT
    EVENT_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (EVENT_ID)

**`DECISIONS.APPROVALS`**

    APPROVAL_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    HANDOFF_ID VARCHAR  -- NULL for SKIP
    DECISION VARCHAR NOT NULL  -- APPROVE | MODIFY | REJECT | SKIP | SUPERSEDED
    COMMENTS VARCHAR
    DECIDED_BY VARCHAR NOT NULL DEFAULT CURRENT_USER()
    DECIDED_ROLE VARCHAR DEFAULT CURRENT_ROLE()
    DECIDED_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE()
    PRIMARY KEY (APPROVAL_ID)

## Stream, Seeds and Views

- Stream `AGENT_RUN_REQUEST_STREAM` on `AGENT_RUN_REQUEST`, `APPEND_ONLY = TRUE`. Grant SELECT to `FW_AGENT_SERVICE`.
- Seed `FRAMEWORK_CONFIG` with MERGE, so existing values are never overwritten:

    | Key | Default |
    | --- | --- |
    | `LLM_MODEL` | `claude-4-sonnet` (must be enabled in the region) |
    | `CHUNK_SIZE` | 1500 |
    | `CHUNK_OVERLAP` | 200 |
    | `EXTRACTION_BATCH_CHUNKS` | 12 |
    | `EXTRACTION_MAX_BATCHES_PER_CALL` | 15 |
    | `USAGE_LOOKBACK_DAYS` | 90 |
    | `CLASSIFY_SAMPLE_COUNT` | 10000 |
    | `CLASSIFY_AUTO_TAG` | TRUE |
    | `ASSESS_MAX_SOURCES_PER_CALL` | 10 |

- `V_HANDOFF_STATUS`: each handoff with its latest APPROVALS row. `REVIEW_STATUS` = PENDING_REVIEW, APPROVE, MODIFY, REJECT or SUPERSEDED.
- `V_AGENT_STAGE_STATUS`: per project and registered agent (segments up to the project's current one), `STAGE_STATUS` is evaluated in this order:
    1. QUEUED: an undispatched request is newer than the last run.
    2. SKIPPED: a SKIP is newer than the last run.
    3. RUNNING.
    4. FAILED: the last run is FAILED or NO_HANDOFF.
    5. The review status of the last run's handoff.
    6. NOT_STARTED.

  It also shows the last run, handoff, review comments and skip reason.
- `V_REVIEW_QUEUE`: the latest pending handoff per project and agent, with the approver role, project name, summary, payload and open questions.
- Grants:
    - Every segment owner role gets INSERT on `AGENT_RUN_REQUEST` and `AUDIT_LOG`, and UPDATE on `PROJECT`.
    - `FW_AGENT_SERVICE` gets DML on CONTROL through future grants and SELECT only on `DECISIONS`.

## Coding Conventions

- Treat `PROJECT` rows as app-created only (through `SP_CREATE_PROJECT`).
- Never update or delete `APPROVALS` or `AUDIT_LOG` rows.
- Use `TIMESTAMP_NTZ` UTC with `SYSDATE()`.
