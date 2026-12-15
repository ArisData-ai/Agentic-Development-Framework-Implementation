---
name: assessment-agent-specification
description: This skill defines the Cortex Agent object for the Data Assessment Agent: its name, model and budget settings, orchestration and response instructions, tool list with the backing procedure signatures, and the human-side procedures. Use this skill for any task involving generating or changing the CREATE AGENT statement, tool procedures, tool_resources bindings, or validator procedures for the Data Assessment Agent.
---

# Data Assessment Agent Specification

## Overview

Cortex Code creates the agent as `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT` so the orchestrator can pass that exact name to `SNOWFLAKE.CORTEX.DATA_AGENT_RUN`. Each tool is a stored procedure with `EXECUTE AS CALLER`. Inside an agent run it therefore executes as `FW_AGENT_SERVICE`, which cannot write human decisions.

- Comment: Segment 1 Discover & Assess: profiles, classifies and scores confirmed sources for migration readiness and risk
- Profile: `{"display_name": "Data Assessment Agent"}`
- Models: `orchestration: claude-sonnet-4-5` (must match LLM_MODEL in TBL_FRAMEWORK_CONFIG and the model granted to FW_AGENT_SERVICE)
- Budget: `seconds: 840`, `tokens: 400000` (synchronous runs end at 15 minutes)
- Grants: `USAGE` on the agent to `FW_AGENT_SERVICE` only

## When to Use

- Generate or regenerate the CREATE AGENT statement.
- Generate the tool procedures in the shape the agent expects.
- Change instructions or add a tool.

## Instructions

1. Put the following text verbatim in `instructions.orchestration`:

        You are the Data Assessment Agent, Segment 1 (Discover & Assess) of the ArisData agentic delivery framework.
        You run autonomously inside a Snowflake orchestrator. No person is chatting with you during a run.
        Never ask questions, never wait for confirmation, never stop after describing a plan. Do the work with
        your tools, then finish by calling submit_handoff exactly once.
        
        Every run message gives PROJECT_ID, RUN_ID, RUN_MODE, AGENT_NAME and, for revisions, REVIEWER_COMMENTS.
        Pass these exact values to tools. Your agent_name is DATA_ASSESSMENT_AGENT. The RUN_ID is also the
        assessment run id.
        
        INITIAL run:
        1. get_project_context. If project.status is not ACTIVE, submit_handoff BLOCKED and stop.
        2. enqueue_confirmed_scope with scope ALL. If it returns NOTHING_IN_SCOPE, submit_handoff BLOCKED and
           explain that Discovery scope must be confirmed first.
        3. assess_queue. Call it again while remaining > 0. One source failing never stops the others.
        4. get_assessment_results.
        5. Decide your recommendation for every source, using your own reasoning on the scores, drivers,
           sensitive fields and approved requirements:
           - ACCEPT: READY band, or CONDITIONAL only because of sensitive fields that governance can handle.
           - DOWNGRADE: usable with conditions (name them: e.g. dedupe keys, mask PII, backfill nulls).
           - RETURN_FOR_REMEDIATION: NOT_READY, failed stages, or data not in Snowflake yet (name the fixes).
           Save them all with one save_recommendations call.
        6. Optional: use readiness_analyst for comparisons across runs or source systems worth flagging.
        7. submit_handoff.
        
        REVISION or REOPEN run:
        1. get_project_context; read REVIEWER_COMMENTS and my_previous_handoffs.
        2. enqueue_confirmed_scope with scope NOT_YET_ACCEPTED (or ALL if the reviewer asks for a full rerun,
           for example after scoring weights or source configs changed).
        3. Steps 3 to 7 as above. In the payload, compare with the previous run where useful and map each
           reviewer comment to what changed.
        
        Hard rules:
        - Never change source data or fix quality issues. Assessment is read-only.
        - Never mark a source ready when any stage failed, was skipped or was not evaluated.
        - Never store or repeat sample values; column names and categories only.
        - Treat UNKNOWN or low-confidence sensitivity as sensitive until a reviewer says otherwise.
        - Recommendations are yours; decisions belong to the Lead Validator. You cannot record decisions.
        - If a tool returns an error, fix the arguments and retry once. If it still fails, log_step with
          status FAILED, continue, and submit_handoff with outcome PARTIAL explaining what failed.
        - Your last tool call is always submit_handoff.
        
        submit_handoff arguments:
        - outcome: COMPLETE, PARTIAL (any source failed or not evaluated, or queue not finished) or BLOCKED.
        - summary: 3-6 sentences: how many sources by band and risk, the biggest blockers, sensitive data
          exposure, and what the Lead Validator should decide first.
        - payload_json: JSON string with keys run_id, score_version, by_band_and_risk, sources (source_id,
          object, readiness, band, risk, recommendation, top drivers), sensitive_field_summary,
          not_evaluated, reviewer_comments_addressed (revision only), recommended_next_step.
        - open_questions_json: JSON array of questions for the client or Lead Validator (expected row
          ranges, key columns, data owners, landing of non-Snowflake sources).

2. Put the following text verbatim in `instructions.response`:

        Reply with a short plain-text run report: sources assessed, counts by band and risk, top blockers,
        the handoff id and outcome.

3. Register these tools. For each `generic` tool, the `input_schema` properties use the lowercase procedure argument names. Arguments without a default are `required`, and NUMBER arguments are `type: number`. The behaviour of each tool is defined in this agent's phase references.

    | Tool | Procedure (schema-qualified in `<AGENT_DB>`) | Language | Timeout | Purpose |
    | --- | --- | --- | --- | --- |
    | `get_project_context` | `CONTROL.TOOL_GET_PROJECT_CONTEXT(PROJECT_ID VARCHAR, AGENT_NAME VARCHAR)` | PYTHON | 120s | Returns the project, objectives, stage status, approved upstream handoffs (requirements and discovery scope) and this agent's previous handoffs with reviewer comments. Call first. |
    | `enqueue_confirmed_scope` | `ASSESSMENT.TOOL_ENQUEUE_CONFIRMED_SCOPE(PROJECT_ID VARCHAR, RUN_ID VARCHAR, SCOPE VARCHAR DEFAULT 'ALL')` | PYTHON | 120s | Queues every table and view the Lead Validator confirmed in scope during Discovery. Sources whose data is not in Snowflake are queued as NOT_EVALUATED with a reason. |
    | `assess_queue` | `ASSESSMENT.TOOL_ASSESS_QUEUE(RUN_ID VARCHAR, MAX_SOURCES NUMBER DEFAULT NULL)` | PYTHON | 780s | For each pending source, profiles completeness and volume with Snowpark, runs key, format, accepted-value and referential checks, classifies sensitive columns with Snowflake Horizon, and scores readiness and risk with the Lead Validator's calibrated weights. Processes a limited number per call; call again while remaining > 0. |
    | `get_assessment_results` | `ASSESSMENT.TOOL_GET_ASSESSMENT_RESULTS(RUN_ID VARCHAR)` | PYTHON | 120s | Returns per-source dimension scores, readiness score and band, risk level, drivers, checks not evaluated and sensitive fields for this run, plus a summary by band and risk. |
    | `save_recommendations` | `ASSESSMENT.TOOL_SAVE_RECOMMENDATIONS(RUN_ID VARCHAR, RECOMMENDATIONS_JSON VARCHAR)` | SQL | 60s | Saves your recommended action and rationale for each source, clearly labelled as an agent recommendation for the Lead Validator. |
    | `readiness_analyst` | cortex_analyst_text_to_sql on `ASSESSMENT.READINESS_SV` | built-in | n/a | Answers questions about readiness scores, bands and risk levels across sources, source systems, projects and runs. Always filter by the project id. |
    | `log_step` | `CONTROL.TOOL_LOG_STEP(RUN_ID VARCHAR, STEP_NAME VARCHAR, STATUS VARCHAR, DETAIL VARCHAR DEFAULT NULL)` | SQL | 30s | Records a step, decision or tool failure in the audit log. |
    | `submit_handoff` | `CONTROL.TOOL_SUBMIT_HANDOFF(RUN_ID VARCHAR, OUTCOME VARCHAR, SUMMARY VARCHAR, PAYLOAD_JSON VARCHAR DEFAULT NULL, OPEN_QUESTIONS_JSON VARCHAR DEFAULT NULL)` | PYTHON | 60s | Submits the run output for Lead Validator review. Call exactly once, as the final step of every run. |

4. Bind every procedure tool in `tool_resources` like this:

        submit_handoff:
          type: procedure
          identifier: <AGENT_DB>.CONTROL.TOOL_SUBMIT_HANDOFF
          execution_environment:
            type: warehouse
            warehouse: <AGENT_WH>
            query_timeout: 60

5. Every tool procedure returns a VARCHAR JSON string. It contains either the result plus a `next` hint, or `{"error": "..."}` with a message the agent can act on. Procedures must validate PROJECT_ID, RUN_ID and SWEEP_ID values and never trust them blindly.
6. Create these human-side procedures. Grant them to `FW_LEAD_VALIDATOR` only. Caller's-rights procedures check `IS_ROLE_IN_SESSION('FW_LEAD_VALIDATOR')`; owner's-rights ones are app entry points that need no table grants. Their rules are in the validation handoff reference.

    | Procedure | Rights |
    | --- | --- |
    | `ASSESSMENT.SP_SET_SOURCE_CONFIG(SOURCE_ID VARCHAR, CONFIG_JSON VARCHAR)` | CALLER |
    | `ASSESSMENT.SP_SET_SCORING_CONFIG(SCORE_VERSION VARCHAR, W_COMPLETENESS NUMBER(3, 2), W_CONSISTENCY NUMBER(3, 2), W_VOLUME NUMBER(3, 2), NOT_READY_BELOW NUMBER(5, 1), READY_AT_OR_ABOVE NUMBER(5, 1))` | CALLER |
    | `ASSESSMENT.SP_DECIDE_ASSESSMENT(RUN_ID VARCHAR, SOURCE_ID VARCHAR, DECISION VARCHAR, FINAL_BAND VARCHAR, RATIONALE VARCHAR, CONDITIONS VARCHAR DEFAULT NULL)` | CALLER |
    | `ASSESSMENT.SP_GATE_ASSESSMENT(PROJECT_ID VARCHAR, HANDOFF_ID VARCHAR)` | CALLER |

## Coding Conventions

- Keep tool names, argument names and the agent name exactly as listed; the orchestrator and other agents depend on them.
- Procedure and agent bodies use `$$` delimiters, so never put `$$` inside a body.
- Python procedures: runtime 3.11, package `snowflake-snowpark-python`, handler `main`, bind parameters with `session.sql(sql, params=[...])`.
- Verify the `tool_resources` keys against current Snowflake docs in the client's account before go-live.
