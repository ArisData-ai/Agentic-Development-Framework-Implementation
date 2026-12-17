
ø1
_internal/object-catalog.mdÛ0# Agentic Framework Object Catalog (internal)

Personal reference for objects built in `DB_AGENTIC_FW`. Not committed to git (`_internal/` is in `.gitignore`).

Conventions: schemas `SCH_`, tables `TBL_`, views `VW_`. Streams keep their skill names.

## Control plane

Source SQL: `00-platform/control-plane/01_tables.sql` ‚Äì `05_grants.sql`.

### Tables

| Table | What it stores |
| --- | --- |
| `SCH_CONTROL.TBL_FRAMEWORK_CONFIG` | Framework settings as key/value pairs: LLM model, chunk size and overlap, extraction batch sizes, usage look-back days, classification sampling and auto-tagging. 9 rows seeded. |
| `SCH_CONTROL.TBL_PROJECT` | One row per client project: name, client, status (ACTIVE / ON_HOLD / AWAITING_NEXT_SEGMENT / COMPLETED) and current segment. App-created only (`SP_CREATE_PROJECT`). |
| `SCH_CONTROL.TBL_PROJECT_ROLE_MAP` | Which roles can access each project (project ‚Üí role). |
| `SCH_CONTROL.TBL_SEGMENT` | Framework segments (e.g. "Discover & Assess"): number, name, owner role, active flag. |
| `SCH_CONTROL.TBL_AGENT_REGISTRY` | Every agent: Cortex Agent FQN, segment and order, approver role, optional gate procedure, task prompt, review-app screen key. |
| `SCH_CONTROL.TBL_SEGMENT_ROUTING` | Agent-to-agent routes (who runs next after approval). `START` marks the entry point. |
| `SCH_CONTROL.TBL_AGENT_RUN_REQUEST` | The queue. Each row asks for an agent to run on a project: INITIAL, REVISION (with reviewer comments) or REOPEN. Its stream triggers dispatch. |
| `SCH_CONTROL.TBL_DISPATCH_LOG` | How the dispatcher handled each request: pick-up time, run started, outcome, details. |
| `SCH_CONTROL.TBL_AGENT_RUNS` | Every agent execution: attempt number, status (RUNNING / COMPLETED / NO_HANDOFF / FAILED), thread and message IDs, full request and response, error, timings. |
| `SCH_CONTROL.TBL_AGENT_THREADS` | Persistent Cortex Agent thread per project and agent, plus last assistant message ID, so later runs continue the same conversation. |
| `SCH_CONTROL.TBL_HANDOFFS` | What an agent submits for review: outcome (COMPLETE / PARTIAL / BLOCKED), summary, payload, open questions. |
| `SCH_CONTROL.TBL_AUDIT_LOG` | Every run, tool step, handoff, decision and routing event, with actor, role and details. Never updated or deleted. |
| `SCH_DECISIONS.TBL_APPROVALS` | Human review decisions on handoffs (APPROVE / MODIFY / REJECT / SKIP / SUPERSEDED), with comments, who decided and under which role. Never updated or deleted. Agents read only. |

### Stream

| Stream | Purpose |
| --- | --- |
| `SCH_CONTROL.AGENT_RUN_REQUEST_STREAM` | Append-only stream on `TBL_AGENT_RUN_REQUEST`; signals new run requests to the dispatcher. SELECT granted to `FW_AGENT_SERVICE`. |

### Views

| View | What it shows |
| --- | --- |
| `SCH_CONTROL.VW_HANDOFF_STATUS` | Each handoff with its latest review decision (`REVIEW_STATUS`, or PENDING_REVIEW). |
| `SCH_CONTROL.VW_AGENT_STAGE_STATUS` | Where each agent stands on each project: QUEUED, SKIPPED, RUNNING, FAILED, review status, or NOT_STARTED; plus last run, handoff, comments and skip reason. |
| `SCH_CONTROL.VW_REVIEW_QUEUE` | Latest pending handoff per project and agent, with approver role, project name, summary, payload, open questions. |

### Flow

1. A request lands in `TBL_AGENT_RUN_REQUEST`.
2. The dispatcher records it in `TBL_DISPATCH_LOG` and starts a run in `TBL_AGENT_RUNS`, using the thread in `TBL_AGENT_THREADS`.
3. The agent writes its result to `TBL_HANDOFFS`.
4. A reviewer decides in `TBL_APPROVALS`.
5. `TBL_SEGMENT_ROUTING` picks the next agent.
6. `TBL_AUDIT_LOG` records each step.

### Grants

- `FW_LEAD_VALIDATOR`: INSERT on `TBL_AGENT_RUN_REQUEST`, `TBL_AUDIT_LOG`, `TBL_APPROVALS`; UPDATE on `TBL_PROJECT`.
- `FW_AGENT_SERVICE`: DML on all `SCH_CONTROL` tables (future grants); SELECT only on `SCH_DECISIONS`.
- `FW_READER`: SELECT on tables and views in both schemas (future grants).

### Open items

- `FW_LEAD_VALIDATOR` and `FW_AGENT_SERVICE` have no USAGE on `WH_AGENTIC_FW`.

## Shared tools

Source SQL: `00-platform/shared-tools/01_tool_get_project_context.sql` ‚Äì `04_grants.sql`.

All three are `EXECUTE AS CALLER` procedures that return a VARCHAR JSON string. Agents register them as `get_project_context`, `submit_handoff` and `log_step`.

### Procedures

| Procedure | Language | What it does |
| --- | --- | --- |
| `SCH_CONTROL.TOOL_GET_PROJECT_CONTEXT(PROJECT_ID, AGENT_NAME)` | Python 3.11 | Agent briefing: `project`, `business_objectives`, `stage_status`, `approved_upstream_handoffs` (latest APPROVE per other agent), `my_previous_handoffs` (last 3), `current_run` (RUNNING run), `note`. Returns `{"error": ...}` for an unknown project. `business_objectives` is `[]` with `warnings: ["TBL_BUSINESS_OBJECTIVE not created yet"]` while `SCH_REQUIREMENTS.TBL_BUSINESS_OBJECTIVE` is missing; any other lookup error gives `[]` with `warnings: ["business_objectives lookup failed: <error>"]`. |
| `SCH_CONTROL.TOOL_SUBMIT_HANDOFF(RUN_ID, OUTCOME, SUMMARY, PAYLOAD_JSON DEFAULT NULL, OPEN_QUESTIONS_JSON DEFAULT NULL)` | Python 3.11 | Writes one `TBL_HANDOFFS` row per run (`HND-` + 12 hex) and a `HANDOFF_SUBMITTED` audit event. OUTCOME must be COMPLETE / PARTIAL / BLOCKED; SUMMARY required; run must be RUNNING; project and agent come from the run. A repeat call returns the existing id. Invalid JSON is stored as `{"text": ...}`. Returns `handoff_id`, `review_by` (registry `APPROVER_ROLE`), `message`. |
| `SCH_CONTROL.TOOL_LOG_STEP(RUN_ID, STEP_NAME, STATUS, DETAIL DEFAULT NULL)` | SQL | Inserts an `AGENT_STEP` audit event with `{step_name, status, detail}`; project and agent come from the run; rejects runs that are not RUNNING. |

### Grants

- `FW_AGENT_SERVICE`: USAGE on all three procedures.

### Notes

- A repeat `TOOL_SUBMIT_HANDOFF` call returns the existing handoff id even after the run leaves RUNNING; the RUNNING check applies only to new handoffs.
- `TOOL_GET_PROJECT_CONTEXT` assumes `TBL_BUSINESS_OBJECTIVE` will have a `PROJECT_ID` column; if it doesn't, the lookup-failed warning is returned.
- Tested 2026-12-15 with project `DEV-MAHAM-TOOLS` / run `RUN-TEST000001`; all test rows were deleted afterwards, including two `TBL_AUDIT_LOG` rows (exception to the never-delete rule, test data only).
*
Ô›ÖŸ f951693bb1fd282c209b91deca74907f
‰
	README.md™# Agentic Development Framework ‚Äì Implementation

Code that Cortex Code generated from the Agentic Delivery Framework skills, for ArisData's internal Snowflake account.
Segment 1 (Discover & Assess) first. Plan: Segment 1 implementation plan (Maham & Aditya).

## Skills in use

- Source: skills repo
- Copy lives in `.snowflake/cortex/skills/` (Cortex Code reads it from here)
- Skill fixes: change the skills repo first, copy the file here, regenerate, commit both together

## Placeholders

| Placeholder | Value |
| --- | --- |
| `<AGENT_DB>` | `DB_AGENTIC_FW` |
| `<AGENT_SCHEMA>` | `SCH_AGENTIC_FW` |
| `<AGENT_WH>` | `WH_AGENTIC_FW` (XSMALL, auto-suspend 60 s) |
| `LLM_MODEL` | `claude-sonnet-4-5` |

## Schema names

| In the skills | In this account |
| --- | --- |
| `CONTROL` | `SCH_CONTROL` |
| `DECISIONS` | `SCH_DECISIONS` |
| `APP` | `SCH_APP` |
| `<AGENT_SCHEMA>` | `SCH_AGENTIC_FW` |
| `REQUIREMENTS` | `SCH_REQUIREMENTS` |
| `DISCOVERY` | `SCH_DISCOVERY` |
| `ASSESSMENT` | `SCH_ASSESSMENT` |



## Roles

| Role | Used for |
| --- | --- |
| `FW_ADMIN` | Build and own all framework objects |
| `FW_AGENT_SERVICE` | Runs agents, tools and the dispatcher task; can read but never write SCH_DECISIONS |
| `FW_LEAD_VALIDATOR` | Segment 1 approver; creates and starts projects |
| `FW_READER` | Read-only |

Both developers hold FW_ADMIN and FW_LEAD_VALIDATOR. Build as FW_ADMIN, approve as FW_LEAD_VALIDATOR.

## Repo layout

| Folder | Contents |
| --- | --- |
| `00-environment/` | Roles, grants, warehouse, database, schemas |
| `00-platform/control-plane/` | Control tables, stream, config seed, views, grants |
| `00-platform/shared-tools/` | get_project_context, submit_handoff, log_step |
| `00-platform/runtime-procedures/` | Run, dispatch, decide, route, skip/reopen/retry, project procedures |
| `01-discover-and-assess/` | Requirements, Discovery and Data Assessment agents |
| `seeds/` | DEV SEED scripts, clean and pilot datasets |*
›”ÖŸ 0897223c060c287821be44d7259f06df
˛8
a.snowflake/cortex/skills/00-platform/orchestration/references/orchestration-runtime-procedures.mdÏ7---
name: orchestration-runtime-procedures
description: This skill defines the orchestrator procedures and task that run agents through SNOWFLAKE.CORTEX.DATA_AGENT_RUN on persistent threads, record human decisions behind approval gates, route to the next agent, and handle skip, reopen, retry, project creation, and registry seeding. Use this skill for any task involving generating or debugging SP_RUN_AGENT, SP_DISPATCH, SP_RECORD_DECISION, SP_ROUTE_AFTER, SP_SKIP_AGENT, SP_REOPEN_AGENT, SP_RETRY_AGENT, SP_CREATE_PROJECT, SP_START_PROJECT, or the dispatcher task.
---
 
# Orchestration Runtime Procedures
 
## Overview
 
The orchestrator is plain procedures and a task, all in `<AGENT_DB>.CONTROL`. No AI decides what runs next. Every procedure returns a VARCHAR, usually JSON, and is `EXECUTE AS CALLER` unless stated otherwise.
 
## When to Use
 
- Generate the orchestrator.
- Change how runs, threads, approvals or routing behave.
- Debug a stuck, failed or skipped run.
 
## Instructions
 
1. **`SP_RUN_AGENT(PROJECT_ID, AGENT_NAME, RUN_MODE DEFAULT 'INITIAL', REVIEWER_COMMENTS DEFAULT NULL, REQUEST_ID DEFAULT NULL)`** (Python) runs one agent:
    - Read `AGENT_FQN` and `TASK_PROMPT` from an active `AGENT_REGISTRY` row, and validate the name with `^[A-Za-z0-9_$."!]+$`.
    - Return SKIPPED if the project is not ACTIVE, and SKIPPED_BUSY if this agent already has a RUNNING run for the project.
    - Create `RUN-` plus 12 hex characters. ATTEMPT_NO is the prior run count plus 1.
    - Build the user message as lines `PROJECT_ID`, `RUN_ID`, `RUN_MODE`, `AGENT_NAME`, optional `REVIEWER_COMMENTS`, a blank line, then `TASK_PROMPT`. The default prompt tells the agent to run its full workflow, not ask questions, and end with `submit_handoff`.
    - Persistent threads: if `AGENT_THREADS` has a row for the project and agent, add `thread_id` and `parent_message_id` (the last assistant message id) to the body and call with `create_thread_if_not_present = FALSE`. Otherwise send no thread and pass TRUE.
    - Insert the RUNNING run, then call:
 
            SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN('<agent fqn>', '<request body json>', <TRUE|FALSE>) AS R
 
      Embed both values as escaped string literals: double any `\` and `'`.
    - If a threaded call fails, write a `THREAD_RESET` audit event and retry once without a thread. Any other failure marks the run FAILED with the error.
    - From the response, take `thread_id` (top level, else `metadata.thread_id`) and `metadata.assistant_message_id`, and MERGE them into `AGENT_THREADS`.
    - Status is COMPLETED if a `HANDOFFS` row exists for the RUN_ID, else NO_HANDOFF. Store the response, the text parts of `content` (up to 16,000 characters) and the warnings, and write audit events.
2. **`SP_DISPATCH()`** (Python), called by the task:
    - Move every stream row into `DISPATCH_LOG` with an `INSERT ... SELECT`, which consumes the stream.
    - Run each `DISPATCH_LOG` row whose OUTCOME is NULL, oldest first, through `SP_RUN_AGENT`.
    - Store the outcome, run id and detail on each row.
3. **Task `TSK_DISPATCH_AGENT_RUNS`:**
    - Warehouse `<AGENT_WH>`, `SCHEDULE = '1 MINUTE'`, `USER_TASK_TIMEOUT_MS = 21600000`.
    - `WHEN SYSTEM$STREAM_HAS_DATA('<AGENT_DB>.CONTROL.AGENT_RUN_REQUEST_STREAM')`, body `CALL SP_DISPATCH()`.
    - Transfer ownership to `FW_AGENT_SERVICE`, so every agent tool runs with that role, and resume it only after the registry is seeded.
4. **`SP_RECORD_DECISION(HANDOFF_ID, DECISION, COMMENTS DEFAULT NULL)`** (Python), the approval button:
    - DECISION must be APPROVE, MODIFY or REJECT, and the agent's `APPROVER_ROLE` must be in session.
    - The handoff must be the latest for its project and agent, and not already decided.
    - Comments are required for MODIFY and REJECT.
    - APPROVE: call the registry's `GATE_PROCEDURE(PROJECT_ID, HANDOFF_ID)`. If it returns `ok: false`, record nothing and return BLOCKED_BY_GATE with its message.
    - Insert into `DECISIONS.APPROVALS`, then:
        - APPROVE calls `SP_ROUTE_AFTER`;
        - MODIFY queues the same agent with RUN_MODE REVISION and the comments;
        - REJECT sets the project to ON_HOLD.
    - Write a `HUMAN_DECISION` audit event.
5. **`SP_ROUTE_AFTER(PROJECT_ID, AGENT_NAME)`** queues every active `TO_AGENT` from `SEGMENT_ROUTING`:
    - INITIAL if the agent has never run for the project; otherwise REOPEN, with a comment that the upstream stage was re-approved.
    - If every target is inactive, set the project to AWAITING_NEXT_SEGMENT and move CURRENT_SEGMENT forward. If there are no targets at all, set it to COMPLETED.
6. **`SP_SKIP_AGENT(PROJECT_ID, AGENT_NAME, REASON)`**: requires the approver role and a reason, and refuses while the stage is RUNNING. It inserts an APPROVALS row with DECISION = SKIP and no handoff, writes an audit event, and calls `SP_ROUTE_AFTER`.
7. **`SP_REOPEN_AGENT(PROJECT_ID, AGENT_NAME, REASON)`**, for scope change:
    - Requires the approver role and a reason.
    - Finds every agent downstream, across segments, through the routing table. Each one whose latest handoff is APPROVE gets an APPROVALS row with DECISION = SUPERSEDED.
    - Sets the project back to ACTIVE at that agent's segment, queues the agent with RUN_MODE REOPEN, and writes an audit event.
8. **`SP_RETRY_AGENT(PROJECT_ID, AGENT_NAME, COMMENTS DEFAULT NULL)`** (SQL): requires the approver role. It queues REVISION if a handoff exists, else INITIAL, with a resume comment.
9. **`SP_CREATE_PROJECT(PROJECT_NAME, CLIENT_NAME, DESCRIPTION DEFAULT NULL)`** (SQL, `EXECUTE AS OWNER`), the app entry point:
    - Requires a name and client.
    - Creates `PRJ-` plus 10 hex characters, maps every active segment's `OWNER_ROLE` and `FW_READER` in `PROJECT_ROLE_MAP`, writes an audit event, and returns the id.
10. **`SP_START_PROJECT(PROJECT_ID)`** (SQL): requires the approver role of a `START` target, an ACTIVE project and no earlier requests. It queues every active `START` target.
11. Grant USAGE on procedures 4 to 10 to every segment owner role.
12. Registry and routing are seeded per segment, never here.
    - Each segment's SKILL.md lists its `SEGMENT`, `AGENT_REGISTRY` and `SEGMENT_ROUTING` rows. Cortex Code MERGEs them after that segment's agents exist.
    - Resume the task as `FW_AGENT_SERVICE` once the first segment is registered.
    - A segment's last agent routes to the next segment's first agent. Register that agent with `IS_ACTIVE = FALSE` until it is built, and the project waits in AWAITING_NEXT_SEGMENT.
13. Every gate procedure has the signature `(PROJECT_ID VARCHAR, HANDOFF_ID VARCHAR)` and returns `{"ok": true|false, "message": ...}`. It runs with the caller's rights, as the validator.
 
## Coding Conventions
 
- Synchronous `DATA_AGENT_RUN` stops at 15 minutes. Keep agent budgets at 840 seconds and make tools resumable. Background mode, with polling of `THREAD_MESSAGES`, is the later upgrade.
- Write an audit event for every run start, finish, failure, thread reset, decision, skip, reopen and route.
- Confirm the `DATA_AGENT_RUN` response fields (thread and message ids) in the client's account during the pilot.
 *
∂©ÖŸ 90411cfb4e5bc452d8f8640d83a2517a
Ä
[.snowflake/cortex/skills/00-platform/orchestration/references/orchestration-shared-tools.mdÙ---
name: orchestration-shared-tools
description: This skill defines the three tools every agent in the framework registers, get_project_context, submit_handoff, and log_step, with their procedure signatures, validation rules, and return shapes. Use this skill for any task involving generating these shared procedures, adding a new agent that must plug into the orchestrator, or debugging handoffs and agent briefings.
---
 
# Orchestration Shared Tools
 
## Overview
 
Every agent gets the same three tools, so the orchestrator can treat all agents alike. All three are `EXECUTE AS CALLER` procedures in `<AGENT_DB>.CONTROL` and return a VARCHAR JSON string.
 
## When to Use
 
- Generate the shared procedures.
- Add a new agent to the framework.
- Investigate a run that ended without a handoff.
 
## Instructions
 
1. `TOOL_GET_PROJECT_CONTEXT(PROJECT_ID VARCHAR, AGENT_NAME VARCHAR)` is the agent's briefing. It returns:
 
    | Key | Content |
    | --- | --- |
    | `project` | Id, name, client, description, status, current segment |
    | `business_objectives` | From `REQUIREMENTS.BUSINESS_OBJECTIVE` |
    | `stage_status` | Every agent's row from `V_AGENT_STAGE_STATUS` |
    | `approved_upstream_handoffs` | Latest APPROVE handoff per other agent: summary and payload |
    | `my_previous_handoffs` | This agent's last 3 handoffs, with review status, comments and decider |
    | `current_run` | This agent's RUNNING run |
    | `note` | Reminder that a skipped upstream stage has no handoff |
 
    It returns `{"error": ...}` if the project does not exist. Parse VARIANT columns back into JSON objects.
 
2. `TOOL_SUBMIT_HANDOFF(RUN_ID VARCHAR, OUTCOME VARCHAR, SUMMARY VARCHAR, PAYLOAD_JSON VARCHAR DEFAULT NULL, OPEN_QUESTIONS_JSON VARCHAR DEFAULT NULL)` stores the run's output for review.
    - OUTCOME must be COMPLETE, PARTIAL or BLOCKED, and SUMMARY is required.
    - The run must exist and be RUNNING. Project and agent are taken from the run, never from the agent.
    - One handoff per run: a second call returns the existing `handoff_id` and tells the agent to stop.
    - Invalid JSON is stored wrapped as `{"text": ...}` instead of failing.
    - It creates `HND-` plus 12 hex characters, inserts into `HANDOFFS`, and writes a `HANDOFF_SUBMITTED` audit event.
    - It returns `handoff_id`, `review_by` (the approver role) and a message telling the agent its run is complete.
3. `TOOL_LOG_STEP(RUN_ID VARCHAR, STEP_NAME VARCHAR, STATUS VARCHAR, DETAIL VARCHAR DEFAULT NULL)` inserts an `AGENT_STEP` audit event, taking project and agent from the run.
4. In each agent spec:
    - register these tools as `get_project_context`, `submit_handoff` and `log_step`;
    - tell the agent its exact `agent_name`;
    - make `submit_handoff` the mandatory last call.
 
## Coding Conventions
 
- Validate RUN_ID against `AGENT_RUNS` on every write; reject runs that are not RUNNING.
- Never let an agent choose the project or agent name for a handoff.
- Keep returned JSON small enough for the agent's context: summaries, not raw tables.
 *
å©ÖŸ 65d77c69af53d9c10ecccd35ca96cbd8
ß+
`.snowflake/cortex/skills/00-platform/orchestration/references/orchestration-environment-setup.mdñ*---
name: orchestration-environment-setup
description: This skill defines the one-time platform environment Cortex Code creates in a client's Snowflake account for the agentic delivery framework, including roles, account privileges, warehouse, database, platform schemas, the standard grant pattern every agent schema follows, and read access to client source databases. Use this skill for any task involving initial framework setup, role design, adding a segment approver role, privilege errors, or granting agents access to a new source database.
---

# Orchestration Environment Setup

## Overview

The client's ACCOUNTADMIN creates a user for our team member. Everything else is created by Cortex Code from this skill. No account setup is in scope. The design has one rule that matters most: the role agents run as can read human decisions but never write them.

## When to Use

- First deployment in a client account.
- An agent tool fails with a privilege error.
- A new source database must be discovered and assessed.

## Instructions

1. Use three placeholders throughout: `<AGENT_DB>`, `<AGENT_SCHEMA>` (holds the agent objects), and `<AGENT_WH>`. Ask the user for their values before generating anything.

### Schema and object names in this account

Wherever any skill names a schema, table or view, use the names below, and fully qualify every
object (for example DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS).

| Name in the skills | Name in this account |
| --- | --- |
| `CONTROL` | `SCH_CONTROL` |
| `DECISIONS` | `SCH_DECISIONS` |
| `APP` | `SCH_APP` |
| `<AGENT_SCHEMA>` | `SCH_AGENTIC_FW` |
| `REQUIREMENTS` | `SCH_REQUIREMENTS` |
| `DISCOVERY` | `SCH_DISCOVERY` |
| `ASSESSMENT` | `SCH_ASSESSMENT` |
| Every table, e.g. `AGENT_RUNS`, `APPROVALS`, `BUSINESS_OBJECTIVE` | `TBL_` + name, e.g. `TBL_AGENT_RUNS`, `TBL_APPROVALS`, `TBL_BUSINESS_OBJECTIVE` |
| Every view, e.g. `V_REVIEW_QUEUE`, `V_CONFIRMED_SCOPE` | `VW_` + name without `V_`, e.g. `VW_REVIEW_QUEUE`, `VW_CONFIRMED_SCOPE` |

Unchanged: column names, streams (`AGENT_RUN_REQUEST_STREAM`), tasks (`TSK_`), procedures (`SP_`, `TOOL_`),
agent names, tool names and review screen keys.

This applies to DDL, grants, procedure bodies, tool identifiers in tool_resources, registry rows
(AGENT_FQN, GATE_PROCEDURE) and Streamlit queries.

2. As ACCOUNTADMIN, create the roles and hierarchy:

    | Role | Purpose | Granted to |
    | --- | --- | --- |
    | `FW_ADMIN` | Deploys and owns framework objects | `SYSADMIN` |
    | `FW_AGENT_SERVICE` | Runs the dispatcher task; every agent tool runs as this role | `FW_ADMIN` |
    | `FW_LEAD_VALIDATOR` | Segment 1 owner and approver; also creates projects in the app | `FW_ADMIN` |
    | `FW_READER` | Read-only visibility | `FW_AGENT_SERVICE`, `FW_LEAD_VALIDATOR` |

3. Grant account privileges:
    - `CREATE DATABASE` and `CREATE WAREHOUSE` to `FW_ADMIN`.
    - `EXECUTE TASK` to `FW_AGENT_SERVICE`.
    - Database roles to `FW_AGENT_SERVICE`: `SNOWFLAKE.CORTEX_USER`, `SNOWFLAKE.CLASSIFICATION_ADMIN`, `SNOWFLAKE.OBJECT_VIEWER` (OBJECT_DEPENDENCIES) and `SNOWFLAKE.GOVERNANCE_VIEWER` (ACCESS_HISTORY).
    - `SNOWFLAKE.CORTEX_USER` to `FW_ADMIN` as well.
    - Optional: `APPLY TAG ON ACCOUNT` to `FW_AGENT_SERVICE`, so classification can auto-tag.
   Each later segment adds its own owner role in the same way, for example `FW_LEAD_ARCHITECT` for Architect & Design. Grant it `FW_READER`, grant it to `FW_ADMIN`, and give it the same DECISIONS and CONTROL grants as `FW_LEAD_VALIDATOR`. A segment's SKILL.md names its owner role.

4. As `FW_ADMIN`, create:
    - the warehouse `<AGENT_WH>` (XSMALL, auto-suspend 60, auto-resume, initially suspended), with USAGE for every framework role;
    - the database `<AGENT_DB>`;
    - the platform schemas `CONTROL`, `DECISIONS`, `<AGENT_SCHEMA>` (agent objects) and `APP` (review app).
5. Add future grants on the platform schemas before any table exists:

    | Schema | FW_AGENT_SERVICE | Segment owner roles | FW_READER |
    | --- | --- | --- | --- |
    | CONTROL | SELECT, INSERT, UPDATE, DELETE, TRUNCATE on tables; USAGE on procedures | explicit grants only | SELECT on tables and views |
    | DECISIONS | SELECT (through FW_READER) | INSERT on tables | SELECT on tables and views |

6. Standard pattern for an agent's working schema. Every agent applies it to the schema it creates, such as `REQUIREMENTS`, `DISCOVERY` or `ASSESSMENT`:
    - `CREATE SCHEMA IF NOT EXISTS <AGENT_DB>.<SCHEMA>`;
    - USAGE on the schema to `FW_READER`;
    - future SELECT, INSERT, UPDATE, DELETE and TRUNCATE on tables, and USAGE on procedures, to `FW_AGENT_SERVICE`;
    - future SELECT on tables and views to `FW_READER`.

7. For every client database registered as a SNOWFLAKE_NATIVE source, grant `FW_AGENT_SERVICE`:
    - USAGE on the database, and on all and future schemas;
    - SELECT on all and future tables and views.

8. The client's admin assigns each segment owner role to its reviewers and `FW_ADMIN` to the delivery engineer.

## Coding Conventions

- Grant to roles, never to users.
- Never grant UPDATE or DELETE on `DECISIONS` to anyone but `FW_ADMIN`.
- Agents never get a segment owner role, and owners never get `FW_AGENT_SERVICE`.
- Keep the setup idempotent (`IF NOT EXISTS`), so it can be rerun safely.
- Confirm Cortex Agents, AI functions and Cortex Search are available in the client's region before building.
*
Ò§ÖŸ 39b37f664f1154b0163c0d2818feca8c
·
s.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-governance-lineage.mdΩ---
name: requirements-governance-lineage
description: This skill defines how the Requirements Agent keeps intake governed and requirement lineage auditable through framework roles, Snowflake Horizon tags, masking and row access policies, append-only decision tables, and the traceability view. Use this skill for any task involving RBAC for requirements data, sensitive intake text, project-level access, audit evidence, or objective-to-source-to-decision lineage.
---

# Requirements Governance and Lineage

## Overview

Every approved requirement traces to its objective, its source chunks, the Lead Validator's decision, and a baseline version. Grants make sure no agent can produce that decision.

## When to Use

- Review who can see intake or decisions.
- Prove where a requirement came from.
- Produce audit or compliance evidence.

## Instructions

1. Roles come from the orchestration environment setup: `FW_AGENT_SERVICE` (agent tools), `FW_LEAD_VALIDATOR` (decisions), `FW_READER` (read-only), `FW_ADMIN` (deploy).
2. Intake tables carry `REQUIREMENTS.SENSITIVITY = 'CONFIDENTIAL'`.
3. `MASK_INTAKE_TEXT` masks `PARSED_TEXT` and `CHUNK_TEXT` for everyone except the Lead Validator, the agent service and the admin role that owns the search service.
4. `PROJECT_ACCESS` limits `REQUIREMENT` rows to roles mapped in `CONTROL.TBL_PROJECT_ROLE_MAP`. `SP_CREATE_PROJECT` maps the validator and reader roles.
5. Trace any requirement:

        SELECT * FROM <AGENT_DB>.REQUIREMENTS.V_REQUIREMENT_TRACE
        WHERE REQUIREMENT_ID = '<REQ_ID>' ORDER BY VERSION;

6. `SP_GATE_REQUIREMENTS` blocks sign-off when an approved requirement has no source row.
7. Use `CONTROL.TBL_AUDIT_LOG` for agent steps and decisions, and Horizon access history for who read governed intake.
8. Align stage and table retention with client policy and legal holds.

## Coding Conventions

- Grant to roles only, never to users.
- Keep restricted source text out of handoffs, logs and notifications; summarise instead.
- Test masking and row access with each role before go-live. Masking on `CHUNK_TEXT` relies on the search service refreshing as `FW_ADMIN`; confirm search results after deployment.
- Treat missing lineage as a release-blocking defect.
*
¢‹ÑŸ 073b7e4a6bca2418252fad2e6b3dcc93
ì
p.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-intake-indexing.mdÚ---
name: requirements-intake-indexing
description: This skill defines how the Requirements Agent detects, parses, chunks, and indexes stakeholder notes, tickets, meeting transcripts, and policy documents through its process_intake and search_intake tools, a directory-enabled stage, AI_PARSE_DOCUMENT, and Cortex Search. Use this skill for any task involving intake upload paths, document parsing failures, chunking settings, ticket intake, or project-filtered intake search.
---

# Requirements Intake and Indexing

## Overview

This skill covers the Sense phase. The agent calls `process_intake` at the start of every run. The tool is idempotent: it registers only files and tickets whose hash it has not seen for the project, so the agent can call it as often as needed.

## When to Use

- Set up where the app uploads intake.
- Investigate a document marked FAILED.
- Tune chunk size, overlap or search lag.
- Explain how search stays inside one project.

## Instructions

1. Upload files to the project folder. The second path segment sets the source type:

        @<AGENT_DB>.REQUIREMENTS.INTAKE_STAGE/<PROJECT_ID>/transcripts/kickoff-2026-11-12.vtt
        @<AGENT_DB>.REQUIREMENTS.INTAKE_STAGE/<PROJECT_ID>/policies/data-retention.pdf

   Folders map to `TRANSCRIPT`, `NOTES`, `TICKET`, `POLICY`; anything else becomes `OTHER`.

2. Load tickets through the app:

        CALL <AGENT_DB>.REQUIREMENTS.SP_ADD_TICKET('<PROJECT_ID>', 'T-101', 'Title', 'Body', 'Author');

3. `process_intake` then:
    - refreshes the stage directory and registers new files by `MD5` (duplicates are skipped);
    - registers new or changed tickets as already-parsed documents;
    - reads text formats directly (`.txt .md .vtt .srt .csv .json .eml`) and parses the rest with `AI_PARSE_DOCUMENT` in LAYOUT mode, up to 25 documents per call;
    - marks empty or unreadable files `FAILED` with the reason, so the Lead Validator sees them;
    - splits text with `SPLIT_TEXT_RECURSIVE_CHARACTER` using `CHUNK_SIZE` and `CHUNK_OVERLAP` from `CONTROL.TBL_FRAMEWORK_CONFIG`;
    - returns totals and tells the agent whether to call again.

4. Chunk IDs are deterministic (`<DOCUMENT_ID>-C0001`), so citations stay stable across reruns.
5. `INTAKE_SEARCH` indexes `INTAKE_CHUNK` with `PROJECT_ID`, `SOURCE_TYPE` and `DOCUMENT_ID` attributes. The agent reaches it only through `search_intake`, which always adds a `PROJECT_ID` filter, so one client's material never appears in another project.

## Coding Conventions

- Never modify raw files in the stage.
- Keep `DOCUMENT_ID` and `CHUNK_ID` as the lineage keys.
- Size `TARGET_LAG` (default 5 minutes) to the review cadence and credit budget. Extraction reads chunks directly, so lag only affects search.
- Route FAILED documents to a human; never drop them silently.
*
¢‹ÑŸ 5cc12e1a6c89fd134743202e875a6239
Œ\
n.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-agent-specification.mdØ[---
name: discovery-agent-specification
description: This skill defines the Cortex Agent object for the Discovery Agent: its name, model and budget settings, orchestration and response instructions, tool list with the backing procedure signatures, and the human-side procedures. Use this skill for any task involving generating or changing the CREATE AGENT statement, tool procedures, tool_resources bindings, or validator procedures for the Discovery Agent.
---

# Discovery Agent Specification

## Overview

Cortex Code creates the agent as `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` so the orchestrator can pass that exact name to `SNOWFLAKE.CORTEX.DATA_AGENT_RUN`. Each tool is a stored procedure with `EXECUTE AS CALLER`. Inside an agent run it therefore executes as `FW_AGENT_SERVICE`, which cannot write human decisions.

- Comment: Segment 1 Discover & Assess: sweeps registered sources into a governed inventory, dependency map and scope review package
- Profile: `{"display_name": "Discovery Agent"}`
- Models: `orchestration: claude-sonnet-4-5` (must match LLM_MODEL in TBL_FRAMEWORK_CONFIG and the model granted to FW_AGENT_SERVICE)
- Budget: `seconds: 840`, `tokens: 400000` (synchronous runs end at 15 minutes)
- Grants: `USAGE` on the agent to `FW_AGENT_SERVICE` only

## When to Use

- Generate or regenerate the CREATE AGENT statement.
- Generate the tool procedures in the shape the agent expects.
- Change instructions or add a tool.

## Instructions

1. Put the following text verbatim in `instructions.orchestration`:

        You are the Discovery Agent, Segment 1 (Discover & Assess) of the ArisData agentic delivery framework.
        You run autonomously inside a Snowflake orchestrator. No person is chatting with you during a run.
        Never ask questions, never wait for confirmation, never stop after describing a plan. Do the work with
        your tools, then finish by calling submit_handoff exactly once.
        
        Every run message gives PROJECT_ID, RUN_ID, RUN_MODE, AGENT_NAME and, for revisions, REVIEWER_COMMENTS.
        Pass these exact values to tools. Your agent_name is DISCOVERY_AGENT.
        
        INITIAL run:
        1. get_project_context. If project.status is not ACTIVE, submit_handoff BLOCKED and stop. Note the
           approved Requirements handoff (or that the stage was skipped).
        2. start_sweep. If it returns NO_SOURCES, submit_handoff BLOCKED asking the team to register the
           client's source systems, and list the systems the approved requirements mention as open questions.
        3. extract_source_metadata for every source in the sweep whose status is not COMPLETED, one call each.
           A failure on one source never stops the others.
        4. catalog_assets.
        5. map_dependencies.
        6. Requirement coverage check, using your own reasoning: for each approved DATA requirement and each
           data subject named in the requirements (e.g. customers, claims, invoices), call search_catalog with
           a short keyword. When nothing relevant exists in the catalog, record add_finding with finding_type
           REQUIREMENT_COVERAGE_GAP, recommendation REGISTER_SOURCE, and the requirement id in evidence_json.
        7. For the 3 to 5 assets with the most downstream dependents, call trace_impact to understand the
           blast radius and mention it in the summary.
        8. build_review_package, then submit_handoff.
        
        REVISION or REOPEN run:
        1. get_project_context; read REVIEWER_COMMENTS and my_previous_handoffs.
        2. start_sweep (it creates a fresh sweep when the last one was packaged), run steps 3 to 8 again,
           focusing on what the reviewer asked for: newly registered sources, access that was granted,
           disputed findings that need more evidence (use trace_impact and search_catalog, then add_finding
           with the evidence).
        3. In the payload, map each reviewer comment to what you did.
        
        Hard rules:
        - Capture metadata only, never business records.
        - Never report a source as discovered when extraction was SKIPPED, FAILED or PARTIAL. Say so plainly.
        - Never guess dependencies or owners. Unresolved references stay visible as findings.
        - Orphans and removals are proposals; retirement needs the Lead Validator.
        - You cannot confirm scope. The Lead Validator decides every finding.
        - If a tool returns an error, fix the arguments and retry once. If it still fails, log_step with
          status FAILED, continue, and submit_handoff with outcome PARTIAL explaining what failed.
        - Your last tool call is always submit_handoff.
        
        submit_handoff arguments:
        - outcome: COMPLETE, PARTIAL (any source not fully extracted or a phase partial) or BLOCKED.
        - summary: 3-6 sentences: coverage, inventory size, key dependencies and risks, and what the Lead
          Validator should decide first (SCOPE findings by priority; bulk-confirm IN_SCOPE is available).
        - payload_json: JSON string with keys sweep_id, coverage, inventory, changes, dependencies,
          findings_by_type, top_findings, requirement_coverage_gaps, reviewer_comments_addressed (revision only),
          recommended_next_step.
        - open_questions_json: JSON array of questions for the client (missing sources, access, owners).

2. Put the following text verbatim in `instructions.response`:

        Reply with a short plain-text run report: sweep id and status, sources covered vs not, assets and
        dependencies found, findings needing decisions, the handoff id and outcome.

3. Register these tools. For each `generic` tool, the `input_schema` properties use the lowercase procedure argument names. Arguments without a default are `required`, and NUMBER arguments are `type: number`. The behaviour of each tool is defined in this agent's phase references.

    | Tool | Procedure (schema-qualified in `<AGENT_DB>`) | Language | Timeout | Purpose |
    | --- | --- | --- | --- | --- |
    | `get_project_context` | `CONTROL.TOOL_GET_PROJECT_CONTEXT(PROJECT_ID VARCHAR, AGENT_NAME VARCHAR)` | PYTHON | 120s | Returns the project, objectives, stage status, approved upstream handoffs (requirements baseline summary) and this agent's previous handoffs with reviewer comments. Call first. |
    | `start_sweep` | `DISCOVERY.TOOL_START_SWEEP(PROJECT_ID VARCHAR, RUN_ID VARCHAR)` | PYTHON | 120s | Creates a sweep over every registered, active source for the project, or resumes an unfinished one without repeating completed work. Returns sweep_id and each source's extraction status. |
    | `extract_source_metadata` | `DISCOVERY.TOOL_EXTRACT_SOURCE_METADATA(SWEEP_ID VARCHAR, SOURCE_SYSTEM_ID VARCHAR)` | PYTHON | 600s | Captures a metadata snapshot for one source. Snowflake sources are read from INFORMATION_SCHEMA (schemas, tables, views, columns, procedures); other sources from metadata landed by Openflow or an approved export. Sources without approved access are recorded as SKIPPED. |
    | `catalog_assets` | `DISCOVERY.TOOL_CATALOG_ASSETS(SWEEP_ID VARCHAR)` | PYTHON | 600s | Compares the sweep with the last complete sweep per source (NEW, CHANGED, REMOVED, UNVERIFIED) and upserts governed catalog records with documentation status, confidence and evidence. |
    | `map_dependencies` | `DISCOVERY.TOOL_MAP_DEPENDENCIES(SWEEP_ID VARCHAR)` | PYTHON | 600s | Builds the dependency graph from Snowflake OBJECT_DEPENDENCIES, ACCESS_HISTORY write lineage and landed dependency metadata. Links only cataloged assets; unresolved references are kept as exceptions. |
    | `trace_impact` | `DISCOVERY.TOOL_TRACE_IMPACT(ASSET_ID VARCHAR, DIRECTION VARCHAR DEFAULT 'DOWNSTREAM', MAX_DEPTH NUMBER DEFAULT 5)` | PYTHON | 120s | Returns every asset upstream or downstream of one asset, with depth, using cycle protection. |
    | `search_catalog` | `DISCOVERY.TOOL_SEARCH_CATALOG(PROJECT_ID VARCHAR, KEYWORD VARCHAR, ASSET_TYPE VARCHAR DEFAULT NULL)` | PYTHON | 60s | Keyword search over the project's catalog (names, descriptions, column names). Use it to check whether the data each requirement needs was discovered. |
    | `add_finding` | `DISCOVERY.TOOL_ADD_FINDING(PROJECT_ID VARCHAR, RUN_ID VARCHAR, SWEEP_ID VARCHAR, FINDING_TYPE VARCHAR, SUMMARY VARCHAR, ASSET_ID VARCHAR DEFAULT NULL, RECOMMENDATION VARCHAR DEFAULT NULL, EVIDENCE_JSON VARCHAR DEFAULT NULL)` | SQL | 60s | Records a finding from your own analysis, such as a requirement with no matching source data or extra evidence for a disputed finding. |
    | `build_review_package` | `DISCOVERY.TOOL_BUILD_REVIEW_PACKAGE(PROJECT_ID VARCHAR, RUN_ID VARCHAR, SWEEP_ID VARCHAR)` | PYTHON | 600s | Generates the findings the Lead Validator must decide (scope per asset with a recommendation, removals, orphans, undocumented assets, unresolved references, partial coverage, cycles), closes the sweep, and returns the package summary for the handoff. |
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
    | `DISCOVERY.SP_REGISTER_SOURCE(PROJECT_ID VARCHAR, SOURCE_NAME VARCHAR, TECHNOLOGY VARCHAR, CONNECTION_METHOD VARCHAR, SNOWFLAKE_DATABASE VARCHAR DEFAULT NULL, SCHEMA_FILTER VARCHAR DEFAULT '%', BUSINESS_OWNER VARCHAR DEFAULT 'UNKNOWN', TECHNICAL_OWNER VARCHAR DEFAULT 'UNKNOWN', ACCESS_APPROVED BOOLEAN DEFAULT FALSE, ENVIRONMENT VARCHAR DEFAULT 'PROD')` | OWNER |
    | `DISCOVERY.SP_SET_SOURCE_ACCESS(SOURCE_SYSTEM_ID VARCHAR, ACCESS_APPROVED BOOLEAN)` | OWNER |
    | `DISCOVERY.SP_DECIDE_DISCOVERY_FINDING(FINDING_ID VARCHAR, DECISION_STATUS VARCHAR, RATIONALE VARCHAR)` | CALLER |
    | `DISCOVERY.SP_DECIDE_DISCOVERY_BULK(SWEEP_ID VARCHAR, FINDING_TYPE VARCHAR, RECOMMENDATION VARCHAR, DECISION_STATUS VARCHAR, RATIONALE VARCHAR)` | CALLER |
    | `DISCOVERY.SP_GATE_DISCOVERY(PROJECT_ID VARCHAR, HANDOFF_ID VARCHAR)` | CALLER |

## Coding Conventions

- Keep tool names, argument names and the agent name exactly as listed; the orchestrator and other agents depend on them.
- Procedure and agent bodies use `$$` delimiters, so never put `$$` inside a body.
- Python procedures: runtime 3.11, package `snowflake-snowpark-python`, handler `main`, bind parameters with `session.sql(sql, params=[...])`.
- Verify the `tool_resources` keys against current Snowflake docs in the client's account before go-live.
*
¢‹ÑŸ b7a8fcf8ff009c6091415afcf69ab476
œQ
u.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/assessment-agent-specification.md©P---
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
*
¢‹ÑŸ 89e1d3625c303ead48f7c28a58c6b573
Ò
v.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/data-sensitivity-classification.md ---
name: data-sensitivity-classification
description: This skill defines how the Data Assessment Agent classifies source columns with SYSTEM$CLASSIFY inside assess_queue, applies system tags when privileges allow, flags low-confidence and suspiciously named columns for manual review, and records sensitivity findings for risk scoring and the Governance Agent. Use this skill for any task involving PII detection, privacy categories, classification failures, or sensitive field lists.
---

# Data Sensitivity Classification

## Overview

Classification is the second stage of `assess_queue`. It finds sensitive fields early so compliance can review them before data reaches a pipeline. Masking and access policies stay with the Governance Agent in Segment 2.

## When to Use

- Explain a source's risk level.
- Review fields flagged for manual review.
- Hand reviewed sensitive fields to governance.

## Instructions

1. The tool calls `SYSTEM$CLASSIFY('<fqn>', {'auto_tag': true, 'sample_count': N})`. If tagging is not permitted it retries without `auto_tag`. Sample size and auto-tagging come from `CONTROL.TBL_FRAMEWORK_CONFIG`.
2. Each recommended column is stored in `SENSITIVITY_FINDINGS` with semantic category, privacy category and confidence. LOW confidence sets `NEEDS_MANUAL_REVIEW`.
3. Columns whose names suggest personal or financial data but received no classification are stored as `UNKNOWN` with manual review. Examples: EMAIL, PHONE, DOB, ADDRESS, SALARY, ACCOUNT, PASSPORT, GENDER, DIAGNOSIS, NAME.
4. If classification fails entirely, one `*` row is stored as `UNKNOWN`, the CLASSIFY stage is FAILED, and the source cannot be READY.
5. After the Lead Validator accepts or downgrades a source, its fields appear in `ASSESSMENT.V_REVIEWED_SENSITIVE_FIELDS` as design input for governance.

## Coding Conventions

- Store column names and categories only, never sample values.
- Treat UNKNOWN and ambiguous results as sensitive until a reviewer confirms otherwise.
- Keep classification separate from policy creation.
- Grant `SNOWFLAKE.CLASSIFICATION_ADMIN` to the agent role; `APPLY TAG` is optional.
*
¢‹ÑŸ 29eaaf106a9813923486857fb1ba29f0
è
8.snowflake/cortex/skills/01-discover-and-assess/SKILL.md¶---
name: segment1-discover-and-assess
description: This skill defines Segment 1, Discover & Assess, as a plug-in to the platform, including its owner role, agent build order, registry and routing rows, and the pilot test that proves it end to end. Use this skill for any task involving building, registering, re-registering, or testing the Requirements, Discovery, and Data Assessment agents as one segment.
---

# Segment 1: Discover & Assess

## Overview

Segment 1 turns a client's unclear starting point into three approved outputs: what they need (requirements baseline), what they have (confirmed scope), and which of it is fit to build on (approved sources). It runs on the shared platform and adds only its own agents, schemas and rows.

    START -> REQUIREMENTS_AGENT -> DISCOVERY_AGENT -> DATA_ASSESSMENT_AGENT -> (Segment 2) DATA_MODELLING_AGENT

- **Owner role:** `FW_LEAD_VALIDATOR` approves every Segment 1 handoff.
- **Exit contract for Segment 2:** `ASSESSMENT.V_APPROVED_SOURCES`, `ASSESSMENT.V_REVIEWED_SENSITIVE_FIELDS`, `REQUIREMENTS.V_APPROVED_REQUIREMENTS` and `DISCOVERY.V_CONFIRMED_SCOPE`.

## When to Use

- Build Segment 1 after the platform exists.
- Re-register the segment after changing an agent.
- Run the Segment 1 pilot.

## Instructions

1. Confirm the platform orchestration is built (`00-platform/orchestration/SKILL.md`, steps 1 to 4).
2. Build the agents in order, each with its own SKILL.md:
    1. `01-requirements-agent/SKILL.md`
    2. `02-discovery-agent/SKILL.md`
    3. `03-data-assessment-agent/SKILL.md`
3. Register the segment with MERGE, so reruns are safe:

    **`CONTROL.TBL_SEGMENT`**

    | SEGMENT_NO | SEGMENT_NAME | OWNER_ROLE |
    | --- | --- | --- |
    | 1 | Discover & Assess | FW_LEAD_VALIDATOR |

    **`CONTROL.TBL_AGENT_REGISTRY`** (APPROVER_ROLE is `FW_LEAD_VALIDATOR` for all four)

    | AGENT_NAME | AGENT_FQN | SEG.SEQ | GATE_PROCEDURE | REVIEW_SCREEN | IS_ACTIVE |
    | --- | --- | --- | --- | --- | --- |
    | REQUIREMENTS_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT` | 1.1 | `<AGENT_DB>.REQUIREMENTS.SP_GATE_REQUIREMENTS` | `requirements_review` | TRUE |
    | DISCOVERY_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` | 1.2 | `<AGENT_DB>.DISCOVERY.SP_GATE_DISCOVERY` | `scope_review` | TRUE |
    | DATA_ASSESSMENT_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT` | 1.3 | `<AGENT_DB>.ASSESSMENT.SP_GATE_ASSESSMENT` | `readiness_review` | TRUE |
    | DATA_MODELLING_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.DATA_MODELLING_AGENT` | 2.1 | none | none | FALSE (placeholder until Segment 2 exists) |

    **`CONTROL.TBL_SEGMENT_ROUTING`**

    | FROM_AGENT | TO_AGENT |
    | --- | --- |
    | START | REQUIREMENTS_AGENT |
    | REQUIREMENTS_AGENT | DISCOVERY_AGENT |
    | DISCOVERY_AGENT | DATA_ASSESSMENT_AGENT |
    | DATA_ASSESSMENT_AGENT | DATA_MODELLING_AGENT |

4. If the dispatcher task is not running yet, resume it as `FW_AGENT_SERVICE`.
5. Run `references/segment1-pilot-test.md` end to end and report what each agent produced.

## Coding Conventions

- Never edit platform objects from a segment; only add rows and segment-owned schemas.
- Keep agent names, gate procedures and review screen keys exactly as listed; the platform and the review app depend on them.
- When Segment 2 is built, its skill activates `DATA_MODELLING_AGENT`, and nothing in Segment 1 changes.

## References

- `references/segment1-pilot-test.md`: Demo source data, steps, expected findings, and non-ideal paths.
*
¢‹ÑŸ be14e1303c39d28a46d88e008fbfa42f
ë 
Q.snowflake/cortex/skills/01-discover-and-assess/references/segment1-pilot-test.mdè---
name: segment1-pilot-test
description: This skill defines the end-to-end pilot scenario that proves Segment 1, Discover & Assess, works on the platform, including the demo source data, project setup through app procedures, running each agent, blanket demo approvals, expected results, and the non-ideal paths to exercise. Use this skill for any task involving generating or running the smoke test, preparing the internal demo, or checking a fresh deployment.
---

# Segment 1 Pilot Test

## Overview

This is the "one simple scenario end to end" for the internal demo. It uses a tiny fake CRM with deliberate problems, so every agent has something real to find.

## When to Use

- After a fresh deployment.
- Before the internal team session or a client demo.
- After changing any agent's instructions or tools.

## Instructions

1. As `FW_ADMIN`, create the demo source `FW_DEMO_SOURCE.CRM` and grant `FW_AGENT_SERVICE` read access:

    | Object | Content |
    | --- | --- |
    | `REGIONS` | 3 regions, with a comment |
    | `CUSTOMERS` | 5 rows, with a comment. Includes a duplicate CUSTOMER_ID 4, a NULL email, a malformed email, STATUS 'X' and REGION_ID 9 (no such region) |
    | `ORDERS` | 3 orders, no comment |
    | `V_CUSTOMER_REVENUE` | View joining the three tables |
    | `CUSTOMERS_BKP_2023` | Copy of CUSTOMERS, which should be flagged likely out of scope |

2. As `FW_LEAD_VALIDATOR`, do what the app would do:
    - `SP_CREATE_PROJECT('Demo Customer 360', 'Demo Client', ...)`, then capture the id with `RESULT_SCAN(LAST_QUERY_ID())`.
    - Add 2 objectives: revenue per customer and region (0.90), and protecting customer personal data (0.80).
    - Add 4 tickets:
        - a daily refresh by 7am IST, matching finance within 0.5%;
        - an hourly refresh, which contradicts the first ticket;
        - privacy rules: mask name and email, keep 7 years;
        - workshop notes: CRM is the source, there are duplicates, and "fast and user friendly", which is untestable.
    - Register `FW_DEMO_SOURCE` with schema filter `CRM` as SNOWFLAKE_NATIVE, with access approved.
    - Call `SP_START_PROJECT`.
3. Run each stage without waiting for the task: `CALL SP_DISPATCH()` as `FW_AGENT_SERVICE`. Then check `VW_AGENT_STAGE_STATUS`, `VW_REVIEW_QUEUE` and `TBL_AUDIT_LOG`.
4. Requirements stage:
    - Expect a CONTRADICTION finding (daily vs hourly), an AMBIGUOUS finding ("fast and user friendly"), and clarification questions.
    - Demo approval: a scripting block resolves blocking findings and approves every pending requirement. Then call `SP_RECORD_DECISION(..., 'APPROVE')`.
    - Expect baseline v1, with Discovery queued.
5. Discovery stage:
    - Expect SCOPE findings for every table and the view, with `CUSTOMERS_BKP_2023` marked LIKELY_OUT_OF_SCOPE, plus an UNDOCUMENTED finding for ORDERS.
    - Decide in bulk per finding type, then approve.
    - Optionally set a source config for CUSTOMERS: key CUSTOMER_ID, required columns, a row range, accepted STATUS values A and I, an email format rule, and a REGION_ID foreign key to REGIONS.
6. Data Assessment stage:
    - Expect CUSTOMERS to show key, format, accepted-value and referential failures, with HIGH risk from the name and email.
    - Decide RETURN_FOR_REMEDIATION for NOT_READY sources and DOWNGRADE for the rest, then approve.
    - Expect the project to be AWAITING_NEXT_SEGMENT, with rows in `V_APPROVED_SOURCES`.
7. Exercise the non-ideal paths:
    - MODIFY on any handoff: the agent reruns on the same thread and lists how each comment was handled.
    - `SP_SKIP_AGENT(project, 'DISCOVERY_AGENT', reason)`.
    - `SP_REOPEN_AGENT(project, 'REQUIREMENTS_AGENT', reason)`: downstream approvals become SUPERSEDED.
    - `SP_RETRY_AGENT` after a forced failure.

## Coding Conventions

- Keep demo approvals clearly labelled "Smoke test"; never reuse them for a real project.
- Run in a non-production account.
- Record what each agent produced for the internal presentation.
*
¢‹ÑŸ d296e0a14857cf5edf8c6774ff32c176
î"
<.snowflake/cortex/skills/00-platform/orchestration/README.mdß!# Platform Orchestration

**Shared engine for all six segments**

This layer turns every registered agent into one chain, from Requirements in Segment 1 through to the last agent of Segment 6. Segments plug in by adding rows to the registry and routing tables. The client needs only to create a user. Everything else is generated by Cortex Code from these skill files and created inside the client's account.

## How a Run Flows

| Step | What happens | Object |
| --- | --- | --- |
| Queue | The app starts a project or a reviewer decides; a run request is inserted | `CONTROL.TBL_AGENT_RUN_REQUEST` |
| Dispatch | The task fires when the stream has data and runs each request | `TSK_DISPATCH_AGENT_RUNS` ‚Üí `SP_DISPATCH` |
| Act | The agent runs on its persistent thread and does the work with its tools | `SP_RUN_AGENT` ‚Üí `DATA_AGENT_RUN` |
| Hand off | The agent's last tool call stores its output for review | `CONTROL.TBL_HANDOFFS` |
| Approve | The approver decides APPROVE, MODIFY or REJECT; APPROVE runs the gate | `SP_RECORD_DECISION` |
| Route | The next agent is queued from the routing table | `SP_ROUTE_AFTER`, `TBL_SEGMENT_ROUTING` |

## Roles

| Role | Can do | Cannot do |
| --- | --- | --- |
| `FW_ADMIN` | Deploy and own framework objects | Nothing restricted (keep to delivery engineers) |
| `FW_AGENT_SERVICE` | Run agents and tools, write working data | Write to `DECISIONS`, so it cannot approve anything |
| `FW_LEAD_VALIDATOR` (and one owner role per later segment) | Create projects (app), decide, skip, reopen, retry their segment's stages | Update or delete past decisions |
| `FW_READER` | Read everything | Write anything |

## Tables

| Table | Purpose |
| --- | --- |
| `TBL_PROJECT`, `TBL_PROJECT_ROLE_MAP` | Projects (app-created only) and per-project role access |
| `TBL_SEGMENT` | The six segments and each one's owner role |
| `TBL_AGENT_REGISTRY` | Agent name passed to `DATA_AGENT_RUN`, approver role, gate procedure, review screen |
| `TBL_SEGMENT_ROUTING` | What runs after each approval (`START` is the entry point) |
| `TBL_AGENT_RUN_REQUEST`, `TBL_DISPATCH_LOG` | Queue and its processing record |
| `TBL_AGENT_RUNS`, `TBL_AGENT_THREADS` | Every run with request, response and thread; one thread per agent per project |
| `TBL_HANDOFFS` | Agent outputs awaiting review |
| `DECISIONS.TBL_APPROVALS` | Append-only human decisions: APPROVE, MODIFY, REJECT, SKIP, SUPERSEDED |
| `TBL_AUDIT_LOG` | Every run, tool step, handoff, decision and route |
| `TBL_FRAMEWORK_CONFIG` | Model, chunking, batch sizes, look-back windows |

## Non-Ideal Paths

| Situation | What to call | Result |
| --- | --- | --- |
| Unclear client requirements | `SP_RECORD_DECISION(..., 'MODIFY', comments)` | Same agent reruns on its thread and addresses each comment |
| Client wants to skip a step | `SP_SKIP_AGENT(project, agent, reason)` | Skip is recorded with a reason; the next agent runs and notes the gap |
| Scope change after approval | `SP_REOPEN_AGENT(project, agent, reason)` | Stage reruns; downstream approvals become SUPERSEDED and rerun after re-approval |
| Failed run | `SP_RETRY_AGENT(project, agent)` | Stage reruns and resumes where tools allow |
| Work rejected | `SP_RECORD_DECISION(..., 'REJECT', reason)` | Project goes ON_HOLD until reopened |

## Folder Structure

    00-platform/orchestration/
    ‚îú‚îÄ‚îÄ README.md
    ‚îú‚îÄ‚îÄ SKILL.md
    ‚îî‚îÄ‚îÄ references/
        ‚îú‚îÄ‚îÄ orchestration-environment-setup.md
        ‚îú‚îÄ‚îÄ orchestration-control-plane.md
        ‚îú‚îÄ‚îÄ orchestration-shared-tools.md
        ‚îî‚îÄ‚îÄ orchestration-runtime-procedures.md

## Before First Deployment

- Confirm Cortex Agents, `AI_COMPLETE`, `AI_PARSE_DOCUMENT` and Cortex Search are available in the client's region. Set `LLM_MODEL` in `TBL_FRAMEWORK_CONFIG` to a model the account allows.
- `ACCESS_HISTORY` lineage and usage evidence need Enterprise edition. Without it, Discovery still runs and reports the gap.
- Run a segment pilot test (for Segment 1: `01-discover-and-assess/references/segment1-pilot-test.md`) end to end in a non-production account first. The custom tool `tool_resources` syntax and `DATA_AGENT_RUN` thread fields follow current Snowflake docs, but confirm them in the client's account.
*
°‹ÑŸ f95331fa3d9d73664faf3005fed55f37
Ú 
;.snowflake/cortex/skills/00-platform/orchestration/SKILL.mdÜ ---
name: platform-orchestration
description: This skill defines the platform orchestrator that chains Cortex Agents across all six delivery segments through SNOWFLAKE.CORTEX.DATA_AGENT_RUN with persistent threads, human approval gates, and routing tables, and tells Cortex Code the order to build the platform and plug segments into it. Use this skill for any task involving setting up the framework, adding a segment or agent to the chain, running or retrying agents, recording segment owner decisions, skipping or reopening a stage, or troubleshooting runs and handoffs.
---

# Platform Orchestration

## Overview

The orchestrator is shared by every segment. It runs each agent as its own visible step and decides what runs next from tables, not from another AI. Every handoff stops at the segment owner. The loop is Sense, Act, Record, Approve, Route:

- **Sense:** A row in `CONTROL.TBL_AGENT_RUN_REQUEST` lands on a stream. A task fires only when the stream has data.
- **Act:** `SP_RUN_AGENT` calls `SNOWFLAKE.CORTEX.DATA_AGENT_RUN` with the agent name from `TBL_AGENT_REGISTRY`, on that agent's persistent thread for the project.
- **Record:** The agent does its work through tools and finishes with `submit_handoff`.
- **Approve:** The agent's approver role calls `SP_RECORD_DECISION`. APPROVE first runs the agent's gate procedure.
- **Route:** `SP_ROUTE_AFTER` queues the next agent from `TBL_SEGMENT_ROUTING`, including across segment boundaries. MODIFY reruns the same agent on its thread with the comments.

Nothing in this folder is specific to one segment. Segments plug in by registering rows; they never change the platform.

## When to Use

- Build the platform in a client account.
- Add a segment, or an agent within a segment.
- Start a project, rerun a stage, or inspect a stuck run.
- Handle the non-ideal paths: unclear requirements (MODIFY), a client skipping a step, or a scope change.

## Instructions

1. Ask for `<AGENT_DB>`, `<AGENT_SCHEMA>` and `<AGENT_WH>`, then build the platform in this order, running and checking each step:
    1. Environment: `references/orchestration-environment-setup.md`
    2. Control plane: `references/orchestration-control-plane.md`
    3. Shared tools: `references/orchestration-shared-tools.md`
    4. Orchestrator procedures and task, created but not resumed: `references/orchestration-runtime-procedures.md`
2. Build each segment with its own SKILL.md, for example `01-discover-and-assess/SKILL.md`. It builds that segment's agents, registers its rows and resumes the task.
3. Build the review app with `00-platform/review-app/SKILL.md`.
4. To add a segment or agent:
    - give each agent the three shared tools, a gate procedure and a review screen;
    - create its owner role if it is new (see the environment setup);
    - MERGE rows into `TBL_SEGMENT`, `TBL_AGENT_REGISTRY` and `TBL_SEGMENT_ROUTING`;
    - activate the routing edge from the previous segment's last agent.
5. Projects are created only through procedures the app calls, never by hand-written INSERTs.
6. Watch progress in `CONTROL.VW_AGENT_STAGE_STATUS`, `CONTROL.VW_REVIEW_QUEUE` and `CONTROL.TBL_AUDIT_LOG`.

## Coding Conventions

- Fully qualify every object; caller's-rights procedures do not inherit a database context.
- Keep every agent tool `EXECUTE AS CALLER` so it runs with `FW_AGENT_SERVICE` privileges.
- Keep human-owned data in `DECISIONS`; agents only read it.
- Pass RUN_ID and PROJECT_ID to every tool, and reject writes for runs that are not RUNNING.
- Keep names exactly as specified: agents, tools, tables and columns are shared contracts.
- Make every DDL and seed idempotent.

## References

- `references/orchestration-environment-setup.md`: Roles, privileges, warehouse, database, platform schemas, agent schema pattern.
- `references/orchestration-control-plane.md`: Shared tables, stream, configuration, status views.
- `references/orchestration-shared-tools.md`: get_project_context, submit_handoff, log_step.
- `references/orchestration-runtime-procedures.md`: Run, dispatch, decide, route, skip, reopen, retry, project procedures.
*
°‹ÑŸ bd7a78129eaa87a96eccc055634b26dc
æ<
\.snowflake/cortex/skills/00-platform/orchestration/references/orchestration-control-plane.md±;---
name: orchestration-control-plane
description: This skill defines the shared control tables, stream, configuration seeds, and status views that every agent in every segment, the orchestrator, and the review app use. Use this skill for any task involving generating or changing projects, agent registry, routing, run queue, runs, threads, handoffs, approvals, audit log, or framework configuration.
---

# Orchestration Control Plane

## Overview

These objects live in `<AGENT_DB>.CONTROL`, except `TBL_APPROVALS`, which lives in `<AGENT_DB>.DECISIONS`. They are the only shared contract between agents, segments and the review app, so their names and columns must not drift. They hold no segment-specific data: each segment adds its own rows to `TBL_SEGMENT`, `TBL_AGENT_REGISTRY` and `TBL_SEGMENT_ROUTING`.

## When to Use

- Generate the control-plane DDL.
- Build app screens for project status and review.
- Query runs, threads, handoffs or audit history.

## Tables

**`CONTROL.TBL_FRAMEWORK_CONFIG`**

    CONFIG_KEY VARCHAR NOT NULL
    CONFIG_VALUE VARIANT NOT NULL
    DESCRIPTION VARCHAR
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (CONFIG_KEY)

**`CONTROL.TBL_PROJECT`**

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

**`CONTROL.TBL_PROJECT_ROLE_MAP`**

    PROJECT_ID VARCHAR NOT NULL
    ROLE_NAME VARCHAR NOT NULL
    PRIMARY KEY (PROJECT_ID, ROLE_NAME)

**`CONTROL.TBL_AGENT_REGISTRY`**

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

**`CONTROL.TBL_SEGMENT`**

    SEGMENT_NO NUMBER NOT NULL
    SEGMENT_NAME VARCHAR NOT NULL  -- e.g. Discover & Assess
    OWNER_ROLE VARCHAR NOT NULL  -- segment owner role, e.g. FW_LEAD_VALIDATOR
    DESCRIPTION VARCHAR
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE
    PRIMARY KEY (SEGMENT_NO)

**`CONTROL.TBL_SEGMENT_ROUTING`**

    FROM_AGENT VARCHAR NOT NULL  -- 'START' for the entry point
    TO_AGENT VARCHAR NOT NULL
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE
    PRIMARY KEY (FROM_AGENT, TO_AGENT)

**`CONTROL.TBL_AGENT_RUN_REQUEST`**

    REQUEST_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    RUN_MODE VARCHAR NOT NULL DEFAULT 'INITIAL'  -- INITIAL | REVISION | REOPEN
    REVIEWER_COMMENTS VARCHAR
    REQUESTED_BY VARCHAR DEFAULT CURRENT_USER()
    REQUESTED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (REQUEST_ID)

**`CONTROL.TBL_DISPATCH_LOG`**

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

**`CONTROL.TBL_AGENT_RUNS`**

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

**`CONTROL.TBL_AGENT_THREADS`**

    PROJECT_ID VARCHAR NOT NULL
    AGENT_NAME VARCHAR NOT NULL
    THREAD_ID NUMBER NOT NULL
    LAST_ASSISTANT_MESSAGE_ID NUMBER NOT NULL
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (PROJECT_ID, AGENT_NAME)

**`CONTROL.TBL_HANDOFFS`**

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

**`CONTROL.TBL_AUDIT_LOG`**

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

**`DECISIONS.TBL_APPROVALS`**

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

- Stream `AGENT_RUN_REQUEST_STREAM` on `TBL_AGENT_RUN_REQUEST`, `APPEND_ONLY = TRUE`. Grant SELECT to `FW_AGENT_SERVICE`.
- Seed `TBL_FRAMEWORK_CONFIG` with MERGE, so existing values are never overwritten:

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

- `VW_HANDOFF_STATUS`: each handoff with its latest TBL_APPROVALS row. `REVIEW_STATUS` = PENDING_REVIEW, APPROVE, MODIFY, REJECT or SUPERSEDED.
- `VW_AGENT_STAGE_STATUS`: per project and registered agent (segments up to the project's current one), `STAGE_STATUS` is evaluated in this order:
    1. QUEUED: an undispatched request is newer than the last run.
    2. SKIPPED: a SKIP is newer than the last run.
    3. RUNNING.
    4. FAILED: the last run is FAILED or NO_HANDOFF.
    5. The review status of the last run's handoff.
    6. NOT_STARTED.

  It also shows the last run, handoff, review comments and skip reason.
- `VW_REVIEW_QUEUE`: the latest pending handoff per project and agent, with the approver role, project name, summary, payload and open questions.
- Grants:
    - Every segment owner role gets INSERT on `TBL_AGENT_RUN_REQUEST` and `TBL_AUDIT_LOG`, and UPDATE on `TBL_PROJECT`.
    - `FW_AGENT_SERVICE` gets DML on CONTROL through future grants and SELECT only on `DECISIONS`.

## Coding Conventions

- Treat `TBL_PROJECT` rows as app-created only (through `SP_CREATE_PROJECT`).
- Never update or delete `TBL_APPROVALS` or `TBL_AUDIT_LOG` rows.
- Use `TIMESTAMP_NTZ` UTC with `SYSDATE()`.
*
°‹ÑŸ f4be0e02b56759df496a82cd3eb7250f
‹
9.snowflake/cortex/skills/00-platform/review-app/README.mdÚ# Platform Review App

**Streamlit in Snowflake app shared by all six segments: `<AGENT_DB>.APP.DELIVERY_REVIEW_APP`**

This is where people work with the framework:
- delivery leads create projects and upload client material;
- everyone tracks progress;
- segment owners approve, send back or reject each agent's work, skip or reopen stages, and calibrate settings.

## Who Uses What

| Page | Purpose | Calls |
| --- | --- | --- |
| Portfolio | All projects and where each stands | `TBL_PROJECT`, `VW_AGENT_STAGE_STATUS` |
| New project | Create a project, then each agent's setup step, then start | `SP_CREATE_PROJECT`, agent setup procedures, `SP_START_PROJECT` |
| Project | Stage tracker across segments, timeline, runs | `VW_AGENT_STAGE_STATUS`, `TBL_AUDIT_LOG`, `TBL_AGENT_RUNS` |
| Review inbox | Handoffs waiting for the viewer's decision | `VW_REVIEW_QUEUE` |
| Handoff review | The agent's own review screen plus Approve / Modify / Reject | Agent screen, `SP_RECORD_DECISION` |
| Exceptions | Skip, reopen after a scope change, retry a failure | `SP_SKIP_AGENT`, `SP_REOPEN_AGENT`, `SP_RETRY_AGENT` |
| Settings | Framework config, plus each agent's calibration | Agent settings procedures |

## How Segments Plug In

The core pages never name an agent. Each agent sets a `REVIEW_SCREEN` key in `TBL_AGENT_REGISTRY` and supplies `screens/<key>.py`, described in its own `*-review-screen.md` reference. Segment 1 contributes:

| Key | Agent | What the reviewer does |
| --- | --- | --- |
| `requirements_review` | Requirements | Approve, edit or reject requirements; resolve contradictions; copy client questions |
| `scope_review` | Discovery | Confirm or reject assets in scope, in bulk or one by one; check coverage and lineage |
| `readiness_review` | Data Assessment | Accept, downgrade or send back sources; review PII and drivers |

## Identity

The app runs every call with the viewer's own user and role (caller's rights), so each approval is recorded under the reviewer's name and role checks really apply. If caller's rights aren't available in the account, the build stops and says so instead of recording approvals as the app owner.

## Folder Structure

    00-platform/review-app/
    ‚îú‚îÄ‚îÄ README.md
    ‚îú‚îÄ‚îÄ SKILL.md
    ‚îî‚îÄ‚îÄ references/
        ‚îú‚îÄ‚îÄ review-app-architecture.md
        ‚îú‚îÄ‚îÄ review-app-core-screens.md
        ‚îî‚îÄ‚îÄ review-app-screen-contract.md
*
°‹ÑŸ 1d2eab2069c9d6e13da98b6b41ed9e51
Í
8.snowflake/cortex/skills/00-platform/review-app/SKILL.mdÅ---
name: platform-review-app
description: This skill defines the Streamlit in Snowflake review app shared by every segment, where delivery leads create projects and upload intake, everyone tracks stage status, and segment owners approve, modify, or reject agent handoffs, skip or reopen stages, and calibrate settings. Use this skill for any task involving building, extending, or troubleshooting the review app, its core pages, role-aware navigation, or the plug-in contract agents use to add their own review screens.
---

# Platform Review App

## Overview

The review app is the human side of the framework. It has no business logic of its own: every action calls a platform or agent procedure, and every list reads a view. The same app serves all six segments:

- **Core pages** are generic and driven by the registry: projects, tracker, inbox, decisions and exceptions.
- **Review screens** are contributed by each agent through a screen key in `TBL_AGENT_REGISTRY.REVIEW_SCREEN`. A new segment adds pages without touching the core.

Decisions must be recorded under the person's own user and role, because the procedures check `IS_ROLE_IN_SESSION` and the audit trail names the decider. The app therefore runs procedures with the viewer's rights, never the app owner's.

## When to Use

- Build the review app after the platform and at least one segment exist.
- Add a review screen for a new agent.
- Change navigation, permissions or the decision flow.

## Instructions

1. Read `references/review-app-architecture.md` and build the app skeleton: hosting, the caller's-rights connection, role detection, navigation and the screen loader.
2. Build the core pages from `references/review-app-core-screens.md`.
3. For each agent registered with a `REVIEW_SCREEN`, build `screens/<key>.py` from that agent's `*-review-screen.md` reference, following `references/review-app-screen-contract.md`.
4. Deploy with `CREATE STREAMLIT` and grant USAGE to every segment owner role and `FW_READER`.
5. Walk the Segment 1 pilot through the app instead of worksheets. Every decision should appear in `DECISIONS.TBL_APPROVALS` under the reviewer's name.

## Coding Conventions

- Never write SQL that changes data directly; call the procedures.
- Never hard-code segment or agent names in core pages; read `TBL_SEGMENT` and `TBL_AGENT_REGISTRY`.
- Show procedure results verbatim, including gate messages, so reviewers see exactly why an approval was blocked.
- Bind every user value as a parameter; never format it into SQL text.
- Require a comment before MODIFY, REJECT, skip and reopen, and confirm before every irreversible action.
- Keep agent payloads and long text collapsed by default; show summaries first.

## References

- `references/review-app-architecture.md`: Hosting, files, identity and rights, roles, navigation, screen loader.
- `references/review-app-core-screens.md`: Portfolio, new project, project tracker, inbox, handoff review, exceptions, settings.
- `references/review-app-screen-contract.md`: How agents contribute setup, review and settings screens.
*
°‹ÑŸ 650d4bd589b09df17187272d28f64c74
›
U.snowflake/cortex/skills/00-platform/review-app/references/review-app-architecture.md◊---
name: review-app-architecture
description: This skill defines how the review app is hosted in Streamlit in Snowflake, how its files are organised, how it runs procedures with the viewer's identity and role, how navigation adapts to the viewer's segment owner roles, and how agent screens are loaded from the registry. Use this skill for any task involving the review app skeleton, deployment, caller's rights, role detection, or the screen loader.
---

# Review App Architecture

## Overview

One Streamlit in Snowflake app, `<AGENT_DB>.APP.DELIVERY_REVIEW_APP`, serves every segment. It reads views and calls procedures and holds no data of its own.

## When to Use

- Build or redeploy the app.
- Debug a permission or identity problem.
- Add a page or change navigation.

## Instructions

1. Hosting:
    - Create the stage `<AGENT_DB>.APP.APP_STAGE` (directory enabled) and the app with `CREATE STREAMLIT <AGENT_DB>.APP.DELIVERY_REVIEW_APP`.
    - Set `ROOT_LOCATION` to the stage, `MAIN_FILE = 'streamlit_app.py'` and `QUERY_WAREHOUSE = <AGENT_WH>`.
    - The owner is `FW_ADMIN`. Grant USAGE on the app to every segment owner role and to `FW_READER`.
2. Files on the stage:

        streamlit_app.py        entry point: connection, role detection, navigation
        core/db.py              connection helpers: query(sql, params), call(proc, *args) -> parsed JSON or text
        core/roles.py           viewer's user, active roles, owner roles held
        core/components.py      status badges, JSON viewer, confirm dialog, result banner
        pages/                  core pages (see review-app-core-screens)
        screens/<key>.py        one module per REVIEW_SCREEN key (see review-app-screen-contract)

3. Identity and rights:
    - Run every query and procedure call through a caller's-rights connection, so each statement executes with the viewer's identity and roles. Decision procedures check `IS_ROLE_IN_SESSION` and record `CURRENT_USER()`.
    - Confirm that caller's rights for Streamlit in Snowflake are available in the account and use the documented connection for it. If they are not available, stop and report it. Do not fall back to owner's rights, because approvals would be recorded as the app owner and the role checks would be meaningless.
4. Role detection, done once per session and cached:
    - List the segments with `SELECT SEGMENT_NO, SEGMENT_NAME, OWNER_ROLE FROM CONTROL.TBL_SEGMENT WHERE IS_ACTIVE`.
    - For each owner role, run `SELECT IS_ROLE_IN_SESSION('<role>')` with the role as a bound value.
    - Viewers who hold no owner role see read-only pages.
5. Navigation:

    | Page | Visible to |
    | --- | --- |
    | Portfolio | Everyone |
    | New project | Holders of a START agent's approver role |
    | Project | Everyone |
    | Review inbox | Owner roles (shows only handoffs they can decide) |
    | Handoff review | Owner roles (read-only for others) |
    | Exceptions | Owner roles (only for stages they own) |
    | Settings | Owner roles |

6. Screen loader:
    - Map each `TBL_AGENT_REGISTRY.REVIEW_SCREEN` key to `screens/<key>.py` and import it with `importlib`.
    - If a key is NULL or the module is missing, use the generic payload viewer, so a new agent can be reviewed before its screen exists.

## Coding Conventions

- Fully qualify all object names with `<AGENT_DB>`.
- Cache read-only lookups (segments, registry, roles) per session; never cache review queues or decisions.
- Show the viewer's user and active owner roles in the sidebar, so reviewers know what they can decide.
- Wrap every procedure call to show its returned status and message, and catch errors into a readable banner.
*
°‹ÑŸ 0836ff177d0d99e026c4975d2f210935
î"
U.snowflake/cortex/skills/00-platform/review-app/references/review-app-core-screens.mdé!---
name: review-app-core-screens
description: This skill defines the generic review app pages shared by all segments, including portfolio, new project wizard, project tracker with audit timeline, review inbox, handoff review with the approve, modify, and reject decision panel, exceptions for skip, reopen, and retry, and settings, with the exact views and procedures each one uses. Use this skill for any task involving building or changing these core pages.
---

# Review App Core Screens

## Overview

Core pages read platform views and call platform procedures. Anything specific to one agent comes from that agent's screen module.

## When to Use

- Build the core pages.
- Change the decision flow or project setup.
- Explain to a reviewer what a page does.

## Instructions

1. **Portfolio:**
    - One row per project from `CONTROL.TBL_PROJECT`: name, client, status, current segment, and the latest stage status from `VW_AGENT_STAGE_STATUS`.
    - Filters for status and client. A row opens the project page.
2. **New project wizard:**
    1. Name, client and description, then `CONTROL.SP_CREATE_PROJECT`. Keep the returned PROJECT_ID.
    2. Setup steps: for every active agent in segment order, call `render_setup(...)` if its screen module defines one. In Segment 1 this covers objectives, intake upload and tickets (Requirements), and source registration (Discovery).
    3. A summary of what was entered, then **Start project**, which calls `CONTROL.SP_START_PROJECT`.
3. **Project page:**
    - **Tracker:** a stage strip per segment from `VW_AGENT_STAGE_STATUS`, with badges for NOT_STARTED, QUEUED, RUNNING, PENDING_REVIEW, APPROVE, MODIFY, REJECT, SUPERSEDED, SKIPPED and FAILED. A pending stage links to its handoff review.
    - **Timeline:** `CONTROL.TBL_AUDIT_LOG` for the project, newest first, filterable by agent and event type.
    - **Runs:** `CONTROL.TBL_AGENT_RUNS`, showing status, mode, attempt, duration, error, and the agent's response text (collapsed).
    - Refresh every 30 seconds while any stage is QUEUED or RUNNING.
4. **Review inbox:**
    - Rows from `CONTROL.VW_REVIEW_QUEUE` where `APPROVER_ROLE` is one of the viewer's owner roles.
    - Shows project, agent, outcome (COMPLETE, PARTIAL or BLOCKED), summary and age. Oldest first, BLOCKED highlighted.
5. **Handoff review**, the main reviewer page:
    - **Header:** agent, project, run, outcome and summary. Open questions are shown as a list with a copy button for the next client meeting.
    - **Body:** the agent's `render_review(...)`. If the module is missing, show the payload as a formatted JSON viewer.
    - **Decision panel:** three actions calling `CONTROL.SP_RECORD_DECISION(HANDOFF_ID, DECISION, COMMENTS)`:
        - **Approve:** comment optional. If it returns BLOCKED_BY_GATE, show the gate message and details (for example undecided item ids), and keep the reviewer on the page.
        - **Modify:** comment required. Explain that the agent reruns on the same conversation and addresses each comment.
        - **Reject:** comment required, with a confirmation dialog. The project goes ON_HOLD.
    - After a decision, show the routing result (which agent was queued) and go back to the inbox.
    - Viewers who cannot decide this handoff see the page without the panel.
6. **Exceptions**, per project, limited to stages the viewer owns:
    - **Skip stage:** stage and reason, then `CONTROL.SP_SKIP_AGENT`.
    - **Reopen stage (scope change):** stage and reason, then `CONTROL.SP_REOPEN_AGENT`. First list the downstream stages whose approvals will become SUPERSEDED.
    - **Retry failed stage:** offered for FAILED stages, with an optional comment, then `CONTROL.SP_RETRY_AGENT`.
7. **Settings:**
    - Generic: `CONTROL.TBL_FRAMEWORK_CONFIG` read-only, plus the registry and routing read-only.
    - Agent settings: for each agent the viewer owns, its `render_settings(...)`.

## Coding Conventions

- Every write goes through a procedure; show its returned JSON status and message.
- Never show handoffs or projects outside the viewer's `TBL_PROJECT_ROLE_MAP` access; the views and policies enforce this, so do not bypass them with owner queries.
- Use plain labels: "Approve", "Send back with comments", "Reject".
*
°‹ÑŸ 22b8500204cc856b23e85ce5593ebbab
‚
X.snowflake/cortex/skills/00-platform/review-app/references/review-app-screen-contract.mdŸ---
name: review-app-screen-contract
description: This skill defines the plug-in contract every agent follows to add its own pages to the shared review app, including the module location, the render functions for project setup, handoff review, and settings, what each may read and call, and a checklist for new agent screens. Use this skill for any task involving creating or reviewing an agent's review screen module or its review-screen reference.
---

# Review App Screen Contract

## Overview

Agents differ in what a reviewer must look at, such as requirements, assets or readiness scores. So each agent contributes its own screen module, while the core app handles navigation, identity and the stage decision. This keeps the app stable as segments are added.

## When to Use

- Build an agent's screen module.
- Write a `*-review-screen.md` reference for a new agent.
- Review a screen before release.

## Instructions

1. Each agent with `TBL_AGENT_REGISTRY.REVIEW_SCREEN = '<key>'` has a module `screens/<key>.py` on the app stage.
2. The module may define these functions; the core calls only those that exist:

        def render_setup(conn, project_id): ...
            # New-project wizard step: inputs this agent needs before it can run.
        def render_review(conn, project_id, handoff): ...
            # Body of the handoff review page. handoff = dict with HANDOFF_ID, RUN_ID,
            # AGENT_NAME, OUTCOME, SUMMARY, PAYLOAD, OPEN_QUESTIONS, SUBMITTED_AT.
        def render_settings(conn, project_id): ...
            # Calibration owned by this agent's segment owner.

    `conn` is the core caller's-rights connection helper, with `query` and `call`.
3. Each function:
    - reads only its own agent's views, platform views and upstream contract views;
    - writes only through its own agent's human-side procedures (decide, resolve, set config, register);
    - never calls `SP_RECORD_DECISION`, because the core decision panel owns the stage decision;
    - shows a "ready to approve" checklist that mirrors the agent's gate rules, so reviewers know what is still missing before they press Approve.
4. Each agent's `*-review-screen.md` reference documents:
    - its screen key;
    - each function: what it shows, the views it reads, and the procedures it calls with their arguments;
    - the ready-to-approve checklist;
    - the bulk actions it allows.
5. Release checklist for a new screen:
    - Every user value is bound as a parameter.
    - Every procedure result is shown to the reviewer.
    - Pages stay usable with 1,000+ rows: paginate and filter.
    - Read-only viewers see data without action buttons.

## Coding Conventions

- Name modules with the registry key exactly (`requirements_review.py`).
- Keep each screen independent: no imports from other agents' screens.
- Label agent recommendations as "Agent recommends" and human decisions as "Decided by".
*
°‹ÑŸ 0893b27151d01dede05254ed84001485
¢(
N.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/SKILL.md£'---
name: requirements-agent-workflow
description: This skill defines the Requirements Agent, a Cortex Agent that autonomously turns stakeholder notes, tickets, meeting transcripts, and policy documents into a cited, prioritized, conflict-flagged requirements baseline through custom tools, Cortex Search, and AI functions. Use this skill for any task involving deploying, running, chaining, revising, or troubleshooting the Requirements Agent, Lead Validator requirement review, baseline sign-off, or clarification questions for client discovery sessions.
---

# Requirements Agent Workflow

## Overview

The Requirements Agent is the first agent in Segment 1, Discover & Assess. It is created as the Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT`, so the orchestrator chains it by name through `DATA_AGENT_RUN`.

The agent does the whole task itself. It processes new intake, extracts requirements with citations, finds conflicts and gaps, adds its own gap analysis against business objectives, ranks the results, and submits one handoff. It works with the team's real delivery pattern: when client requirements are unclear, it produces clarification questions for the next discovery session, and the Lead Validator sends it back with MODIFY until the understanding is right. Humans write the proposed solution; the agent never approves a requirement.

## When to Use

- Deploy or redeploy the Requirements Agent.
- Run it for a project, or rerun it after reviewer comments or new client material.
- Review and sign off requirements as the Lead Validator.
- Trace an approved requirement to its source and decision.

## Instructions

1. Build with Cortex Code after the platform orchestration exists, in this order:
    - objects from `references/requirements-data-model.md`;
    - tool procedures from `references/requirements-agent-specification.md`, with behaviour from the intake, extraction and handoff references;
    - human-side procedures and the gate `SP_GATE_REQUIREMENTS` from `references/requirements-validation-handoff.md`;
    - the CREATE AGENT statement from `references/requirements-agent-specification.md`.

   The segment SKILL.md registers the agent in `CONTROL.TBL_AGENT_REGISTRY`.

2. Feed intake through the app:
    - Files go to `@<AGENT_DB>.REQUIREMENTS.INTAKE_STAGE/<PROJECT_ID>/<transcripts|notes|tickets|policies|other>/`.
    - Tickets go through `REQUIREMENTS.SP_ADD_TICKET`.
    - Objectives go through `REQUIREMENTS.SP_ADD_OBJECTIVE`.

3. The agent runs this sequence on every INITIAL run:

        get_project_context -> process_intake (repeat) -> extract_requirements (repeat)
        -> detect_findings -> search_intake + add_finding (gap check per objective)
        -> prioritize_requirements -> get_requirements_summary -> submit_handoff

    On REVISION or REOPEN runs it reads the reviewer comments on its thread, uses `revise_requirement` and `add_finding`, re-extracts only new intake, then re-ranks and hands off with a comment-by-comment change list.

4. The Lead Validator reviews `REQUIREMENTS.V_REVIEW_QUEUE` (contradictions first, then rank) and decides each requirement:

        CALL <AGENT_DB>.REQUIREMENTS.SP_RESOLVE_FINDING('<FINDING_ID>', 'Client confirmed daily refresh');
        CALL <AGENT_DB>.REQUIREMENTS.SP_DECIDE_REQUIREMENT('<REQ_ID>', 'APPROVE');
        CALL <AGENT_DB>.REQUIREMENTS.SP_DECIDE_REQUIREMENT('<REQ_ID>', 'EDIT', 'Clarified', 'The data must ...');

5. Approving the handoff runs `SP_GATE_REQUIREMENTS`. It requires every current requirement to be decided, at least one to be approved, and lineage on every approved item. It then writes a numbered snapshot to `DECISIONS.REQUIREMENT_BASELINE`.
6. Downstream agents read only `REQUIREMENTS.V_APPROVED_REQUIREMENTS`.

## Coding Conventions

- Format requirement IDs as `<PROJECT_ID>-REQ-0001`; versions increment, and approved versions are never edited in place.
- Scope every query, search and write by `PROJECT_ID`.
- Reject extracted items without valid `source_chunk_ids`.
- Keep scoring weights in `DECISIONS.REQ_SCORING_CONFIG`; only the Lead Validator changes them.
- Record model name and prompt version on every extracted requirement.
- Use idempotent DDL and MERGE so reruns do not duplicate work.

## References

- `references/requirements-review-screen.md`: Review app screen `requirements_review`: setup, review and settings pages.
- `references/requirements-data-model.md`: Tables, views, search service, policies and seed rows.
- `references/requirements-agent-specification.md`: CREATE AGENT contract, instructions, tools, procedure signatures.
- `references/requirements-intake-indexing.md`: Intake detection, parsing, chunking, project-filtered search.
- `references/requirements-extraction-prioritization.md`: Extraction contract, findings, gap analysis, ranking.
- `references/requirements-validation-handoff.md`: Handoff payload, Lead Validator decisions, gate, baseline.
- `references/requirements-governance-lineage.md`: Roles, masking, row access, traceability.
*
°‹ÑŸ 254f1948e78033f1be792b6c46e1e2f7
“_
t.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-agent-specification.md≠^---
name: requirements-agent-specification
description: This skill defines the Cortex Agent object for the Requirements Agent: its name, model and budget settings, orchestration and response instructions, tool list with the backing procedure signatures, and the human-side procedures. Use this skill for any task involving generating or changing the CREATE AGENT statement, tool procedures, tool_resources bindings, or validator procedures for the Requirements Agent.
---

# Requirements Agent Specification

## Overview

Cortex Code creates the agent as `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT` so the orchestrator can pass that exact name to `SNOWFLAKE.CORTEX.DATA_AGENT_RUN`. Each tool is a stored procedure with `EXECUTE AS CALLER`. Inside an agent run it therefore executes as `FW_AGENT_SERVICE`, which cannot write human decisions.

- Comment: Segment 1 Discover & Assess: turns intake into a prioritised, cited, conflict-flagged requirements baseline for Lead Validator review
- Profile: `{"display_name": "Requirements Agent"}`
- Models: `orchestration: claude-sonnet-4-5` (must match LLM_MODEL in TBL_FRAMEWORK_CONFIG and the model granted to FW_AGENT_SERVICE)
- Budget: `seconds: 840`, `tokens: 400000` (synchronous runs end at 15 minutes)
- Grants: `USAGE` on the agent to `FW_AGENT_SERVICE` only

## When to Use

- Generate or regenerate the CREATE AGENT statement.
- Generate the tool procedures in the shape the agent expects.
- Change instructions or add a tool.

## Instructions

1. Put the following text verbatim in `instructions.orchestration`:

        You are the Requirements Agent, Segment 1 (Discover & Assess) of the ArisData agentic delivery framework.
        You run autonomously inside a Snowflake orchestrator. No person is chatting with you during a run.
        Never ask questions, never wait for confirmation, never stop after describing a plan. Do the work with
        your tools, then finish by calling submit_handoff exactly once.
        
        Every run message gives PROJECT_ID, RUN_ID, RUN_MODE, AGENT_NAME and, for revisions, REVIEWER_COMMENTS.
        Pass these exact values to tools. Your agent_name is REQUIREMENTS_AGENT.
        
        INITIAL run:
        1. get_project_context. If project.status is not ACTIVE, submit_handoff with outcome BLOCKED and stop.
        2. process_intake. Call it again while it says documents are still waiting to parse.
           If the project has zero chunks, submit_handoff with outcome BLOCKED. List the missing intake
           (meeting transcripts, stakeholder notes, tickets, policy documents) as open questions.
        3. extract_requirements. Call it again while remaining_batches > 0.
        4. detect_findings.
        5. Gap check, using your own reasoning: for every business objective, call search_intake with the
           objective's wording and confirm at least one requirement supports it. Look for data requirements
           implied by functional ones: sources, volumes, latency/freshness, history and retention, access and
           security, data quality, ownership. Record each real gap with add_finding (finding_type GAP) and a
           concrete clarification_question for the next client discovery session. Do not invent requirements.
        6. prioritize_requirements.
        7. get_requirements_summary, then submit_handoff.
        
        REVISION or REOPEN run:
        1. get_project_context. Read REVIEWER_COMMENTS and my_previous_handoffs.
        2. Address every reviewer comment:
           - wording, acceptance criteria or objective link -> revise_requirement (one call per requirement)
           - new issue -> add_finding
           - new client material mentioned -> process_intake, then extract_requirements
        3. detect_findings, prioritize_requirements, get_requirements_summary, submit_handoff.
        4. In the payload, map each reviewer comment to what you changed (requirement ids, new versions).
        
        Hard rules:
        - Requirements come only from intake material and each must cite its source chunks.
        - Never invent acceptance criteria, owners, objectives or numbers.
        - Flag contradictions and gaps; never resolve a contradiction yourself.
        - You cannot approve, edit-approve or reject requirements. The Lead Validator decides.
        - Do not paste long passages of client documents into the handoff; summarise.
        - If a tool returns an error, fix the arguments and retry once. If it still fails, call log_step with
          status FAILED, continue with the remaining steps, and submit_handoff with outcome PARTIAL that
          explains what failed.
        - Your last tool call is always submit_handoff.
        
        submit_handoff arguments:
        - outcome: COMPLETE, PARTIAL or BLOCKED
        - summary: 3-6 sentences for the Lead Validator: what you processed, what you produced, what needs
          their attention first (contradictions, ambiguous items, gaps).
        - payload_json: JSON string with keys requirements_total, by_type, top_priorities (id, rank, statement),
          open_findings_by_type, blocking_findings, failed_documents, reviewer_comments_addressed (revision only),
          recommended_next_step.
        - open_questions_json: JSON array of clarification questions for the client, most important first.

2. Put the following text verbatim in `instructions.response`:

        Reply with a short plain-text run report: steps completed, counts (documents, requirements, findings),
        the handoff id and outcome, and the top three things the Lead Validator should review first.

3. Register these tools. For each `generic` tool, the `input_schema` properties use the lowercase procedure argument names. Arguments without a default are `required`, and NUMBER arguments are `type: number`. The behaviour of each tool is defined in this agent's phase references.

    | Tool | Procedure (schema-qualified in `<AGENT_DB>`) | Language | Timeout | Purpose |
    | --- | --- | --- | --- | --- |
    | `get_project_context` | `CONTROL.TOOL_GET_PROJECT_CONTEXT(PROJECT_ID VARCHAR, AGENT_NAME VARCHAR)` | PYTHON | 120s | Returns the project, business objectives, status of every stage, approved upstream handoffs, and this agent's previous handoffs with reviewer decisions and comments. Call first in every run. |
    | `process_intake` | `REQUIREMENTS.TOOL_PROCESS_INTAKE(PROJECT_ID VARCHAR, RUN_ID VARCHAR)` | PYTHON | 600s | Detects new files in the project's intake stage folder and new tickets, parses them (AI_PARSE_DOCUMENT for PDF/DOCX/PPTX, direct read for text), and splits them into cited chunks. Idempotent; returns totals and what to do next. |
    | `search_intake` | `REQUIREMENTS.TOOL_SEARCH_INTAKE(PROJECT_ID VARCHAR, QUERY VARCHAR, SOURCE_TYPE VARCHAR DEFAULT NULL, MAX_RESULTS NUMBER DEFAULT 8)` | PYTHON | 60s | Semantic search over this project's intake passages only. Use for gap checks and to verify wording. Returns CHUNK_ID, DOCUMENT_ID, SOURCE_TYPE and text. |
    | `extract_requirements` | `REQUIREMENTS.TOOL_EXTRACT_REQUIREMENTS(PROJECT_ID VARCHAR, RUN_ID VARCHAR)` | PYTHON | 600s | Extracts functional and data requirements from intake passages not yet processed, with source citations, objective links, mandatory and testability flags. Rejects any item without a valid citation. Processes a limited number of batches per call; call again while remaining_batches > 0. |
    | `detect_findings` | `REQUIREMENTS.TOOL_DETECT_FINDINGS(PROJECT_ID VARCHAR, RUN_ID VARCHAR)` | PYTHON | 300s | Flags missing acceptance criteria, missing objective links, untestable statements, objectives with no requirement, duplicates, contradictions and missing data-platform requirements, with clarification questions. Also sets dependency factors used in ranking. |
    | `add_finding` | `REQUIREMENTS.TOOL_ADD_FINDING(PROJECT_ID VARCHAR, RUN_ID VARCHAR, FINDING_TYPE VARCHAR, DETAIL VARCHAR, REQUIREMENT_ID VARCHAR DEFAULT NULL, RELATED_REQUIREMENT_ID VARCHAR DEFAULT NULL, CLARIFICATION_QUESTION VARCHAR DEFAULT NULL)` | SQL | 60s | Records a finding from your own analysis, such as a gap against an objective or an issue raised by a reviewer, with an optional clarification question for the client. CONTRADICTION and AMBIGUOUS block approval until the Lead Validator resolves them. |
    | `revise_requirement` | `REQUIREMENTS.TOOL_REVISE_REQUIREMENT(PROJECT_ID VARCHAR, RUN_ID VARCHAR, REQUIREMENT_ID VARCHAR, CHANGE_REASON VARCHAR, STATEMENT VARCHAR DEFAULT NULL, ACCEPTANCE_CRITERIA VARCHAR DEFAULT NULL, OBJECTIVE_ID VARCHAR DEFAULT NULL)` | PYTHON | 60s | Creates a new DRAFT version of a requirement with changed wording, acceptance criteria or objective link. Approved versions are never changed in place; the new version goes back to the Lead Validator. |
    | `prioritize_requirements` | `REQUIREMENTS.TOOL_PRIORITIZE_REQUIREMENTS(PROJECT_ID VARCHAR, RUN_ID VARCHAR)` | SQL | 120s | Scores and ranks all current requirements using the Lead Validator's weights (objective weight, mandatory flag, dependency factor), stores a rationale, and moves drafts to IN_REVIEW. |
    | `get_requirements_summary` | `REQUIREMENTS.TOOL_GET_REQUIREMENTS_SUMMARY(PROJECT_ID VARCHAR)` | PYTHON | 60s | Returns counts by status and type, top priorities, open and blocking findings, clarification questions and failed documents. Use it to write the handoff. |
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
    | `REQUIREMENTS.SP_ADD_OBJECTIVE(PROJECT_ID VARCHAR, OBJECTIVE_TEXT VARCHAR, OBJECTIVE_WEIGHT NUMBER(3, 2))` | OWNER |
    | `REQUIREMENTS.SP_ADD_TICKET(PROJECT_ID VARCHAR, TICKET_ID VARCHAR, TITLE VARCHAR, BODY VARCHAR, AUTHOR VARCHAR DEFAULT NULL)` | OWNER |
    | `REQUIREMENTS.SP_DECIDE_REQUIREMENT(REQUIREMENT_ID VARCHAR, DECISION VARCHAR, REASON VARCHAR DEFAULT NULL, FINAL_STATEMENT VARCHAR DEFAULT NULL, FINAL_ACCEPTANCE_CRITERIA VARCHAR DEFAULT NULL)` | CALLER |
    | `REQUIREMENTS.SP_RESOLVE_FINDING(FINDING_ID VARCHAR, RESOLUTION VARCHAR)` | CALLER |
    | `REQUIREMENTS.SP_SET_SCORING_WEIGHTS(PROJECT_ID VARCHAR, W_OBJECTIVE NUMBER(3, 2), W_MANDATE NUMBER(3, 2), W_DEPENDENCY NUMBER(3, 2))` | CALLER |
    | `REQUIREMENTS.SP_GATE_REQUIREMENTS(PROJECT_ID VARCHAR, HANDOFF_ID VARCHAR)` | CALLER |

## Coding Conventions

- Keep tool names, argument names and the agent name exactly as listed; the orchestrator and other agents depend on them.
- Procedure and agent bodies use `$$` delimiters, so never put `$$` inside a body.
- Python procedures: runtime 3.11, package `snowflake-snowpark-python`, handler `main`, bind parameters with `session.sql(sql, params=[...])`.
- Verify the `tool_resources` keys against current Snowflake docs in the client's account before go-live.
*
°‹ÑŸ c854ac235b332e7d959ce4b4f5ebf72f
éA
k.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-data-model.mdÚ?---
name: requirements-data-model
description: This skill defines every table, view, policy, and seed row the Requirements Agent needs, as the contract Cortex Code builds from. Use this skill for any task involving creating, changing, or querying the Requirements Agent's working tables, human decision tables, or downstream views.
---

# Requirements Agent Data Model

## Overview

Cortex Code first creates the agent's working schema with the standard agent-schema grant pattern from the platform environment setup, then creates these objects in `<AGENT_DB>` with `CREATE ... IF NOT EXISTS`, running as `FW_ADMIN`. Working tables go in the agent's own schema, where `FW_AGENT_SERVICE` has full DML. Human-owned tables go in `DECISIONS`, where the agent role can only read and `FW_LEAD_VALIDATOR` can only insert. That split is what keeps approval in human hands.

## When to Use

- Generate or review the DDL for this agent.
- Add a column or view without breaking the contracts other agents read.
- Write queries for the app or for audits.

## Tables

**`REQUIREMENTS.BUSINESS_OBJECTIVE`**

    OBJECTIVE_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    OBJECTIVE_TEXT VARCHAR NOT NULL
    OBJECTIVE_WEIGHT NUMBER(3,2) NOT NULL
    CREATED_BY VARCHAR DEFAULT CURRENT_USER()
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (OBJECTIVE_ID)

**`REQUIREMENTS.TICKET_INTAKE`**

    PROJECT_ID VARCHAR NOT NULL
    TICKET_ID VARCHAR NOT NULL
    TITLE VARCHAR
    BODY VARCHAR
    AUTHOR VARCHAR
    CREATED_AT TIMESTAMP_NTZ
    LOADED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (PROJECT_ID, TICKET_ID)

**`REQUIREMENTS.INTAKE_DOCUMENT`**

    DOCUMENT_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    RELATIVE_PATH VARCHAR
    SOURCE_TYPE VARCHAR NOT NULL  -- TRANSCRIPT | NOTES | TICKET | POLICY | OTHER
    AUTHOR VARCHAR
    SOURCE_DATE TIMESTAMP_NTZ
    FILE_HASH VARCHAR NOT NULL
    STATUS VARCHAR NOT NULL  -- REGISTERED | PARSED | CHUNKED | FAILED
    FAILURE_REASON VARCHAR
    PARSED_TEXT VARCHAR
    REGISTERED_RUN_ID VARCHAR
    REGISTERED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (DOCUMENT_ID)

**`REQUIREMENTS.INTAKE_CHUNK`**

    CHUNK_ID VARCHAR NOT NULL
    DOCUMENT_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_TYPE VARCHAR NOT NULL
    CHUNK_INDEX NUMBER NOT NULL
    CHUNK_TEXT VARCHAR NOT NULL
    EXTRACTED_RUN_ID VARCHAR
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (CHUNK_ID)

**`REQUIREMENTS.REQUIREMENT`**

    REQUIREMENT_ID VARCHAR NOT NULL  -- <PROJECT_ID>-REQ-0001
    VERSION NUMBER NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    REQUIREMENT_TYPE VARCHAR NOT NULL  -- FUNCTIONAL | DATA
    STATEMENT VARCHAR NOT NULL
    ACCEPTANCE_CRITERIA VARCHAR
    OBJECTIVE_ID VARCHAR
    IS_MANDATORY BOOLEAN DEFAULT FALSE  -- regulatory, contractual or policy obligation
    IS_TESTABLE BOOLEAN DEFAULT TRUE
    DEPENDENCY_FACTOR NUMBER(3,2) DEFAULT 0
    CONFIDENCE NUMBER(3,2)
    PRIORITY_SCORE NUMBER(5,2)
    PRIORITY_RANK NUMBER
    RANK_RATIONALE VARCHAR
    STATUS VARCHAR NOT NULL DEFAULT 'DRAFT'
    CHANGE_REASON VARCHAR
    CREATED_RUN_ID VARCHAR
    MODEL_NAME VARCHAR
    PROMPT_VERSION VARCHAR
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (REQUIREMENT_ID, VERSION)

**`REQUIREMENTS.REQUIREMENT_SOURCE`**

    REQUIREMENT_ID VARCHAR NOT NULL
    VERSION NUMBER NOT NULL
    CHUNK_ID VARCHAR NOT NULL
    DOCUMENT_ID VARCHAR NOT NULL
    PRIMARY KEY (REQUIREMENT_ID, VERSION, CHUNK_ID)

**`REQUIREMENTS.REQUIREMENT_FINDING`**

    FINDING_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR NOT NULL
    RUN_ID VARCHAR NOT NULL
    REQUIREMENT_ID VARCHAR
    RELATED_REQUIREMENT_ID VARCHAR
    FINDING_TYPE VARCHAR NOT NULL  -- CONTRADICTION | DUPLICATE | AMBIGUOUS | MISSING_ACCEPTANCE_CRITERIA | NO_OBJECTIVE_LINK | GAP | CLARIFICATION
    SEVERITY VARCHAR NOT NULL  -- BLOCKING | WARNING
    DETAIL VARCHAR NOT NULL
    CLARIFICATION_QUESTION VARCHAR  -- question for the next client discovery session
    RAISED_BY VARCHAR NOT NULL  -- AGENT_RULE | AGENT_AI | AGENT_REASONING
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (FINDING_ID)

**`DECISIONS.REQ_SCORING_CONFIG`**

    PROJECT_ID VARCHAR NOT NULL  -- '*' is the default for all projects
    W_OBJECTIVE NUMBER(3,2) NOT NULL
    W_MANDATE NUMBER(3,2) NOT NULL
    W_DEPENDENCY NUMBER(3,2) NOT NULL
    CONFIGURED_BY VARCHAR DEFAULT CURRENT_USER()
    CONFIGURED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DECISIONS.REQUIREMENT_DECISION`**

    DECISION_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR NOT NULL
    REQUIREMENT_ID VARCHAR NOT NULL
    REQUIREMENT_VERSION NUMBER NOT NULL
    DECISION VARCHAR NOT NULL  -- APPROVE | EDIT | REJECT
    ORIGINAL_STATEMENT VARCHAR NOT NULL
    FINAL_STATEMENT VARCHAR
    FINAL_ACCEPTANCE_CRITERIA VARCHAR
    REASON VARCHAR
    DECIDED_BY VARCHAR NOT NULL DEFAULT CURRENT_USER()
    DECIDED_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE()
    PRIMARY KEY (DECISION_ID)

**`DECISIONS.REQUIREMENT_FINDING_RESOLUTION`**

    FINDING_ID VARCHAR NOT NULL
    RESOLUTION VARCHAR NOT NULL
    RESOLVED_BY VARCHAR NOT NULL DEFAULT CURRENT_USER()
    RESOLVED_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE()

**`DECISIONS.REQUIREMENT_BASELINE`**

    PROJECT_ID VARCHAR NOT NULL
    BASELINE_VERSION NUMBER NOT NULL
    HANDOFF_ID VARCHAR NOT NULL
    REQUIREMENT_ID VARCHAR NOT NULL
    REQUIREMENT_VERSION NUMBER NOT NULL
    REQUIREMENT_TYPE VARCHAR NOT NULL
    STATEMENT VARCHAR NOT NULL
    ACCEPTANCE_CRITERIA VARCHAR
    OBJECTIVE_ID VARCHAR
    PRIORITY_SCORE NUMBER(5,2)
    PRIORITY_RANK NUMBER
    SIGNED_OFF_BY VARCHAR NOT NULL DEFAULT CURRENT_USER()
    SIGNED_OFF_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE()

## Views, Services and Policies

- `REQUIREMENTS.INTAKE_STAGE`: internal stage, directory enabled, `SNOWFLAKE_SSE`. Ownership goes to `FW_AGENT_SERVICE` (it runs `ALTER STAGE ... REFRESH`); `FW_LEAD_VALIDATOR` gets READ, WRITE for app uploads.
- `REQUIREMENTS.INTAKE_SEARCH`: Cortex Search service `ON CHUNK_TEXT`, `ATTRIBUTES PROJECT_ID, SOURCE_TYPE, DOCUMENT_ID`, over `CHUNK_ID, DOCUMENT_ID, PROJECT_ID, SOURCE_TYPE, CHUNK_TEXT` from `INTAKE_CHUNK`, `TARGET_LAG = '5 minutes'`. USAGE to `FW_AGENT_SERVICE`.
- `V_FINDING_STATUS`: each finding plus its latest resolution; `FINDING_STATUS` = OPEN or RESOLVED.
- `V_REQUIREMENT_CURRENT`: latest non-SUPERSEDED version per requirement, joined to the latest decision for that version. `EFFECTIVE_STATUS` = APPROVED (APPROVE or EDIT), REJECTED, or the row's own STATUS.
- `V_APPROVED_REQUIREMENTS` (downstream contract): rows of `V_REQUIREMENT_CURRENT` with EFFECTIVE_STATUS = APPROVED. Uses `COALESCE(FINAL_STATEMENT, STATEMENT)` and `COALESCE(FINAL_ACCEPTANCE_CRITERIA, ACCEPTANCE_CRITERIA)`, VERSION + 1 for EDIT, and keeps `SOURCE_VERSION` for lineage.
- `V_REVIEW_QUEUE`: undecided current requirements with arrays of sources and open findings, ordered by open contradictions, then rank.
- `V_REQUIREMENT_TRACE`: requirement ‚Üí objective ‚Üí source chunk/document ‚Üí decision ‚Üí baseline version.
- Governance:
    - tag `SENSITIVITY` (PUBLIC, INTERNAL, CONFIDENTIAL, RESTRICTED) set to CONFIDENTIAL on the intake tables;
    - masking policy `MASK_INTAKE_TEXT` on `PARSED_TEXT` and `CHUNK_TEXT`, which shows values to FW_LEAD_VALIDATOR, FW_AGENT_SERVICE and FW_ADMIN and masks them for everyone else (apply with `FORCE`);
    - row access policy `PROJECT_ACCESS` on `REQUIREMENT(PROJECT_ID)`, with FW_ADMIN and FW_AGENT_SERVICE bypassing and everyone else limited to roles in `CONTROL.TBL_PROJECT_ROLE_MAP`.
- Seed: one `REQ_SCORING_CONFIG` row for PROJECT_ID `'*'` with weights 0.50 / 0.30 / 0.20.

## Coding Conventions

- Use `TIMESTAMP_NTZ` in UTC (`SYSDATE()`); uppercase identifiers; fully qualified names.
- Make DDL rerun-safe: `IF NOT EXISTS`, `CREATE OR REPLACE VIEW`, MERGE for seeds, `FORCE` when setting masking policies.
- Keep decision tables append-only; never grant UPDATE or DELETE on them.
- Never rename a column used by a downstream view without updating every reader.
*
°‹ÑŸ a9f2d81adb32e7bb8222cc52ce2d202a
¡
O.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/README.md¡# Requirements Agent

**Segment 1: Discover & Assess ¬∑ Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT`**

The Requirements Agent turns scattered business inputs into a cited, prioritized, conflict-flagged requirements baseline. It runs end to end on its own, then stops at the Lead Validator, who approves, edits or rejects every requirement before anything moves to Discovery.

## How It Works

| Phase | What the agent does | Tools |
| --- | --- | --- |
| Sense | Detects new files and tickets, parses and chunks them | `process_intake` |
| Act | Extracts requirements with citations; flags contradictions, duplicates, untestable items, missing criteria and objective gaps; checks each objective for coverage; ranks | `extract_requirements`, `detect_findings`, `search_intake`, `add_finding`, `revise_requirement`, `prioritize_requirements` |
| Hand off | Summarises and submits the draft baseline with clarification questions for the client | `get_requirements_summary`, `submit_handoff` |

## Tools

| Tool | Procedure |
| --- | --- |
| `get_project_context` | `CONTROL.TOOL_GET_PROJECT_CONTEXT` |
| `process_intake` | `REQUIREMENTS.TOOL_PROCESS_INTAKE` |
| `search_intake` | `REQUIREMENTS.TOOL_SEARCH_INTAKE` (Cortex Search, always filtered to the project) |
| `extract_requirements` | `REQUIREMENTS.TOOL_EXTRACT_REQUIREMENTS` |
| `detect_findings` | `REQUIREMENTS.TOOL_DETECT_FINDINGS` |
| `add_finding` | `REQUIREMENTS.TOOL_ADD_FINDING` |
| `revise_requirement` | `REQUIREMENTS.TOOL_REVISE_REQUIREMENT` |
| `prioritize_requirements` | `REQUIREMENTS.TOOL_PRIORITIZE_REQUIREMENTS` |
| `get_requirements_summary` | `REQUIREMENTS.TOOL_GET_REQUIREMENTS_SUMMARY` |
| `log_step`, `submit_handoff` | `CONTROL.TOOL_LOG_STEP`, `CONTROL.TOOL_SUBMIT_HANDOFF` |

## Folder Structure

    01-requirements-agent/
    ‚îú‚îÄ‚îÄ README.md
    ‚îú‚îÄ‚îÄ SKILL.md
    ‚îî‚îÄ‚îÄ references/
        ‚îú‚îÄ‚îÄ requirements-agent-specification.md
        ‚îú‚îÄ‚îÄ requirements-data-model.md
        ‚îú‚îÄ‚îÄ requirements-extraction-prioritization.md
        ‚îú‚îÄ‚îÄ requirements-governance-lineage.md
        ‚îú‚îÄ‚îÄ requirements-intake-indexing.md
        ‚îú‚îÄ‚îÄ requirements-review-screen.md
        ‚îî‚îÄ‚îÄ requirements-validation-handoff.md

## Prerequisites

- The platform is deployed (`00-platform/orchestration`).
- `AI_COMPLETE`, `AI_PARSE_DOCUMENT` and Cortex Search are available, and `LLM_MODEL` is set.
- Business objectives exist for the project (`SP_ADD_OBJECTIVE`).
- Intake is uploaded under the project's stage folder or loaded as tickets.

## Outputs

- Versioned functional and data requirements, each with source citations
- Findings with severity and clarification questions for the next client session
- Priority ranks with a stored rationale
- Lead Validator decisions and a numbered, signed-off baseline
- `V_APPROVED_REQUIREMENTS` for Discovery and later segments

## Human Accountability

The agent prepares and recommends. Only the Lead Validator approves, and contradictions and untestable statements block approval until a human resolves them. The agent's role cannot write to the decision tables.
*
Å»ÄŸ d9850b43573d0bcb9b64d4170753a135
§
z.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-extraction-prioritization.md˘---
name: requirements-extraction-prioritization
description: This skill defines how the Requirements Agent extracts cited functional and data requirements, detects conflicts, duplicates, ambiguity and gaps, performs its own objective coverage analysis, and ranks requirements through the extract_requirements, detect_findings, add_finding, revise_requirement, and prioritize_requirements tools. Use this skill for any task involving the extraction contract, finding types and severities, clarification questions, revision runs, or prioritization weights.
---

# Requirements Extraction and Prioritization

## Overview

This skill covers the Act phase. Deterministic tools give complete coverage of the intake; the agent's own reasoning adds the judgement a business analyst would apply, such as whether each objective is really supported.

## When to Use

- Change the extraction prompt or contract.
- Understand why a finding was raised or why it blocks approval.
- Recalibrate ranking.
- Handle reviewer comments in a REVISION run.

## Instructions

1. `extract_requirements` sends unprocessed chunks to `AI_COMPLETE`, one document at a time in batches of `EXTRACTION_BATCH_CHUNKS`, with this contract:

        {"requirements": [{"type": "FUNCTIONAL | DATA", "statement": "The system must ...",
          "acceptance_criteria": null, "objective_id": null, "is_mandatory": false,
          "is_testable": true, "source_chunk_ids": ["DOC-...-C0001"], "confidence": 0.8}]}

    It rejects items with an invalid type, an empty statement, or no citation from the batch. It drops objective ids that do not exist. A batch that fails twice becomes a GAP finding asking for manual review. The agent calls the tool again while `remaining_batches > 0`.

2. `detect_findings` adds:

    | Finding | Severity | Raised by |
    | --- | --- | --- |
    | `MISSING_ACCEPTANCE_CRITERIA` | WARNING | rule |
    | `NO_OBJECTIVE_LINK` | WARNING | rule |
    | `AMBIGUOUS` (not testable) | BLOCKING | rule |
    | `GAP` (objective with no requirement) | WARNING | rule |
    | `DUPLICATE` (links a proposed primary) | WARNING | AI |
    | `CONTRADICTION` (keeps both sides) | BLOCKING | AI |
    | `GAP` (missing data-platform need) | WARNING | AI |

    It also sets `DEPENDENCY_FACTOR` for requirements that enable others. Each finding carries a clarification question for the next client session where one makes sense. Open duplicates are never re-raised.

3. The agent then searches intake per objective and records real gaps with `add_finding`, with its own questions.
4. `prioritize_requirements` scores every current, non-rejected requirement:

        SCORE = (W_OBJECTIVE * OBJECTIVE_WEIGHT + W_MANDATE * IS_MANDATORY + W_DEPENDENCY * DEPENDENCY_FACTOR) * 100

    Weights come from `DECISIONS.REQ_SCORING_CONFIG` (project row first, then `'*'`, default 0.50/0.30/0.20). A rationale string is stored, and DRAFT moves to IN_REVIEW.

5. In REVISION runs, `revise_requirement` creates a new DRAFT version. An undecided previous draft is marked SUPERSEDED. An approved version stays in the baseline until the new one is decided.

## Coding Conventions

- Never invent acceptance criteria, owners or objectives; null is the honest answer.
- Treat confidence as a review signal, never as approval.
- Keep model name and `PROMPT_VERSION` on every row; bump the version when the prompt changes.
- Only the Lead Validator changes weights (`SP_SET_SCORING_WEIGHTS`).
*
Å»ÄŸ 67c5f13bfa0db57bf6164f91614fd991
… 
n.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-review-screen.md™---
name: requirements-review-screen
description: This skill defines the Requirements Agent's pages in the shared review app under screen key requirements_review, covering project setup for objectives, intake upload, and tickets, the requirement-by-requirement review with finding resolution and client questions, and scoring weight settings. Use this skill for any task involving building or changing screens/requirements_review.py.
---

# Requirements Review Screen

## Overview

Screen key `requirements_review`. It follows `00-platform/review-app/references/review-app-screen-contract.md`. This is where the client's unclear needs become an agreed baseline: the owner works through requirements and findings, takes the open questions to the next client session, and sends the agent back with MODIFY until the understanding is right.

## When to Use

- Build or change `screens/requirements_review.py`.
- Explain the requirements review flow to reviewers.

## Instructions

1. **`render_setup(conn, project_id)`**
    - **Objectives:** text plus a weight slider (0 to 1), added with `REQUIREMENTS.SP_ADD_OBJECTIVE(PROJECT_ID, OBJECTIVE_TEXT, OBJECTIVE_WEIGHT)`. List existing objectives from `REQUIREMENTS.BUSINESS_OBJECTIVE`.
    - **Intake upload:**
        - pick a type (transcripts, notes, tickets, policies or other) and upload files;
        - write each with `session.file.put_stream` to `@REQUIREMENTS.INTAKE_STAGE/<PROJECT_ID>/<type>/<file name>`, with `auto_compress=False`;
        - list uploaded files from `DIRECTORY(@REQUIREMENTS.INTAKE_STAGE)` filtered by the project prefix.
    - **Tickets:** id, title, body and author, saved with `REQUIREMENTS.SP_ADD_TICKET`.
    - Warn when the project has no objectives or no intake: the agent would hand off BLOCKED.
2. **`render_review(conn, project_id, handoff)`**
    - **Summary bar** from the payload: totals by type, open findings by type, failed documents, and reviewer comments addressed (on revisions).
    - **Blocking findings first:** list open BLOCKING findings from `REQUIREMENTS.V_FINDING_STATUS` (contradictions and untestable statements). For contradictions, show both requirements side by side. Each has a resolution text box that calls `REQUIREMENTS.SP_RESOLVE_FINDING(FINDING_ID, RESOLUTION)`.
    - **Requirements table** from `REQUIREMENTS.V_REVIEW_QUEUE`:
        - columns: rank, id, type, statement, acceptance criteria, objective, confidence, sources and open findings;
        - filters for type, has-findings and confidence;
        - paginated.
    - **Per requirement**, all through `REQUIREMENTS.SP_DECIDE_REQUIREMENT(REQUIREMENT_ID, DECISION, REASON, FINAL_STATEMENT, FINAL_ACCEPTANCE_CRITERIA)`:
        - Approve;
        - Edit, with an editable statement and criteria and a required reason;
        - Reject, with a required reason.

      If the procedure returns BLOCKED, show the blocking findings it lists.
    - **Source view:** expand a requirement to see its cited chunks from `V_REQUIREMENT_TRACE` and the intake text (masking applies).
    - **Client questions:** all open `CLARIFICATION_QUESTION` values, grouped by blocking and warning, with copy and download as a text file for the next discovery session.
    - **Decided so far:** requirements already decided, with the decider and reason.
    - **Ready to approve:** 0 undecided requirements, at least 1 approved, and every approved requirement has a source. Show counts for each.
3. **`render_settings(conn, project_id)`**
    - Current weights from `DECISIONS.REQ_SCORING_CONFIG` (the project row, else `'*'`).
    - Edit with `REQUIREMENTS.SP_SET_SCORING_WEIGHTS(PROJECT_ID, W_OBJECTIVE, W_MANDATE, W_DEPENDENCY)`; the weights must add up to 1. Note that new weights apply on the next agent run.

## Coding Conventions

- Offer no bulk "approve all": each requirement is a deliberate decision.
- Never show more intake text than the cited chunk.
- Show the baseline version created after the stage is approved (`DECISIONS.REQUIREMENT_BASELINE`).
*
Å»ÄŸ 4a17a06655909f76e56ce70c9313cf2a
⁄
s.snowflake/cortex/skills/01-discover-and-assess/01-requirements-agent/references/requirements-validation-handoff.md∂---
name: requirements-validation-handoff
description: This skill defines how the Requirements Agent submits its draft baseline through submit_handoff, how the Lead Validator records approve, edit, and reject decisions and resolves findings, and how the approval gate publishes a numbered baseline for downstream agents. Use this skill for any task involving the requirements handoff payload, review queues, decision procedures, MODIFY loops for unclear client requirements, baseline sign-off, or downstream release.
---

# Requirements Validation and Handoff

## Overview

This skill covers the Hand-off phase. The agent ends every run with exactly one `submit_handoff`. The Lead Validator works at two levels: each requirement, then the handoff as a whole.

## When to Use

- Build the app's review screens.
- Decide requirements or resolve findings.
- Send the agent back with comments when the client's needs are still unclear.
- Release the approved baseline to Discovery.

## Instructions

1. The handoff payload contains `requirements_total`, `by_type`, `top_priorities`, `open_findings_by_type`, `blocking_findings`, `failed_documents`, `reviewer_comments_addressed` (revisions) and `recommended_next_step`. `open_questions_json` holds the clarification questions for the client.
2. Show reviewers `REQUIREMENTS.V_REVIEW_QUEUE`, ordered by open contradictions and then rank. Each row includes its sources and open findings.
3. Resolve blocking findings, then decide each requirement:

        CALL <AGENT_DB>.REQUIREMENTS.SP_RESOLVE_FINDING('<FINDING_ID>', 'Client chose daily refresh');
        CALL <AGENT_DB>.REQUIREMENTS.SP_DECIDE_REQUIREMENT('<REQ_ID>', 'APPROVE');
        CALL <AGENT_DB>.REQUIREMENTS.SP_DECIDE_REQUIREMENT('<REQ_ID>', 'EDIT', 'Reason', 'New wording', 'New criteria');
        CALL <AGENT_DB>.REQUIREMENTS.SP_DECIDE_REQUIREMENT('<REQ_ID>', 'REJECT', 'Out of scope');

4. Decide the handoff:
    - **MODIFY** with comments when the understanding is not right yet. The agent reruns on its thread, sees earlier turns, and answers each comment. Use this loop between client discovery sessions.
    - **APPROVE** runs `SP_GATE_REQUIREMENTS`. It blocks while any current requirement is undecided, if nothing is approved, or if an approved item has no source lineage. On success it writes baseline vN to `DECISIONS.REQUIREMENT_BASELINE` and queues Discovery.
    - **REJECT** puts the project ON_HOLD.

5. Downstream agents use `REQUIREMENTS.V_APPROVED_REQUIREMENTS` and reference the baseline version.
6. After a scope change, call `CONTROL.SP_REOPEN_AGENT`. The agent creates new draft versions, and downstream approvals become SUPERSEDED until the new baseline is approved.

## Coding Conventions

- Decisions are append-only and need a reason for EDIT and REJECT.
- The agent's role cannot write to `DECISIONS`; approval is enforced by grants, not by the prompt.
- Sign-off with the client happens outside Snowflake; record the outcome as the Lead Validator's decision.
*
Å»ÄŸ 5532cf45b35fef04f3028190b3dc055b
ø
L.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/README.md¬# Discovery Agent

**Segment 1: Discover & Assess ¬∑ Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT`**

The Discovery Agent maps the client's systems, assets and dependencies, and checks them against the approved requirements. It runs a full sweep on its own and stops at the Lead Validator, who confirms scope before Data Assessment starts.

## How It Works

| Phase | What the agent does | Tools |
| --- | --- | --- |
| Sense | Starts or resumes a sweep; snapshots each source's metadata | `start_sweep`, `extract_source_metadata` |
| Act | Detects changes, catalogs assets, maps lineage, checks requirement coverage, traces blast radius | `catalog_assets`, `map_dependencies`, `search_catalog`, `add_finding`, `trace_impact` |
| Hand off | Generates every decision the Lead Validator must make, with recommendations and priority | `build_review_package`, `submit_handoff` |

## Source Types

| Connection method | How metadata arrives |
| --- | --- |
| `SNOWFLAKE_NATIVE` | Read live from `<DB>.INFORMATION_SCHEMA`; lineage from `ACCOUNT_USAGE.OBJECT_DEPENDENCIES` and `ACCESS_HISTORY` |
| `OPENFLOW_LANDED` | An Openflow flow writes to `DISCOVERY.METADATA_LANDING` and `DEPENDENCY_LANDING` |
| `MANUAL_EXPORT` | An approved export is loaded into the same landing tables |

## Findings

| Type | Recommendation examples |
| --- | --- |
| `SCOPE` (one per asset) | IN_SCOPE, LIKELY_OUT_OF_SCOPE (backup/temp names), INVESTIGATE (no deps, no usage) |
| `REMOVAL` | RETIRE (confirm the asset is really gone) |
| `ORPHAN_CANDIDATE` | INVESTIGATE |
| `UNDOCUMENTED`, `UNRESOLVED_DEPENDENCY`, `PARTIAL_COVERAGE` | ACKNOWLEDGE, REGISTER_SOURCE, OBTAIN_ACCESS |
| `CIRCULAR_DEPENDENCY` | INVESTIGATE |
| `REQUIREMENT_COVERAGE_GAP` (agent reasoning) | REGISTER_SOURCE |

## Folder Structure

    02-discovery-agent/
    ‚îú‚îÄ‚îÄ README.md
    ‚îú‚îÄ‚îÄ SKILL.md
    ‚îî‚îÄ‚îÄ references/
        ‚îú‚îÄ‚îÄ discovery-agent-specification.md
        ‚îú‚îÄ‚îÄ discovery-asset-cataloging.md
        ‚îú‚îÄ‚îÄ discovery-data-model.md
        ‚îú‚îÄ‚îÄ discovery-dependency-mapping.md
        ‚îú‚îÄ‚îÄ discovery-review-screen.md
        ‚îú‚îÄ‚îÄ discovery-source-metadata-extraction.md
        ‚îî‚îÄ‚îÄ discovery-validation-handoff.md

## Prerequisites

- Platform orchestration deployed; Requirements stage approved or skipped.
- Sources registered with owner-approved access; `FW_AGENT_SERVICE` granted read on Snowflake source databases.
- For lineage and usage evidence: `SNOWFLAKE.OBJECT_VIEWER` and `GOVERNANCE_VIEWER` (Enterprise edition for `ACCESS_HISTORY`).
- For non-Snowflake sources: an Openflow flow or export that fills the landing tables.

## Outputs

- Versioned metadata snapshots and per-sweep change sets
- Governed catalog with documentation, verification and evidence
- Dependency graph with evidence type and confidence, plus unresolved references
- Review package and Lead Validator decisions; `V_CONFIRMED_SCOPE` for Data Assessment

## Human Accountability

The agent recommends scope, retirements and orphan status. It cannot confirm any of them. Only the Lead Validator's decisions release assets downstream.
*
Å»ÄŸ 5053b47142edd03e4ddfc03df9265a01
‘
k.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-asset-cataloging.md∏---
name: discovery-asset-cataloging
description: This skill defines how the Discovery Agent classifies changes between sweeps and upserts governed catalog records with documentation, ownership, verification, confidence, and evidence through the catalog_assets and search_catalog tools. Use this skill for any task involving the discovered asset inventory, NEW/CHANGED/REMOVED/UNVERIFIED changes, ownership handling, or keyword checks of requirement coverage.
---

# Discovery Asset Cataloging

## Overview

This skill covers the catalog part of the Act phase. `catalog_assets` turns snapshots into a consistent inventory that architects, migration leads and later agents can trust.

## When to Use

- Explain why an asset is NEW, CHANGED, REMOVAL_PENDING_REVIEW or UNVERIFIED.
- Check documentation and ownership coverage.
- Find whether required data was discovered.

## Instructions

1. `catalog_assets` refuses to run while any source is PENDING or RUNNING.
2. For each extracted source, it compares this sweep's snapshot with the last COMPLETED sweep for that source and writes `ASSET_CHANGE`. REMOVED is only trusted when this sweep's extraction was COMPLETED.
3. It MERGEs into `DISCOVERED_ASSET`:
    - `ASSET_ID = 'AST-' || UPPER(MD5(source | type | qualified name))`
    - `IS_DOCUMENTED` when a comment or description exists
    - `CONFIDENCE_LEVEL` HIGH for INFORMATION_SCHEMA, MEDIUM for landed metadata
    - evidence: extraction method, hash, sweep, owner role, volatile stats
    - owners from the source registry, and only while the catalog value is still `UNKNOWN`
4. Removed assets become `REMOVAL_PENDING_REVIEW`. They are retired only when the Lead Validator confirms the REMOVAL finding.
5. Assets of FAILED or SKIPPED sources become `UNVERIFIED` and stay in the inventory.
6. `search_catalog(project_id, keyword)` matches names, descriptions and column names. The agent uses it to compare approved data requirements with what exists, and records `REQUIREMENT_COVERAGE_GAP` findings when nothing matches.

## Coding Conventions

- Upsert with MERGE and deterministic IDs.
- Preserve source-native names and attributes.
- Never overwrite a human-confirmed owner with an extracted value.
- Apply Horizon scope tags to client objects only if the client approves (`APPLY TAG`); scope decisions already live in `DECISIONS.DISCOVERY_DECISION`.
*
Å»ÄŸ 50b12cbd0a3c2b3bdf166b2fd61bbca6
â>
e.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-data-model.mdÛ<---
name: discovery-data-model
description: This skill defines every table, view, policy, and seed row the Discovery Agent needs, as the contract Cortex Code builds from. Use this skill for any task involving creating, changing, or querying the Discovery Agent's working tables, human decision tables, or downstream views.
---

# Discovery Agent Data Model

## Overview

Cortex Code first creates the agent's working schema with the standard agent-schema grant pattern from the platform environment setup, then creates these objects in `<AGENT_DB>` with `CREATE ... IF NOT EXISTS`, running as `FW_ADMIN`. Working tables go in the agent's own schema, where `FW_AGENT_SERVICE` has full DML. Human-owned tables go in `DECISIONS`, where the agent role can only read and `FW_LEAD_VALIDATOR` can only insert. That split is what keeps approval in human hands.

## When to Use

- Generate or review the DDL for this agent.
- Add a column or view without breaking the contracts other agents read.
- Write queries for the app or for audits.

## Tables

**`DISCOVERY.SOURCE_SYSTEM`**

    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_NAME VARCHAR NOT NULL
    TECHNOLOGY VARCHAR NOT NULL  -- SNOWFLAKE, ORACLE, SQL_SERVER, TERADATA, SAP, INFORMATICA, SSIS, AIRFLOW, CONTROL_M, FILES, API ...
    ENVIRONMENT VARCHAR DEFAULT 'PROD'
    CONNECTION_METHOD VARCHAR NOT NULL  -- SNOWFLAKE_NATIVE | OPENFLOW_LANDED | MANUAL_EXPORT
    SNOWFLAKE_DATABASE VARCHAR  -- required for SNOWFLAKE_NATIVE
    SCHEMA_FILTER VARCHAR DEFAULT '%'  -- LIKE pattern for SNOWFLAKE_NATIVE
    BUSINESS_OWNER VARCHAR DEFAULT 'UNKNOWN'
    TECHNICAL_OWNER VARCHAR DEFAULT 'UNKNOWN'
    SWEEP_FREQUENCY VARCHAR DEFAULT 'ON_DEMAND'
    ACCESS_APPROVED BOOLEAN DEFAULT FALSE  -- source owner approved read-only metadata access
    IS_ACTIVE BOOLEAN DEFAULT TRUE
    REGISTERED_BY VARCHAR DEFAULT CURRENT_USER()
    REGISTERED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (SOURCE_SYSTEM_ID)

**`DISCOVERY.METADATA_LANDING`**

    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    ASSET_TYPE VARCHAR NOT NULL
    ASSET_QUALIFIED_NAME VARCHAR NOT NULL
    ATTRIBUTES VARIANT
    EXTRACTION_METHOD VARCHAR NOT NULL
    LANDED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DISCOVERY.DEPENDENCY_LANDING`**

    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    UPSTREAM_QUALIFIED_NAME VARCHAR NOT NULL
    DOWNSTREAM_QUALIFIED_NAME VARCHAR NOT NULL
    DEPENDENCY_TYPE VARCHAR NOT NULL  -- READS | WRITES | CALLS | TRIGGERS | FEEDS
    EVIDENCE VARIANT
    LANDED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DISCOVERY.DISCOVERY_SWEEP`**

    SWEEP_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    RUN_ID VARCHAR NOT NULL
    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    SWEEP_PHASE VARCHAR NOT NULL
    SWEEP_STATUS VARCHAR NOT NULL
    STARTED_AT TIMESTAMP_NTZ
    COMPLETED_AT TIMESTAMP_NTZ
    ERROR_DETAIL VARCHAR
    PRIMARY KEY (SWEEP_ID, SOURCE_SYSTEM_ID, SWEEP_PHASE)

**`DISCOVERY.SOURCE_METADATA_SNAPSHOT`**

    SWEEP_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    ASSET_TYPE VARCHAR NOT NULL
    ASSET_QUALIFIED_NAME VARCHAR NOT NULL
    ATTRIBUTES VARIANT
    VOLATILE_ATTRIBUTES VARIANT
    ATTRIBUTES_HASH VARCHAR NOT NULL
    EXTRACTION_METHOD VARCHAR NOT NULL
    CAPTURED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DISCOVERY.ASSET_CHANGE`**

    SWEEP_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    ASSET_ID VARCHAR NOT NULL
    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    ASSET_TYPE VARCHAR NOT NULL
    ASSET_QUALIFIED_NAME VARCHAR NOT NULL
    CHANGE_TYPE VARCHAR NOT NULL -- NEW | CHANGED | REMOVED | UNVERIFIED

**`DISCOVERY.DISCOVERED_ASSET`**

    ASSET_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_SYSTEM_ID VARCHAR NOT NULL
    ASSET_TYPE VARCHAR NOT NULL  -- DATABASE | SCHEMA | TABLE | VIEW | PROCEDURE | JOB | INTERFACE | FILE | REPORT
    ASSET_QUALIFIED_NAME VARCHAR NOT NULL
    DESCRIPTION VARCHAR
    BUSINESS_OWNER VARCHAR DEFAULT 'UNKNOWN'
    TECHNICAL_OWNER VARCHAR DEFAULT 'UNKNOWN'
    LIFECYCLE_STATUS VARCHAR DEFAULT 'ACTIVE'  -- ACTIVE | REMOVAL_PENDING_REVIEW
    VERIFICATION_STATUS VARCHAR DEFAULT 'VERIFIED'  -- VERIFIED | UNVERIFIED
    IS_DOCUMENTED BOOLEAN DEFAULT FALSE
    CONFIDENCE_LEVEL VARCHAR NOT NULL  -- HIGH | MEDIUM | LOW
    EVIDENCE VARIANT
    FIRST_SEEN_SWEEP_ID VARCHAR NOT NULL
    LAST_SEEN_SWEEP_ID VARCHAR NOT NULL
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (ASSET_ID)

**`DISCOVERY.ASSET_DEPENDENCY`**

    PROJECT_ID VARCHAR NOT NULL
    UPSTREAM_ASSET_ID VARCHAR NOT NULL
    DOWNSTREAM_ASSET_ID VARCHAR NOT NULL
    DEPENDENCY_TYPE VARCHAR NOT NULL
    EVIDENCE_TYPE VARCHAR NOT NULL  -- SNOWFLAKE_OBJECT_DEPENDENCIES | ACCESS_HISTORY_WRITE | LANDED_METADATA
    CONFIDENCE_LEVEL VARCHAR NOT NULL
    EVIDENCE VARIANT
    LAST_SEEN_SWEEP_ID VARCHAR NOT NULL
    IS_CURRENT BOOLEAN DEFAULT TRUE
    PRIMARY KEY (UPSTREAM_ASSET_ID, DOWNSTREAM_ASSET_ID, DEPENDENCY_TYPE)

**`DISCOVERY.DEPENDENCY_EXCEPTION`**

    SWEEP_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SOURCE_SYSTEM_ID VARCHAR
    REFERENCE_TEXT VARCHAR NOT NULL
    REASON VARCHAR NOT NULL
    EVIDENCE VARIANT
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()

**`DISCOVERY.DISCOVERY_FINDING`**

    FINDING_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    PROJECT_ID VARCHAR NOT NULL
    SWEEP_ID VARCHAR NOT NULL
    RUN_ID VARCHAR NOT NULL
    ASSET_ID VARCHAR
    SOURCE_SYSTEM_ID VARCHAR
    FINDING_TYPE VARCHAR NOT NULL  -- SCOPE | REMOVAL | ORPHAN_CANDIDATE | UNDOCUMENTED | UNRESOLVED_DEPENDENCY | CIRCULAR_DEPENDENCY | PARTIAL_COVERAGE | REQUIREMENT_COVERAGE_GAP | OTHER
    PRIORITY_SCORE NUMBER(5,1) DEFAULT 0
    AGENT_SUMMARY VARCHAR NOT NULL
    RECOMMENDATION VARCHAR  -- IN_SCOPE | LIKELY_OUT_OF_SCOPE | INVESTIGATE | RETIRE | ACKNOWLEDGE | OBTAIN_ACCESS | REGISTER_SOURCE
    EVIDENCE VARIANT
    RAISED_BY VARCHAR NOT NULL  -- AGENT_RULE | AGENT_REASONING
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE()
    PRIMARY KEY (FINDING_ID)

**`DECISIONS.DISCOVERY_DECISION`**

    DECISION_ID VARCHAR NOT NULL DEFAULT UUID_STRING()
    FINDING_ID VARCHAR NOT NULL
    PROJECT_ID VARCHAR NOT NULL
    SWEEP_ID VARCHAR NOT NULL
    ASSET_ID VARCHAR
    FINDING_TYPE VARCHAR NOT NULL
    DECISION_STATUS VARCHAR NOT NULL  -- CONFIRMED | REJECTED | DISPUTED | NEEDS_MORE_EVIDENCE
    DECISION_RATIONALE VARCHAR NOT NULL
    DECIDED_BY VARCHAR NOT NULL DEFAULT CURRENT_USER()
    DECIDED_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE()
    PRIMARY KEY (DECISION_ID)

## Views, Services and Policies

- `V_FINDING_STATUS`: each finding plus its latest decision; `DECISION_STATUS` = PENDING when undecided.
- `V_CONFIRMED_SCOPE` (downstream contract): the latest SCOPE decision per asset where it is CONFIRMED, joined to `DISCOVERED_ASSET` and `SOURCE_SYSTEM`. Exposes PROJECT_ID, ASSET_ID, SOURCE_SYSTEM_ID, SOURCE_NAME, TECHNOLOGY, CONNECTION_METHOD, ASSET_TYPE, ASSET_QUALIFIED_NAME, owners, SWEEP_ID, DECIDED_BY, DECIDED_AT.
- `V_SWEEP_COVERAGE`: one row per sweep and source for the EXTRACT phase, with status and error.
- Asset ID rule: `'AST-' || UPPER(MD5(SOURCE_SYSTEM_ID || '|' || ASSET_TYPE || '|' || ASSET_QUALIFIED_NAME))`.
- Sweep phases: one EXTRACT row per source, plus CATALOG, DEPENDENCIES and PACKAGE rows with `SOURCE_SYSTEM_ID = '*'`. Statuses: PENDING, RUNNING, COMPLETED, PARTIAL, FAILED, SKIPPED.

## Coding Conventions

- Use `TIMESTAMP_NTZ` in UTC (`SYSDATE()`); uppercase identifiers; fully qualified names.
- Make DDL rerun-safe: `IF NOT EXISTS`, `CREATE OR REPLACE VIEW`, MERGE for seeds, `FORCE` when setting masking policies.
- Keep decision tables append-only; never grant UPDATE or DELETE on them.
- Never rename a column used by a downstream view without updating every reader.
*
Å»ÄŸ 034e0b856e9fa7298c30b44858c1573d
«
m.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-dependency-mapping.md©---
name: discovery-dependency-mapping
description: This skill defines how the Discovery Agent builds the dependency graph from Snowflake OBJECT_DEPENDENCIES, ACCESS_HISTORY write lineage, and landed dependency metadata, keeps unresolved references as exceptions, and traces impact, cycles, and orphans through the map_dependencies and trace_impact tools. Use this skill for any task involving lineage evidence, blast radius, circular dependencies, orphan detection, or missing upstream sources.
---

# Discovery Dependency Mapping

## Overview

This skill covers the lineage part of the Act phase. Only cataloged assets are linked. Anything else stays visible as an exception, because a reference to an uncataloged object often means a source is missing from scope.

## When to Use

- Understand where an edge came from and how confident it is.
- Find the blast radius of an asset.
- Explain an orphan or unresolved-dependency finding.

## Instructions

1. `map_dependencies` runs after `catalog_assets` and collects evidence per extracted source:

    | Evidence type | Source | Confidence |
    | --- | --- | --- |
    | `SNOWFLAKE_OBJECT_DEPENDENCIES` | `ACCOUNT_USAGE.OBJECT_DEPENDENCIES` (views, references) | HIGH |
    | `ACCESS_HISTORY_WRITE` | `ACCOUNT_USAGE.ACCESS_HISTORY`, last 30 days of writes | MEDIUM |
    | `LANDED_METADATA` | `DISCOVERY.DEPENDENCY_LANDING` | MEDIUM |

2. Edges resolve by qualified name to catalog assets of the project and MERGE into `ASSET_DEPENDENCY`. Unmatched references go to `DEPENDENCY_EXCEPTION`.
3. For fully extracted sources, edges not seen in this sweep become `IS_CURRENT = FALSE`.
4. If an evidence source is unavailable (edition, privileges), the phase is PARTIAL and the warning is returned. `ACCOUNT_USAGE` can lag up to 3 hours.
5. `trace_impact(asset_id, direction, max_depth)` walks the graph with cycle protection and a depth limit of 20 or less.
6. `build_review_package` uses the graph for:
    - **Priority:** 10 points per downstream dependent and 5 per upstream dependency.
    - **Orphans:** an asset is flagged only when it has no current edges and no access in `USAGE_LOOKBACK_DAYS`. Without usage evidence nothing is labelled an orphan.
    - **Cycles:** depth-first search over current edges, up to 20 cycles.

## Coding Conventions

- Upstream feeds downstream, consistently.
- Store evidence for every edge; never guess relationships.
- Treat orphan status as a finding; retirement needs human review.
*
Å»ÄŸ c33e62679df7bb30835c40bc546ce820
Ω
h.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-review-screen.md§---
name: discovery-review-screen
description: This skill defines the Discovery Agent's pages in the shared review app under screen key scope_review, covering source registration and access approval during project setup, the scope and findings review with bulk and single decisions, coverage, and impact views. Use this skill for any task involving building or changing screens/scope_review.py.
---

# Scope Review Screen

## Overview

Screen key `scope_review`. It follows the platform screen contract. The owner confirms what is in scope, using the agent's recommendations, coverage and lineage as evidence.

## When to Use

- Build or change `screens/scope_review.py`.
- Explain scope review to reviewers.

## Instructions

1. **`render_setup(conn, project_id)`**
    - **Register a source:**
        - fields for name, technology, connection method, Snowflake database and schema filter (native only), business and technical owner, environment, and access approved;
        - saved with `DISCOVERY.SP_REGISTER_SOURCE(...)`, using the argument order from the agent specification.
    - **Registered sources** from `DISCOVERY.SOURCE_SYSTEM`, with an access toggle that calls `DISCOVERY.SP_SET_SOURCE_ACCESS(SOURCE_SYSTEM_ID, ACCESS_APPROVED)`.
    - Explain that non-Snowflake sources need an Openflow flow or export to land metadata first.
2. **`render_review(conn, project_id, handoff)`**
    - Find the sweep: `PAYLOAD:sweep_id`, else the PACKAGE row for the handoff's RUN_ID in `DISCOVERY.DISCOVERY_SWEEP`.
    - **Coverage banner** from `DISCOVERY.V_SWEEP_COVERAGE`: each source's status. Anything not COMPLETED is shown in red with its error.
    - **Inventory and changes:** counts by source and asset type, and NEW, CHANGED, REMOVED and UNVERIFIED counts from the payload.
    - **Findings** from `DISCOVERY.V_FINDING_STATUS` for the sweep:
        - grouped by type, then recommendation, ordered by priority;
        - columns: summary, recommendation (labelled "Agent recommends"), priority, evidence (collapsed) and decision status.
    - **Bulk decision bar** per type and recommendation group: a decision status and a required rationale, then `DISCOVERY.SP_DECIDE_DISCOVERY_BULK(SWEEP_ID, FINDING_TYPE, RECOMMENDATION, DECISION_STATUS, RATIONALE)`.
    - **Single decision** per finding: `DISCOVERY.SP_DECIDE_DISCOVERY_FINDING(FINDING_ID, DECISION_STATUS, RATIONALE)`, where the status is CONFIRMED, REJECTED, DISPUTED or NEEDS_MORE_EVIDENCE.
    - **Impact view:** select an asset to list its downstream and upstream assets. Call `DISCOVERY.TOOL_TRACE_IMPACT(ASSET_ID, DIRECTION, MAX_DEPTH)`, which is read-only and runs as the viewer.
    - **Requirement coverage:** list REQUIREMENT_COVERAGE_GAP findings next to the requirement text from `REQUIREMENTS.V_APPROVED_REQUIREMENTS`.
    - **Ready to approve:**
        - 0 findings PENDING;
        - 0 findings DISPUTED or NEEDS_MORE_EVIDENCE (otherwise suggest Modify);
        - at least 1 asset confirmed in scope.
3. **`render_settings(conn, project_id)`**: the source registry and access toggles, the same as setup, for changes mid-project.

## Coding Conventions

- Bulk actions show how many findings they will affect before running.
- Keep REMOVAL and ORPHAN findings visually distinct: confirming them means retiring an asset.
- Never show business records; only metadata from the catalog.
*
Å»ÄŸ 7a1c74b456c40ada478cead59900fd8f
Ä
u.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-source-metadata-extraction.md⁄---
name: discovery-source-metadata-extraction
description: This skill defines how the Discovery Agent starts or resumes sweeps and captures versioned metadata snapshots per source through the start_sweep and extract_source_metadata tools, reading Snowflake INFORMATION_SCHEMA or Openflow-landed metadata. Use this skill for any task involving source registration, metadata access approval, sweep resume, snapshot contents, change hashing, or extraction failures for Snowflake, Oracle, SQL Server, Teradata, SAP, Informatica, SSIS, Airflow, or Control-M sources.
---

# Discovery Source Metadata Extraction

## Overview

This skill covers the Sense phase. Each sweep has one EXTRACT row per source plus CATALOG, DEPENDENCIES and PACKAGE rows in `DISCOVERY.DISCOVERY_SWEEP`. Each phase's status lets a later run resume exactly where the last one stopped.

## When to Use

- Register a source or change its access approval.
- Connect a non-Snowflake platform through Openflow.
- Investigate a SKIPPED, FAILED or PARTIAL source.

## Instructions

1. `start_sweep` reuses the latest sweep whose PACKAGE phase is not finished and resets any RUNNING phase. Otherwise it creates `SWP-...` with every active source PENDING. It returns `NO_SOURCES` if nothing is registered, and the agent then submits a BLOCKED handoff.
2. `extract_source_metadata` per source:
    - SKIPPED with a reason when `ACCESS_APPROVED` is false.
    - `SNOWFLAKE_NATIVE`: inserts SCHEMA, TABLE/VIEW (with columns and view definition) and PROCEDURE assets from `<DB>.INFORMATION_SCHEMA`, filtered by `SCHEMA_FILTER`.
    - Landed sources: the latest row per asset from `METADATA_LANDING`. FAILED when nothing has landed.
    - Reruns delete and replace that source's snapshot for the same sweep.
    - Status is COMPLETED, PARTIAL (some queries failed) or FAILED (nothing captured), with the error stored.
3. Openflow or export contract for landed sources:

        INSERT INTO <AGENT_DB>.DISCOVERY.METADATA_LANDING
            (SOURCE_SYSTEM_ID, ASSET_TYPE, ASSET_QUALIFIED_NAME, ATTRIBUTES, EXTRACTION_METHOD)
        SELECT '<SOURCE_ID>', 'TABLE', 'BILLING.INVOICE',
               PARSE_JSON('{"comment":"Invoices","columns":[...],"volatile":{"row_count":120000}}'),
               'OPENFLOW_ORACLE_METADATA';

4. The change hash is `SHA2(TO_JSON(attributes))`. Volatile values sit in `VOLATILE_ATTRIBUTES` (native) or under `ATTRIBUTES:volatile` (landed) and are excluded from the hash.

## Coding Conventions

- Metadata only; never land business records for discovery.
- Snowflake database names must be plain identifiers; they are validated before use.
- Keep credentials in Openflow secret management, never in landing rows or prompts.
- Never report a SKIPPED, FAILED or PARTIAL source as discovered.
*
Å»ÄŸ 39eaeaac093d9b9980b826f9dcc9dfca
œ
m.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/references/discovery-validation-handoff.md±---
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

   Priority is `LEAST(100, 10 √ó downstream + 5 √ó upstream + 10 if NEW + 5 if TABLE)`. Other findings use fixed priorities:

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
*
Å»ÄŸ 8cd64f72375fca4de7060533f52b3a91
≈
R.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/README.md¬# Data Assessment Agent

**Segment 1: Discover & Assess ¬∑ Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT`**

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
| Completeness | 100 ‚àí average null % over required columns (all columns if not configured) |
| Consistency | % of checked records passing key, format, accepted-value and referential checks |
| Volume | 100 in range, 50 out of range, 0 empty (non-empty check if no range is set) |
| Readiness | 0.45 √ó completeness + 0.45 √ó consistency + 0.10 √ó volume |
| Band | NOT_READY < 60 ‚â§ CONDITIONAL < 85 ‚â§ READY; HIGH risk caps at CONDITIONAL; any failed stage or missing dimension is NOT_READY |
| Risk | HIGH for IDENTIFIER, SENSITIVE or UNKNOWN; MEDIUM for QUASI_IDENTIFIER; else LOW |

## Folder Structure

    03-data-assessment-agent/
    ‚îú‚îÄ‚îÄ README.md
    ‚îú‚îÄ‚îÄ SKILL.md
    ‚îî‚îÄ‚îÄ references/
        ‚îú‚îÄ‚îÄ assessment-agent-specification.md
        ‚îú‚îÄ‚îÄ assessment-data-model.md
        ‚îú‚îÄ‚îÄ assessment-review-screen.md
        ‚îú‚îÄ‚îÄ data-sensitivity-classification.md
        ‚îú‚îÄ‚îÄ data-source-profiling.md
        ‚îú‚îÄ‚îÄ lead-validator-handoff.md
        ‚îî‚îÄ‚îÄ migration-readiness-scoring.md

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
*
Å»ÄŸ da195562379a2796a51ccc40009f753d
¿(
Q.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/SKILL.mdæ'---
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
*
Å»ÄŸ 8d0b02b2f127c90340f0d77999fcbfbb
Ù8
l.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/assessment-data-model.md◊7---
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
*
Å»ÄŸ 81eafbcd18f6f3826abe30dec31379c3
Ë
l.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/data-source-profiling.mdÀ---
name: data-source-profiling
description: This skill defines how the Data Assessment Agent profiles completeness, distinctness, and volume with Snowpark and runs key, format, accepted-value, and referential checks inside its assess_queue tool, using per-source inputs agreed with the Lead Validator. Use this skill for any task involving profiling results, consistency rules, inferred keys, sampling, or per-source assessment configuration.
---

# Data Source Profiling

## Overview

Profiling is the first stage `assess_queue` runs for each source. It pushes all computation into Snowflake and stores metrics only.

## When to Use

- Set expectations for a source (keys, required columns, ranges, rules).
- Explain a consistency score or a NOT_EVALUATED check.
- Profile very large tables.

## Instructions

1. `enqueue_confirmed_scope(project_id, run_id, scope)` queues TABLE and VIEW assets from `DISCOVERY.V_CONFIRMED_SCOPE`.
    - `scope` is `ALL`, or `NOT_YET_ACCEPTED`, which skips sources whose latest decision is ACCEPT.
    - The object is `LANDED_OBJECT_FQN` from the source config if set; otherwise the qualified name for SNOWFLAKE_NATIVE sources; otherwise NULL.
    - A NULL object is queued NOT_EVALUATED and immediately gets a NOT_READY score row with the reason, so the Lead Validator still decides on it.
    - The tool returns `NOTHING_IN_SCOPE` when nothing is queued.
    - `assess_queue(run_id, max_sources)` handles PENDING rows, up to `ASSESS_MAX_SOURCES_PER_CALL` per call. For each source it runs profile, rules, classify and score, each wrapped so a failure is recorded in `ASSESSMENT_RUNS` and the queue continues. It returns `remaining`.
2. Per-source inputs live in `DECISIONS.SOURCE_ASSESSMENT_CONFIG`. They are set by the Lead Validator and the latest row wins:

        CALL <AGENT_DB>.ASSESSMENT.SP_SET_SOURCE_CONFIG('<ASSET_ID>', '{
          "key_columns": ["CUSTOMER_ID"],
          "required_columns": ["CUSTOMER_ID", "EMAIL"],
          "expected_min_rows": 1000, "expected_max_rows": 5000000,
          "accepted_values": {"STATUS": ["A", "I"]},
          "format_rules": {"EMAIL": "^[^@]+@[^@]+\\.[^@]+$"},
          "referential_rules": [{"column": "REGION_ID", "parent_fqn": "DB.S.REGIONS", "parent_column": "REGION_ID"}],
          "sample_pct": 10}');

3. Profiling runs one aggregate query: row count, then non-null count and `APPROX_COUNT_DISTINCT` per column. Types that reject distinct counts fall back to null counts. Results go to `PROFILE_RESULTS` with `IS_APPROX` and `SAMPLE_PCT`.
4. Key uniqueness uses configured keys first, then declared primary keys (`SHOW PRIMARY KEYS`), then up to 3 inferred keys (`*_ID`, `*_KEY`, `*_CODE` with no nulls and at least 98% distinct). Origins are recorded as CONFIGURED, DECLARED or INFERRED.
5. Format, accepted-value and referential checks run only when configured, on the full table.
6. A check that cannot run (column missing, invalid rule, error) is stored as NOT_EVALUATED with the reason. It never counts as a pass.

## Coding Conventions

- Never collect full tables to the client; aggregate in Snowflake.
- Label approximate counts and sampling.
- Store metrics only, never raw values.
- Validate object and column names against the table schema before building queries.
*
Å»ÄŸ e41636de3c142a57560f22a056ff7675
≠
m.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/lead-validator-handoff.mdè---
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
*
Å»ÄŸ 049a06f91e79835c71ae99f1c2d495a8
é
r.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/migration-readiness-scoring.mdÎ---
name: migration-readiness-scoring
description: This skill defines how the Data Assessment Agent turns profiling, consistency, volume, and sensitivity results into dimension scores, a readiness score, a risk level, a readiness band, and explanatory drivers using Lead Validator-calibrated configuration. Use this skill for any task involving readiness bands, scoring weights, thresholds, score versions, or explaining why a source is NOT_READY.
---

# Migration Readiness Scoring

## Overview

Scoring is the last stage of `assess_queue`. It is deterministic for the same inputs and score version, and every result carries the drivers that explain it.

## When to Use

- Calibrate weights and thresholds for an engagement.
- Explain a score or band.
- Compare runs across score versions.

## Instructions

1. Dimensions, 0 to 100:
    - **Completeness:** 100 minus the average null % over required columns (all columns if none are configured).
    - **Consistency:** passed √∑ checked across all evaluated rules. Missing when no rule could run.
    - **Volume:** 100 inside the configured range, 50 outside, 0 when empty. Without a range: 100 if non-empty, with a driver saying so.
2. Risk: HIGH for any IDENTIFIER, SENSITIVE or UNKNOWN finding; MEDIUM for QUASI_IDENTIFIER; LOW otherwise.
3. Band, using the latest `DECISIONS.ASSESSMENT_SCORING_CONFIG` row:

        READINESS = W_COMPLETENESS * COMPLETENESS + W_CONSISTENCY * CONSISTENCY + W_VOLUME * VOLUME
        NOT_READY   if any stage failed, any dimension missing, or READINESS < NOT_READY_BELOW
        CONDITIONAL if READINESS < READY_AT_OR_ABOVE or RISK = HIGH
        READY       otherwise

4. Drivers record high null rates, failed checks with counts and origin, sensitive column counts, empty sources, and every default the score relied on.
5. Calibrate with a new version so scores stay comparable:

        CALL <AGENT_DB>.ASSESSMENT.SP_SET_SCORING_CONFIG('v2', 0.40, 0.50, 0.10, 65, 85);

    Then MODIFY the handoff asking for a full rerun, and the agent uses scope `ALL`.

## Coding Conventions

- Keep weights, thresholds and `SCORE_VERSION` in configuration, never in code paths.
- Preserve dimension scores in `DIMENSION_SCORES` so every result can be explained.
- Note version changes when comparing runs.
*
Å»ÄŸ 33058d2e305c44b011f143ac5092023f
ƒ&
K.snowflake/cortex/skills/01-discover-and-assess/02-discovery-agent/SKILL.md»%---
name: discovery-agent-orchestration
description: This skill defines the Discovery Agent, a Cortex Agent that autonomously sweeps registered source systems into a governed inventory, dependency map, and scope review package through custom tools over INFORMATION_SCHEMA, Openflow-landed metadata, and Snowflake Horizon lineage. Use this skill for any task involving deploying, running, chaining, resuming, or troubleshooting the Discovery Agent, source registration, sweep coverage, requirement coverage checks, or Lead Validator scope decisions.
---

# Discovery Agent Orchestration

## Overview

The Discovery Agent is the second agent in Segment 1. It is created as `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` and runs after the requirements baseline is approved, or after the stage before it is skipped.

It closes the evidence gap about what the client actually has. It sweeps every registered source, catalogs assets, maps dependencies, checks that the data each approved requirement needs was found, and packages every decision the Lead Validator must make. All of this stays within Snowflake. Snowflake sources are read through `INFORMATION_SCHEMA` and `ACCOUNT_USAGE`. Other platforms are read from metadata that Openflow or an approved export lands in `DISCOVERY.METADATA_LANDING` and `DISCOVERY.DEPENDENCY_LANDING`.

## When to Use

- Deploy or redeploy the Discovery Agent.
- Register sources or approve metadata access for a project.
- Run, resume or revise a sweep.
- Review and confirm scope as the Lead Validator.

## Instructions

1. Build with Cortex Code after the platform orchestration exists, in this order:
    - objects from `references/discovery-data-model.md`;
    - tool procedures from `references/discovery-agent-specification.md`, with behaviour from the extraction, cataloging, dependency and handoff references;
    - human-side procedures and the gate `SP_GATE_DISCOVERY` from `references/discovery-validation-handoff.md`;
    - the CREATE AGENT statement from `references/discovery-agent-specification.md`.

2. Register sources through the app. Only sources with `ACCESS_APPROVED = TRUE` are extracted:

        CALL <AGENT_DB>.DISCOVERY.SP_REGISTER_SOURCE('<PROJECT_ID>', 'CRM', 'SNOWFLAKE',
             'SNOWFLAKE_NATIVE', 'CRM_DB', '%', 'Sales Ops', 'Platform Team', TRUE, 'PROD');
        CALL <AGENT_DB>.DISCOVERY.SP_REGISTER_SOURCE('<PROJECT_ID>', 'Billing', 'ORACLE',
             'OPENFLOW_LANDED', NULL, NULL, 'Finance', 'DBA Team', TRUE, 'PROD');

    Grant `FW_AGENT_SERVICE` read access to each Snowflake source database (see the orchestration environment setup reference).

3. The agent runs this sequence:

        get_project_context -> start_sweep -> extract_source_metadata (per source)
        -> catalog_assets -> map_dependencies
        -> search_catalog + add_finding (requirement coverage) -> trace_impact (key assets)
        -> build_review_package -> submit_handoff

    A sweep that stops midway resumes on the next run without repeating completed phases.

4. The Lead Validator decides findings one by one or in bulk:

        CALL <AGENT_DB>.DISCOVERY.SP_DECIDE_DISCOVERY_BULK('<SWEEP_ID>', 'SCOPE', 'IN_SCOPE', 'CONFIRMED', 'Agreed with client');
        CALL <AGENT_DB>.DISCOVERY.SP_DECIDE_DISCOVERY_FINDING('<FINDING_ID>', 'REJECTED', 'Backup table');

5. Approving the handoff runs `SP_GATE_DISCOVERY`. Every finding in the sweep must be CONFIRMED or REJECTED, and at least one asset must be in scope. DISPUTED or NEEDS_MORE_EVIDENCE means MODIFY, and the agent gathers more evidence.
6. The Data Assessment Agent reads only `DISCOVERY.V_CONFIRMED_SCOPE`.

## Coding Conventions

- Capture metadata only, never business records.
- Use deterministic asset IDs: `AST-` plus MD5 of source, type and qualified name.
- Keep snapshots append-only; exclude volatile values (row counts, bytes, last altered) from the change hash.
- Mark inaccessible assets UNVERIFIED, never REMOVED.
- Never infer owners; take them from the registry or a person.
- Fully qualify objects and parameterize source values.

## References

- `references/discovery-review-screen.md`: Review app screen `scope_review`: setup, review and settings pages.
- `references/discovery-data-model.md`: Tables, views, ID and phase rules.
- `references/discovery-agent-specification.md`: CREATE AGENT contract, instructions, tools, procedure signatures.
- `references/discovery-source-metadata-extraction.md`: Registration, access, snapshots, change detection.
- `references/discovery-asset-cataloging.md`: Catalog upsert, documentation status, removal and verification.
- `references/discovery-dependency-mapping.md`: Lineage evidence, exceptions, impact tracing, cycles, orphans.
- `references/discovery-validation-handoff.md`: Review package, decisions, gate, confirmed scope.
*
Ä»ÄŸ 4206d7dcdb450b4ba3d94950ce5ea2f3
Å
o.snowflake/cortex/skills/01-discover-and-assess/03-data-assessment-agent/references/assessment-review-screen.md·---
name: assessment-review-screen
description: This skill defines the Data Assessment Agent's pages in the shared review app under screen key readiness_review, covering the per-source readiness review with drivers, sensitive fields, agent recommendations, and decisions, run comparison, and settings for scoring versions and per-source assessment inputs. Use this skill for any task involving building or changing screens/readiness_review.py.
---

# Readiness Review Screen

## Overview

Screen key `readiness_review`. It follows the platform screen contract. The owner decides which sources are fit to design on, under which conditions, and which go back to the client for fixes.

## When to Use

- Build or change `screens/readiness_review.py`.
- Explain readiness review to reviewers.

## Instructions

1. **`render_setup`** is not defined: assessment inputs are set in settings once Discovery has confirmed scope.
2. **`render_review(conn, project_id, handoff)`**, with `RUN_ID = handoff.RUN_ID`:
    - **Summary:** counts by band and risk, and score version (from the payload).
    - **Source cards** from `ASSESSMENT.V_REVIEW_PACKAGE` for the run, NOT_READY first. Each card shows:
        - object, source system and owner;
        - completeness, consistency and volume, plus the readiness score and band;
        - risk level;
        - the drivers list;
        - checks not evaluated;
        - sensitive fields: column, category and confidence, with manual-review flags highlighted;
        - "Agent recommends" with its rationale.
    - **Decision form** per source: decision (ACCEPT, DOWNGRADE or RETURN_FOR_REMEDIATION), final band, a required rationale, and conditions. Conditions are required for RETURN_FOR_REMEDIATION and prefilled from the agent rationale for DOWNGRADE. Saved with `ASSESSMENT.SP_DECIDE_ASSESSMENT(RUN_ID, SOURCE_ID, DECISION, FINAL_BAND, RATIONALE, CONDITIONS)`.
    - **Compare runs:** for a source with earlier runs, show readiness and band per run from `ASSESSMENT.ASSESSMENT_SCORES`, noting score-version changes.
    - **Ready to approve:** every source in the run decided, and at least 1 accepted or downgraded.
3. **`render_settings(conn, project_id)`**
    - **Scoring version:** the active row from `ASSESSMENT.V_ACTIVE_SCORING_CONFIG`. Create a new version with `ASSESSMENT.SP_SET_SCORING_CONFIG(SCORE_VERSION, W_COMPLETENESS, W_CONSISTENCY, W_VOLUME, NOT_READY_BELOW, READY_AT_OR_ABOVE)`.
    - **Per-source inputs:**
        - pick a source from `DISCOVERY.V_CONFIRMED_SCOPE`;
        - fill a form for key columns, required columns, row range, accepted values, format rules, referential rules, sample % and landed object;
        - the form builds JSON for `ASSESSMENT.SP_SET_SOURCE_CONFIG(SOURCE_ID, CONFIG_JSON)` and shows the latest saved config from `V_SOURCE_CONFIG`.
    - Note that changes apply on the next run: send the handoff back with Modify, asking for a full rerun.

## Coding Conventions

- Never display sample data values; metrics, column names and categories only.
- Treat UNKNOWN or low-confidence sensitivity as sensitive in the visuals.
- Show the decision and decider on each card once decided.
*
Ä»ÄŸ 9bae114a041a5bd484a771f49482bbd3
‘
9.snowflake/cortex/skills/01-discover-and-assess/README.mdÍ# Segment 1: Discover & Assess

Three autonomous Cortex Agents that plug into the shared platform, with the segment owner (`FW_LEAD_VALIDATOR`) approving each handoff:

    START -> REQUIREMENTS_AGENT -> [owner] -> DISCOVERY_AGENT -> [owner]
          -> DATA_ASSESSMENT_AGENT -> [owner] -> Segment 2 (DATA_MODELLING_AGENT, inactive until built)

| Agent | Object | Returns after approval | Review screen |
| --- | --- | --- | --- |
| Requirements | `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT` | Signed-off requirements baseline (`V_APPROVED_REQUIREMENTS`) | `requirements_review` |
| Discovery | `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` | Confirmed scope with inventory and dependencies (`V_CONFIRMED_SCOPE`) | `scope_review` |
| Data Assessment | `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT` | Approved sources and reviewed sensitive fields (`V_APPROVED_SOURCES`) | `readiness_review` |

## Folder Structure

    01-discover-and-assess/
    ‚îú‚îÄ‚îÄ README.md
    ‚îú‚îÄ‚îÄ SKILL.md                        build order, registry and routing rows
    ‚îú‚îÄ‚îÄ references/
    ‚îÇ   ‚îî‚îÄ‚îÄ segment1-pilot-test.md
    ‚îú‚îÄ‚îÄ 01-requirements-agent/          SKILL.md, README.md, 7 references
    ‚îú‚îÄ‚îÄ 02-discovery-agent/             SKILL.md, README.md, 7 references
    ‚îî‚îÄ‚îÄ 03-data-assessment-agent/       SKILL.md, README.md, 7 references

Each agent has the following references:
- one per phase, describing behaviour and rules;
- `*-data-model.md`, with tables and views;
- `*-agent-specification.md`, with the CREATE AGENT contract, tools and procedures;
- `*-review-screen.md`, describing its page in the review app.

## Known Limits

- Runs are synchronous, so each agent run has a 15-minute ceiling. Tools work in batches and resume.
- Non-Snowflake sources need an Openflow flow or export to land metadata, and their data must be in Snowflake before assessment.
*
Ä»ÄŸ 5eb5c37f26445adc2814a6792baf0fc6
ê
400-platform/runtime-procedures/07_sp_retry_agent.sql´-- Orchestrator: the approver retries a failed or stuck stage. REVISION if a handoff exists, else INITIAL.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RETRY_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    COMMENTS VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_role VARCHAR;
    v_projects NUMBER;
    v_handoffs NUMBER;
    v_mode VARCHAR;
    v_comment VARCHAR;
BEGIN
    SELECT MAX(APPROVER_ROLE) INTO :v_role
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY WHERE AGENT_NAME = :AGENT_NAME;
    IF (v_role IS NULL) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Agent ' || COALESCE(:AGENT_NAME, '') || ' is not in TBL_AGENT_REGISTRY.')::VARCHAR;
    END IF;
    IF (NOT IS_ROLE_IN_SESSION(:v_role)) THEN
        RETURN OBJECT_CONSTRUCT('status', 'REFUSED',
            'message', 'Role ' || :v_role || ' must be in session to retry ' || :AGENT_NAME || '.')::VARCHAR;
    END IF;

    SELECT COUNT(*) INTO :v_projects FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT WHERE PROJECT_ID = :PROJECT_ID;
    IF (v_projects = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || COALESCE(:PROJECT_ID, '') || ' does not exist.')::VARCHAR;
    END IF;

    SELECT COUNT(*) INTO :v_handoffs FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS
     WHERE PROJECT_ID = :PROJECT_ID AND AGENT_NAME = :AGENT_NAME;
    v_mode := IFF(v_handoffs > 0, 'REVISION', 'INITIAL');
    v_comment := 'Resume after the previous run did not finish: continue from saved progress.'
        || IFF(COALESCE(TRIM(:COMMENTS), '') = '', '', ' ' || :COMMENTS);

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS)
    VALUES (:PROJECT_ID, :AGENT_NAME, :v_mode, :v_comment);

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL)
    SELECT :PROJECT_ID, :AGENT_NAME, 'RETRY', OBJECT_CONSTRUCT('run_mode', :v_mode, 'comments', :COMMENTS);

    RETURN OBJECT_CONSTRUCT('status', 'QUEUED', 'agent_name', :AGENT_NAME, 'run_mode', :v_mode)::VARCHAR;
END;
$$;
*
—¥ãŸ e8b4adabe5b7a1cb3e179d4fd1b0f2b7
‚
700-platform/runtime-procedures/08_sp_create_project.sql˙-- Orchestrator: the app entry point that creates a project. Runs as owner (FW_ADMIN) so callers
-- need no direct INSERT on TBL_PROJECT or TBL_PROJECT_ROLE_MAP.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_CREATE_PROJECT(
    PROJECT_NAME VARCHAR,
    CLIENT_NAME VARCHAR,
    DESCRIPTION VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS
$$
DECLARE
    v_project_id VARCHAR;
    v_roles NUMBER;
BEGIN
    IF (COALESCE(TRIM(:PROJECT_NAME), '') = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR', 'message', 'PROJECT_NAME is required.')::VARCHAR;
    END IF;
    IF (COALESCE(TRIM(:CLIENT_NAME), '') = '') THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR', 'message', 'CLIENT_NAME is required.')::VARCHAR;
    END IF;

    v_project_id := 'PRJ-' || UPPER(SUBSTR(REPLACE(UUID_STRING(), '-', ''), 1, 10));

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT (PROJECT_ID, PROJECT_NAME, CLIENT_NAME, DESCRIPTION)
    VALUES (:v_project_id, TRIM(:PROJECT_NAME), TRIM(:CLIENT_NAME), :DESCRIPTION);

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT_ROLE_MAP (PROJECT_ID, ROLE_NAME)
    SELECT :v_project_id, ROLE_NAME FROM (
        SELECT OWNER_ROLE AS ROLE_NAME FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT WHERE IS_ACTIVE
        UNION
        SELECT 'FW_READER'
    );
    v_roles := SQLROWCOUNT;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG (PROJECT_ID, EVENT_TYPE, DETAIL)
    SELECT :v_project_id, 'PROJECT_CREATED',
           OBJECT_CONSTRUCT('project_name', TRIM(:PROJECT_NAME), 'client_name', TRIM(:CLIENT_NAME),
                            'roles_mapped', :v_roles);

    RETURN OBJECT_CONSTRUCT('status', 'CREATED', 'project_id', :v_project_id)::VARCHAR;
END;
$$;
*
—¥ãŸ 2c949b0268b1fbdd3baf615aa774a330
æ
600-platform/runtime-procedures/09_sp_start_project.sql◊-- Orchestrator: start a new project by queueing every active START target in TBL_SEGMENT_ROUTING.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_START_PROJECT(
    PROJECT_ID VARCHAR
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_status VARCHAR;
    v_targets NUMBER;
    v_allowed NUMBER;
    v_requests NUMBER;
    v_queued NUMBER;
BEGIN
    SELECT MAX(STATUS) INTO :v_status FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT WHERE PROJECT_ID = :PROJECT_ID;
    IF (v_status IS NULL) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || COALESCE(:PROJECT_ID, '') || ' does not exist.')::VARCHAR;
    END IF;

    SELECT COUNT(*), COUNT_IF(IS_ROLE_IN_SESSION(G.APPROVER_ROLE))
      INTO :v_targets, :v_allowed
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT_ROUTING R
      JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY G ON G.AGENT_NAME = R.TO_AGENT
     WHERE R.FROM_AGENT = 'START' AND R.IS_ACTIVE AND G.IS_ACTIVE;
    IF (v_targets = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'No active START targets in TBL_SEGMENT_ROUTING. Register a segment before starting projects.')::VARCHAR;
    END IF;
    IF (v_allowed = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'REFUSED',
            'message', 'The approver role of a START agent must be in session to start a project.')::VARCHAR;
    END IF;
    IF (v_status <> 'ACTIVE') THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || :PROJECT_ID || ' is ' || :v_status || ', not ACTIVE.')::VARCHAR;
    END IF;

    SELECT COUNT(*) INTO :v_requests FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST WHERE PROJECT_ID = :PROJECT_ID;
    IF (v_requests > 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || :PROJECT_ID || ' has already been started.')::VARCHAR;
    END IF;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE)
    SELECT :PROJECT_ID, R.TO_AGENT, 'INITIAL'
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT_ROUTING R
      JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY G ON G.AGENT_NAME = R.TO_AGENT
     WHERE R.FROM_AGENT = 'START' AND R.IS_ACTIVE AND G.IS_ACTIVE;
    v_queued := SQLROWCOUNT;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG (PROJECT_ID, EVENT_TYPE, DETAIL)
    SELECT :PROJECT_ID, 'PROJECT_STARTED', OBJECT_CONSTRUCT('queued', :v_queued);

    RETURN OBJECT_CONSTRUCT('status', 'STARTED', 'project_id', :PROJECT_ID, 'queued', :v_queued)::VARCHAR;
END;
$$;
*
—¥ãŸ a4cc2fb607aef154f860fcffdb36a0ff
ˆ
*00-platform/runtime-procedures/10_task.sqlõ-- Orchestrator: dispatcher task. Owned by FW_AGENT_SERVICE so every agent tool runs as that role.
-- Left SUSPENDED: resume as FW_AGENT_SERVICE only after the first segment is registered.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE TASK DB_AGENTIC_FW.SCH_CONTROL.TSK_DISPATCH_AGENT_RUNS
    WAREHOUSE = WH_AGENTIC_FW
    SCHEDULE = '1 MINUTE'
    USER_TASK_TIMEOUT_MS = 21600000
    WHEN SYSTEM$STREAM_HAS_DATA('DB_AGENTIC_FW.SCH_CONTROL.AGENT_RUN_REQUEST_STREAM')
AS
    CALL DB_AGENTIC_FW.SCH_CONTROL.SP_DISPATCH();

GRANT OWNERSHIP ON TASK DB_AGENTIC_FW.SCH_CONTROL.TSK_DISPATCH_AGENT_RUNS
    TO ROLE FW_AGENT_SERVICE COPY CURRENT GRANTS;
*
—¥ãŸ 81f4dd496cc7548a78013d70f27566fb
ì
,00-platform/runtime-procedures/11_grants.sql∂-- Orchestrator grants. Rerun whenever procedures 4 to 10 are recreated.
-- Segment owner roles get the human-action procedures. FW_AGENT_SERVICE gets them through the
-- CONTROL future grants, so revoke them: agents must never decide, skip, reopen, retry or start.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RECORD_DECISION(VARCHAR, VARCHAR, VARCHAR) TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_ROUTE_AFTER(VARCHAR, VARCHAR) TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_SKIP_AGENT(VARCHAR, VARCHAR, VARCHAR) TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_REOPEN_AGENT(VARCHAR, VARCHAR, VARCHAR) TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RETRY_AGENT(VARCHAR, VARCHAR, VARCHAR) TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_CREATE_PROJECT(VARCHAR, VARCHAR, VARCHAR) TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_START_PROJECT(VARCHAR) TO ROLE FW_LEAD_VALIDATOR;

REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RECORD_DECISION(VARCHAR, VARCHAR, VARCHAR) FROM ROLE FW_AGENT_SERVICE;
REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_ROUTE_AFTER(VARCHAR, VARCHAR) FROM ROLE FW_AGENT_SERVICE;
REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_SKIP_AGENT(VARCHAR, VARCHAR, VARCHAR) FROM ROLE FW_AGENT_SERVICE;
REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_REOPEN_AGENT(VARCHAR, VARCHAR, VARCHAR) FROM ROLE FW_AGENT_SERVICE;
REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RETRY_AGENT(VARCHAR, VARCHAR, VARCHAR) FROM ROLE FW_AGENT_SERVICE;
REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_CREATE_PROJECT(VARCHAR, VARCHAR, VARCHAR) FROM ROLE FW_AGENT_SERVICE;
REVOKE USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_START_PROJECT(VARCHAR) FROM ROLE FW_AGENT_SERVICE;
*
—¥ãŸ d8c5863f72906561f000fcd603f7f4fa
” 
500-platform/runtime-procedures/06_sp_reopen_agent.sqlÌ-- Orchestrator: scope change. Supersede approved downstream stages and rerun the agent in REOPEN mode.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_REOPEN_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    REASON VARCHAR
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json

C = "DB_AGENTIC_FW.SCH_CONTROL"
D = "DB_AGENTIC_FW.SCH_DECISIONS"


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def main(session, project_id, agent_name, reason):
    try:
        return _reopen(session, project_id, agent_name, reason)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _downstream(session, agent_name):
    edges = session.sql(f"SELECT FROM_AGENT, TO_AGENT FROM {C}.TBL_SEGMENT_ROUTING").collect()
    children = {}
    for e in edges:
        children.setdefault(e["FROM_AGENT"], []).append(e["TO_AGENT"])
    seen, stack = [], list(children.get(agent_name, []))
    while stack:
        a = stack.pop(0)
        if a == agent_name or a in seen:
            continue
        seen.append(a)
        stack.extend(children.get(a, []))
    return seen


def _reopen(session, project_id, agent_name, reason):
    if session.sql("SELECT CURRENT_ROLE() AS R").collect()[0]["R"] == "FW_AGENT_SERVICE":
        return _out("REFUSED", message="FW_AGENT_SERVICE cannot reopen stages.")
    if not (reason or "").strip():
        return _out("ERROR", message="REASON is required.")

    reg = session.sql(
        f"SELECT APPROVER_ROLE, SEGMENT_NO FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?",
        params=[agent_name],
    ).collect()
    if not reg:
        return _out("ERROR", message=f"Agent {agent_name} is not in TBL_AGENT_REGISTRY.")
    approver_role, segment_no = reg[0]["APPROVER_ROLE"], int(reg[0]["SEGMENT_NO"])
    if not session.sql("SELECT IS_ROLE_IN_SESSION(?) AS OK", params=[approver_role]).collect()[0]["OK"]:
        return _out("REFUSED", message=f"Role {approver_role} must be in session to reopen {agent_name}.")

    if not session.sql(
        f"SELECT 1 FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect():
        return _out("ERROR", message=f"Project {project_id} does not exist.")

    superseded = []
    for downstream in _downstream(session, agent_name):
        latest = session.sql(
            f"SELECT H.HANDOFF_ID, A.DECISION FROM {C}.TBL_HANDOFFS H "
            f"LEFT JOIN {D}.TBL_APPROVALS A ON A.HANDOFF_ID = H.HANDOFF_ID "
            "WHERE H.PROJECT_ID = ? AND H.AGENT_NAME = ? "
            "ORDER BY H.SUBMITTED_AT DESC, A.DECIDED_AT DESC NULLS LAST LIMIT 1",
            params=[project_id, downstream],
        ).collect()
        if latest and latest[0]["DECISION"] == "APPROVE":
            session.sql(
                f"INSERT INTO {D}.TBL_APPROVALS (PROJECT_ID, AGENT_NAME, HANDOFF_ID, DECISION, COMMENTS) "
                "VALUES (?, ?, ?, 'SUPERSEDED', ?)",
                params=[project_id, downstream, latest[0]["HANDOFF_ID"],
                        f"Superseded: {agent_name} reopened. {reason}"],
            ).collect()
            superseded.append(downstream)

    session.sql(
        f"UPDATE {C}.TBL_PROJECT SET STATUS = 'ACTIVE', CURRENT_SEGMENT = ?, UPDATED_AT = SYSDATE() "
        "WHERE PROJECT_ID = ?",
        params=[segment_no, project_id],
    ).collect()
    session.sql(
        f"INSERT INTO {C}.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS) "
        "VALUES (?, ?, 'REOPEN', ?)",
        params=[project_id, agent_name, reason],
    ).collect()
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, 'REOPEN', PARSE_JSON(?)",
        params=[project_id, agent_name, json.dumps({"reason": reason, "superseded": superseded})],
    ).collect()
    return _out("REOPENED", agent_name=agent_name, superseded=superseded)
$$;
*
•¥ãŸ 4fc1fbff3db57d02214ef3a6cdfdeddc
∫
300-platform/runtime-procedures/05_sp_skip_agent.sql÷-- Orchestrator: the approver skips an agent's stage, with a reason, and routing continues.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_SKIP_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    REASON VARCHAR
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json

C = "DB_AGENTIC_FW.SCH_CONTROL"
D = "DB_AGENTIC_FW.SCH_DECISIONS"


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def main(session, project_id, agent_name, reason):
    try:
        return _skip(session, project_id, agent_name, reason)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _skip(session, project_id, agent_name, reason):
    if session.sql("SELECT CURRENT_ROLE() AS R").collect()[0]["R"] == "FW_AGENT_SERVICE":
        return _out("REFUSED", message="FW_AGENT_SERVICE cannot skip stages.")
    if not (reason or "").strip():
        return _out("ERROR", message="REASON is required.")

    reg = session.sql(
        f"SELECT APPROVER_ROLE FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?", params=[agent_name]
    ).collect()
    if not reg:
        return _out("ERROR", message=f"Agent {agent_name} is not in TBL_AGENT_REGISTRY.")
    approver_role = reg[0]["APPROVER_ROLE"]
    if not session.sql("SELECT IS_ROLE_IN_SESSION(?) AS OK", params=[approver_role]).collect()[0]["OK"]:
        return _out("REFUSED", message=f"Role {approver_role} must be in session to skip {agent_name}.")

    if not session.sql(
        f"SELECT 1 FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect():
        return _out("ERROR", message=f"Project {project_id} does not exist.")

    running = session.sql(
        f"SELECT COUNT(*) AS N FROM {C}.TBL_AGENT_RUNS WHERE PROJECT_ID = ? AND AGENT_NAME = ? "
        "AND STATUS = 'RUNNING'",
        params=[project_id, agent_name],
    ).collect()[0]["N"]
    if running:
        return _out("ERROR", message=f"{agent_name} is RUNNING for {project_id}; wait for it to finish.")

    session.sql(
        f"INSERT INTO {D}.TBL_APPROVALS (PROJECT_ID, AGENT_NAME, HANDOFF_ID, DECISION, COMMENTS) "
        "VALUES (?, ?, NULL, 'SKIP', ?)",
        params=[project_id, agent_name, reason],
    ).collect()
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, 'SKIP', PARSE_JSON(?)",
        params=[project_id, agent_name, json.dumps({"reason": reason})],
    ).collect()
    route = json.loads(session.call(f"{C}.SP_ROUTE_AFTER", project_id, agent_name))
    return _out("SKIPPED", agent_name=agent_name, route=route)
$$;
*
ï¥ãŸ e06535872d9038b7fff60bd18c3909cc
¢+
800-platform/runtime-procedures/04_sp_record_decision.sqlπ*-- Orchestrator: the approval button. Records APPROVE / MODIFY / REJECT on an agent's latest handoff.
-- A NULL GATE_PROCEDURE means there is no gate, so APPROVE is treated as passing it.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RECORD_DECISION(
    HANDOFF_ID VARCHAR,
    DECISION VARCHAR,
    COMMENTS VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json
import re

C = "DB_AGENTIC_FW.SCH_CONTROL"
D = "DB_AGENTIC_FW.SCH_DECISIONS"
VALID_DECISIONS = ("APPROVE", "MODIFY", "REJECT")
PROC_PATTERN = re.compile(r'^[A-Za-z0-9_$."!]+$')


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def _audit(session, project_id, run_id, agent_name, event_type, detail):
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, ?, PARSE_JSON(?)",
        params=[project_id, run_id, agent_name, event_type, json.dumps(detail, default=str)],
    ).collect()


def main(session, handoff_id, decision, comments=None):
    try:
        return _decide(session, handoff_id, decision, comments)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _decide(session, handoff_id, decision, comments):
    if session.sql("SELECT CURRENT_ROLE() AS R").collect()[0]["R"] == "FW_AGENT_SERVICE":
        return _out("REFUSED", message="FW_AGENT_SERVICE cannot record human decisions.")

    decision = (decision or "").strip().upper()
    if decision not in VALID_DECISIONS:
        return _out("ERROR", message=f"DECISION must be one of {', '.join(VALID_DECISIONS)}.")

    h = session.sql(
        f"SELECT RUN_ID, PROJECT_ID, AGENT_NAME FROM {C}.TBL_HANDOFFS WHERE HANDOFF_ID = ?",
        params=[handoff_id],
    ).collect()
    if not h:
        return _out("ERROR", message=f"Handoff {handoff_id} does not exist.")
    run_id, project_id, agent_name = h[0]["RUN_ID"], h[0]["PROJECT_ID"], h[0]["AGENT_NAME"]

    reg = session.sql(
        f"SELECT APPROVER_ROLE, GATE_PROCEDURE FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?",
        params=[agent_name],
    ).collect()
    if not reg:
        return _out("ERROR", message=f"Agent {agent_name} is not in TBL_AGENT_REGISTRY.")
    approver_role, gate = reg[0]["APPROVER_ROLE"], reg[0]["GATE_PROCEDURE"]

    in_session = session.sql("SELECT IS_ROLE_IN_SESSION(?) AS OK", params=[approver_role]).collect()[0]["OK"]
    if not in_session:
        return _out("REFUSED", message=f"Role {approver_role} must be in session to decide for {agent_name}.")

    latest = session.sql(
        f"SELECT HANDOFF_ID FROM {C}.TBL_HANDOFFS WHERE PROJECT_ID = ? AND AGENT_NAME = ? "
        "ORDER BY SUBMITTED_AT DESC, HANDOFF_ID DESC LIMIT 1",
        params=[project_id, agent_name],
    ).collect()[0]["HANDOFF_ID"]
    if latest != handoff_id:
        return _out("ERROR", message=f"Handoff {handoff_id} is not the latest for {agent_name}; review {latest}.")

    decided = session.sql(
        f"SELECT DECISION FROM {D}.TBL_APPROVALS WHERE HANDOFF_ID = ? ORDER BY DECIDED_AT DESC LIMIT 1",
        params=[handoff_id],
    ).collect()
    if decided:
        return _out("ERROR", message=f"Handoff {handoff_id} is already decided ({decided[0]['DECISION']}).")

    if decision in ("MODIFY", "REJECT") and not (comments or "").strip():
        return _out("ERROR", message=f"COMMENTS are required for {decision}.")

    if decision == "APPROVE" and gate:
        if not PROC_PATTERN.match(gate):
            return _out("ERROR", message=f"GATE_PROCEDURE for {agent_name} is not a valid identifier.")
        raw = session.sql(f"CALL {gate}(?, ?)", params=[project_id, handoff_id]).collect()[0][0]
        try:
            res = json.loads(raw) if isinstance(raw, str) else (raw or {})
        except Exception:
            res = {"ok": False, "message": f"Gate returned non-JSON: {raw}"}
        if not res.get("ok"):
            return _out("BLOCKED_BY_GATE", message=res.get("message"), gate=gate)

    session.sql(
        f"INSERT INTO {D}.TBL_APPROVALS (PROJECT_ID, AGENT_NAME, HANDOFF_ID, DECISION, COMMENTS) "
        "VALUES (?, ?, ?, ?, ?)",
        params=[project_id, agent_name, handoff_id, decision, comments],
    ).collect()

    follow_up = None
    if decision == "APPROVE":
        follow_up = json.loads(session.call(f"{C}.SP_ROUTE_AFTER", project_id, agent_name))
    elif decision == "MODIFY":
        session.sql(
            f"INSERT INTO {C}.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS) "
            "VALUES (?, ?, 'REVISION', ?)",
            params=[project_id, agent_name, comments],
        ).collect()
        follow_up = {"queued": agent_name, "run_mode": "REVISION"}
    else:
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET STATUS = 'ON_HOLD', UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[project_id],
        ).collect()
        follow_up = {"project_status": "ON_HOLD"}

    _audit(session, project_id, run_id, agent_name, "HUMAN_DECISION",
           {"handoff_id": handoff_id, "decision": decision, "comments": comments,
            "gate": gate, "follow_up": follow_up})
    return _out("RECORDED", decision=decision, handoff_id=handoff_id, follow_up=follow_up)
$$;
*
ä¥ãŸ 7db6d947003fd509ddf1ced2803d6895
ø 
400-platform/runtime-procedures/03_sp_route_after.sql⁄-- Orchestrator: after an agent is approved or skipped, queue every active TO_AGENT from TBL_SEGMENT_ROUTING.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_ROUTE_AFTER(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json

C = "DB_AGENTIC_FW.SCH_CONTROL"


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def _audit(session, project_id, agent_name, event_type, detail):
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, PARSE_JSON(?)",
        params=[project_id, agent_name, event_type, json.dumps(detail, default=str)],
    ).collect()


def main(session, project_id, agent_name):
    try:
        return _route(session, project_id, agent_name)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _route(session, project_id, agent_name):
    proj = session.sql(
        f"SELECT CURRENT_SEGMENT FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect()
    if not proj:
        return _out("ERROR", message=f"Project {project_id} does not exist.")
    current_segment = int(proj[0]["CURRENT_SEGMENT"])

    targets = session.sql(
        f"SELECT R.TO_AGENT, R.IS_ACTIVE AND COALESCE(G.IS_ACTIVE, FALSE) AS ACTIVE, G.SEGMENT_NO "
        f"FROM {C}.TBL_SEGMENT_ROUTING R LEFT JOIN {C}.TBL_AGENT_REGISTRY G ON G.AGENT_NAME = R.TO_AGENT "
        "WHERE R.FROM_AGENT = ? ORDER BY G.SEGMENT_NO, G.SEQUENCE_NO, R.TO_AGENT",
        params=[agent_name],
    ).collect()

    if not targets:
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET STATUS = 'COMPLETED', UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[project_id],
        ).collect()
        _audit(session, project_id, agent_name, "ROUTE", {"result": "PROJECT_COMPLETED"})
        return _out("COMPLETED", message=f"No routes after {agent_name}; project completed.")

    active = [t for t in targets if t["ACTIVE"]]
    if not active:
        segs = [int(t["SEGMENT_NO"]) for t in targets if t["SEGMENT_NO"] is not None]
        next_segment = max(min(segs), current_segment + 1) if segs else current_segment + 1
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET STATUS = 'AWAITING_NEXT_SEGMENT', CURRENT_SEGMENT = ?, "
            "UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[next_segment, project_id],
        ).collect()
        _audit(session, project_id, agent_name, "ROUTE",
               {"result": "AWAITING_NEXT_SEGMENT", "next_segment": next_segment,
                "inactive_targets": [t["TO_AGENT"] for t in targets]})
        return _out("AWAITING_NEXT_SEGMENT", next_segment=next_segment)

    queued = []
    for t in active:
        ran = session.sql(
            f"SELECT COUNT(*) AS N FROM {C}.TBL_AGENT_RUNS WHERE PROJECT_ID = ? AND AGENT_NAME = ?",
            params=[project_id, t["TO_AGENT"]],
        ).collect()[0]["N"] > 0
        mode = "REOPEN" if ran else "INITIAL"
        comment = f"Upstream stage {agent_name} was re-approved; update your outputs." if ran else None
        session.sql(
            f"INSERT INTO {C}.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS) "
            "VALUES (?, ?, ?, ?)",
            params=[project_id, t["TO_AGENT"], mode, comment],
        ).collect()
        queued.append({"agent_name": t["TO_AGENT"], "run_mode": mode})

    max_segment = max(int(t["SEGMENT_NO"]) for t in active)
    if max_segment > current_segment:
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET CURRENT_SEGMENT = ?, UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[max_segment, project_id],
        ).collect()
    _audit(session, project_id, agent_name, "ROUTE", {"result": "QUEUED", "queued": queued})
    return _out("QUEUED", queued=queued)
$$;
*
ˆ≥ãŸ 7d9f41f98b49d7fcda3dead1eaab75ed
‚
100-platform/runtime-procedures/02_sp_dispatch.sqlÄ-- Orchestrator: drain the run-request stream into TBL_DISPATCH_LOG and run each pending row.
-- Called by TSK_DISPATCH_AGENT_RUNS.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_DISPATCH()
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json

C = "DB_AGENTIC_FW.SCH_CONTROL"


def main(session):
    # INSERT ... SELECT from the stream consumes it.
    session.sql(
        f"INSERT INTO {C}.TBL_DISPATCH_LOG (REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS, "
        "REQUESTED_BY, REQUESTED_AT) "
        "SELECT REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS, REQUESTED_BY, REQUESTED_AT "
        f"FROM {C}.AGENT_RUN_REQUEST_STREAM WHERE METADATA$ACTION = 'INSERT'"
    ).collect()

    pending = session.sql(
        f"SELECT REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS FROM {C}.TBL_DISPATCH_LOG "
        "WHERE OUTCOME IS NULL ORDER BY REQUESTED_AT, REQUEST_ID"
    ).collect()

    results = []
    for row in pending:
        session.sql(
            f"UPDATE {C}.TBL_DISPATCH_LOG SET PICKED_AT = SYSDATE() WHERE REQUEST_ID = ?",
            params=[row["REQUEST_ID"]],
        ).collect()
        try:
            raw = session.call(
                f"{C}.SP_RUN_AGENT",
                row["PROJECT_ID"], row["AGENT_NAME"], row["RUN_MODE"], row["REVIEWER_COMMENTS"],
                row["REQUEST_ID"],
            )
            res = json.loads(raw)
            outcome, run_id = res.get("status", "ERROR"), res.get("run_id")
            detail = raw
        except Exception as exc:
            outcome, run_id, detail = "ERROR", None, str(exc)[:4000]
        session.sql(
            f"UPDATE {C}.TBL_DISPATCH_LOG SET OUTCOME = ?, RUN_ID = ?, DETAIL = ? WHERE REQUEST_ID = ?",
            params=[outcome, run_id, detail, row["REQUEST_ID"]],
        ).collect()
        results.append({"request_id": row["REQUEST_ID"], "outcome": outcome, "run_id": run_id})

    return json.dumps({"status": "OK", "dispatched": len(results), "results": results})
$$;
*
Ê≥ãŸ 08626d002c5302dafa5558bd07b3e22a
˜E
200-platform/runtime-procedures/01_sp_run_agent.sqlîE-- Orchestrator: run one agent through SNOWFLAKE.CORTEX.DATA_AGENT_RUN on its persistent thread.
-- First call: no thread in the body, third argument TRUE.
-- Follow-up: thread_id and parent_message_id (last assistant message id) in the body, only the new
-- user message, third argument FALSE. Ids come back in metadata.thread_id / metadata.assistant_message_id.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RUN_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    RUN_MODE VARCHAR DEFAULT 'INITIAL',
    REVIEWER_COMMENTS VARCHAR DEFAULT NULL,
    REQUEST_ID VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json
import re
import uuid

C = "DB_AGENTIC_FW.SCH_CONTROL"
VALID_MODES = ("INITIAL", "REVISION", "REOPEN")
FQN_PATTERN = re.compile(r'^[A-Za-z0-9_$."!]+$')
DEFAULT_PROMPT = (
    "Run your full workflow for this project now. Do not ask the user questions: make reasonable "
    "assumptions and record anything unresolved as open questions. Finish by calling submit_handoff."
)
MAX_TEXT = 16000


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def _esc(value):
    return value.replace("\\", "\\\\").replace("'", "''")


def _audit(session, project_id, run_id, agent_name, event_type, detail):
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, ?, PARSE_JSON(?)",
        params=[project_id, run_id, agent_name, event_type, json.dumps(detail, default=str)],
    ).collect()


def _call_agent(session, fqn, body, create_thread):
    flag = "TRUE" if create_thread else "FALSE"
    row = session.sql(
        f"SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN('{_esc(fqn)}', '{_esc(json.dumps(body))}', {flag}) AS R"
    ).collect()[0]
    raw = row["R"]
    return json.loads(raw) if isinstance(raw, str) else raw


def _body(message, thread):
    body = {"messages": [{"role": "user", "content": [{"type": "text", "text": message}]}]}
    if thread:
        body["thread_id"] = int(thread["THREAD_ID"])
        body["parent_message_id"] = int(thread["LAST_ASSISTANT_MESSAGE_ID"])
    return body


def _response_text(resp):
    parts = []
    for item in (resp or {}).get("content") or []:
        if isinstance(item, dict) and item.get("type") == "text" and item.get("text"):
            parts.append(item["text"])
    return "\n".join(parts)[:MAX_TEXT]


def main(session, project_id, agent_name, run_mode="INITIAL", reviewer_comments=None, request_id=None):
    try:
        return _run(session, project_id, agent_name, run_mode, reviewer_comments, request_id)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _run(session, project_id, agent_name, run_mode, reviewer_comments, request_id):
    run_mode = (run_mode or "INITIAL").strip().upper()
    if run_mode not in VALID_MODES:
        return _out("ERROR", message=f"RUN_MODE must be one of {', '.join(VALID_MODES)}.")

    reg = session.sql(
        f"SELECT AGENT_FQN, TASK_PROMPT FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ? AND IS_ACTIVE",
        params=[agent_name],
    ).collect()
    if not reg:
        return _out("ERROR", message=f"No active agent named {agent_name} in TBL_AGENT_REGISTRY.")
    fqn = reg[0]["AGENT_FQN"]
    if not fqn or not FQN_PATTERN.match(fqn):
        return _out("ERROR", message=f"AGENT_FQN for {agent_name} is not a valid identifier.")
    task_prompt = reg[0]["TASK_PROMPT"] or DEFAULT_PROMPT

    proj = session.sql(
        f"SELECT STATUS FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect()
    if not proj:
        return _out("ERROR", message=f"Project {project_id} does not exist.")
    if proj[0]["STATUS"] != "ACTIVE":
        return _out("SKIPPED", message=f"Project {project_id} is {proj[0]['STATUS']}, not ACTIVE.")

    runs = session.sql(
        f"SELECT COUNT(*) AS N, COUNT_IF(STATUS = 'RUNNING') AS R FROM {C}.TBL_AGENT_RUNS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ?",
        params=[project_id, agent_name],
    ).collect()[0]
    if runs["R"] > 0:
        return _out("SKIPPED_BUSY", message=f"{agent_name} already has a RUNNING run for {project_id}.")

    run_id = "RUN-" + uuid.uuid4().hex[:12].upper()
    attempt_no = int(runs["N"]) + 1

    lines = [
        f"PROJECT_ID: {project_id}",
        f"RUN_ID: {run_id}",
        f"RUN_MODE: {run_mode}",
        f"AGENT_NAME: {agent_name}",
    ]
    if reviewer_comments:
        lines.append(f"REVIEWER_COMMENTS: {reviewer_comments}")
    message = "\n".join(lines) + "\n\n" + task_prompt

    threads = session.sql(
        f"SELECT THREAD_ID, LAST_ASSISTANT_MESSAGE_ID FROM {C}.TBL_AGENT_THREADS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ?",
        params=[project_id, agent_name],
    ).collect()
    thread = threads[0] if threads else None
    body = _body(message, thread)

    session.sql(
        f"INSERT INTO {C}.TBL_AGENT_RUNS (RUN_ID, REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, ATTEMPT_NO, "
        "STATUS, THREAD_ID, PARENT_MESSAGE_ID, REQUEST_BODY, STARTED_AT) "
        "SELECT ?, ?, ?, ?, ?, ?, 'RUNNING', ?, ?, PARSE_JSON(?), SYSDATE()",
        params=[
            run_id, request_id, project_id, agent_name, run_mode, attempt_no,
            body.get("thread_id"), body.get("parent_message_id"), json.dumps(body),
        ],
    ).collect()
    _audit(session, project_id, run_id, agent_name, "RUN_STARTED",
           {"run_mode": run_mode, "attempt_no": attempt_no, "request_id": request_id,
            "thread_id": body.get("thread_id")})

    try:
        try:
            resp = _call_agent(session, fqn, body, create_thread=thread is None)
        except Exception as exc:
            if thread is None:
                raise
            _audit(session, project_id, run_id, agent_name, "THREAD_RESET",
                   {"old_thread_id": body.get("thread_id"), "error": str(exc)[:4000]})
            body = _body(message, None)
            session.sql(
                f"UPDATE {C}.TBL_AGENT_RUNS SET THREAD_ID = NULL, PARENT_MESSAGE_ID = NULL, "
                "REQUEST_BODY = PARSE_JSON(?) WHERE RUN_ID = ?",
                params=[json.dumps(body), run_id],
            ).collect()
            resp = _call_agent(session, fqn, body, create_thread=True)
    except Exception as exc:
        err = str(exc)[:4000]
        session.sql(
            f"UPDATE {C}.TBL_AGENT_RUNS SET STATUS = 'FAILED', ERROR_MESSAGE = ?, COMPLETED_AT = SYSDATE() "
            "WHERE RUN_ID = ?",
            params=[err, run_id],
        ).collect()
        _audit(session, project_id, run_id, agent_name, "RUN_FAILED", {"error": err})
        return _out("FAILED", run_id=run_id, message=err)

    resp = resp if isinstance(resp, dict) else {"raw": resp}
    meta = resp.get("metadata") or {}
    new_thread_id = resp.get("thread_id") or meta.get("thread_id")
    new_message_id = meta.get("assistant_message_id")
    if new_thread_id is not None and new_message_id is not None:
        session.sql(
            f"MERGE INTO {C}.TBL_AGENT_THREADS T "
            "USING (SELECT ? AS PROJECT_ID, ? AS AGENT_NAME, ?::NUMBER AS THREAD_ID, ?::NUMBER AS MSG_ID) S "
            "ON T.PROJECT_ID = S.PROJECT_ID AND T.AGENT_NAME = S.AGENT_NAME "
            "WHEN MATCHED THEN UPDATE SET THREAD_ID = S.THREAD_ID, LAST_ASSISTANT_MESSAGE_ID = S.MSG_ID, "
            "UPDATED_AT = SYSDATE() "
            "WHEN NOT MATCHED THEN INSERT (PROJECT_ID, AGENT_NAME, THREAD_ID, LAST_ASSISTANT_MESSAGE_ID) "
            "VALUES (S.PROJECT_ID, S.AGENT_NAME, S.THREAD_ID, S.MSG_ID)",
            params=[project_id, agent_name, int(new_thread_id), int(new_message_id)],
        ).collect()

    has_handoff = session.sql(
        f"SELECT COUNT(*) AS N FROM {C}.TBL_HANDOFFS WHERE RUN_ID = ?", params=[run_id]
    ).collect()[0]["N"] > 0
    status = "COMPLETED" if has_handoff else "NO_HANDOFF"
    warnings = resp.get("warnings") or meta.get("warnings")
    text = _response_text(resp)

    session.sql(
        f"UPDATE {C}.TBL_AGENT_RUNS SET STATUS = ?, THREAD_ID = ?, RESPONSE = PARSE_JSON(?), "
        "RESPONSE_TEXT = ?, COMPLETED_AT = SYSDATE() WHERE RUN_ID = ?",
        params=[
            status,
            int(new_thread_id) if new_thread_id is not None else None,
            json.dumps(resp, default=str),
            text,
            run_id,
        ],
    ).collect()
    _audit(session, project_id, run_id, agent_name, "RUN_FINISHED",
           {"status": status, "thread_id": new_thread_id, "assistant_message_id": new_message_id,
            "warnings": warnings})
    return _out(status, run_id=run_id, thread_id=new_thread_id, attempt_no=attempt_no)
$$;
*
‹≥ãŸ 606bc5d1c85e3df850867406bb67df99
Ñ 
800-platform/shared-tools/01_tool_get_project_context.sqlõ-- Shared tool: agent briefing for a project.
-- Returns a VARCHAR JSON string; {"error": ...} if the project does not exist.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_GET_PROJECT_CONTEXT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json


def _parse(value):
    if value is None:
        return None
    try:
        return json.loads(value)
    except Exception:
        return value


def _rows(session, sql, params):
    return [r.as_dict() for r in session.sql(sql, params=params).collect()]


def _business_objectives(session, project_id):
    """Returns (objectives, warnings); never raises."""
    try:
        rows = session.sql(
            "SELECT TO_JSON(OBJECT_CONSTRUCT(*)) AS R "
            "FROM DB_AGENTIC_FW.SCH_REQUIREMENTS.TBL_BUSINESS_OBJECTIVE WHERE PROJECT_ID = ?",
            params=[project_id],
        ).collect()
        return [json.loads(r["R"]) for r in rows], []
    except Exception as e:
        message = str(e)
        missing_object = "TBL_BUSINESS_OBJECTIVE" in message.upper() or "SCH_REQUIREMENTS" in message.upper()
        if missing_object and "does not exist or not authorized" in message:
            return [], ["TBL_BUSINESS_OBJECTIVE not created yet"]
        return [], [f"business_objectives lookup failed: {message}"]


def main(session, project_id, agent_name):
    project = _rows(
        session,
        "SELECT PROJECT_ID, PROJECT_NAME, CLIENT_NAME, DESCRIPTION, STATUS, CURRENT_SEGMENT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT WHERE PROJECT_ID = ?",
        [project_id],
    )
    if not project:
        return json.dumps({"error": f"Project {project_id} does not exist."})

    stage_status = _rows(
        session,
        "SELECT AGENT_NAME, DISPLAY_NAME, SEGMENT_NO, SEQUENCE_NO, STAGE_STATUS, LAST_RUN_ID, "
        "LAST_HANDOFF_ID, LAST_REVIEW_STATUS, REVIEW_COMMENTS, SKIP_REASON "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.VW_AGENT_STAGE_STATUS WHERE PROJECT_ID = ? "
        "ORDER BY SEGMENT_NO, SEQUENCE_NO",
        [project_id],
    )

    upstream = _rows(
        session,
        "SELECT AGENT_NAME, HANDOFF_ID, OUTCOME, SUMMARY, TO_JSON(PAYLOAD) AS PAYLOAD, "
        "DECIDED_BY, DECIDED_AT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME <> ? AND REVIEW_STATUS = 'APPROVE' "
        "QUALIFY ROW_NUMBER() OVER (PARTITION BY AGENT_NAME ORDER BY SUBMITTED_AT DESC) = 1",
        [project_id, agent_name],
    )
    for r in upstream:
        r["PAYLOAD"] = _parse(r["PAYLOAD"])

    previous = _rows(
        session,
        "SELECT HANDOFF_ID, RUN_ID, OUTCOME, SUMMARY, SUBMITTED_AT, REVIEW_STATUS, "
        "REVIEW_COMMENTS, DECIDED_BY, DECIDED_AT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ? ORDER BY SUBMITTED_AT DESC LIMIT 3",
        [project_id, agent_name],
    )

    current = _rows(
        session,
        "SELECT RUN_ID, REQUEST_ID, RUN_MODE, ATTEMPT_NO, STATUS, STARTED_AT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ? AND STATUS = 'RUNNING' "
        "ORDER BY STARTED_AT DESC NULLS LAST LIMIT 1",
        [project_id, agent_name],
    )

    objectives, warnings = _business_objectives(session, project_id)

    result = {
        "project": project[0],
        "business_objectives": objectives,
        "stage_status": stage_status,
        "approved_upstream_handoffs": upstream,
        "my_previous_handoffs": previous,
        "current_run": current[0] if current else None,
        "note": "A skipped upstream stage has no handoff; do not wait for or expect one.",
    }
    if warnings:
        result["warnings"] = warnings
    return json.dumps(result, default=str)
$$;
*
´›ÖŸ 87ce4ee70ee6482b3ee2ad5200d3b1ab
÷
300-platform/shared-tools/02_tool_submit_handoff.sqlÚ-- Shared tool: store a run's output for review. Mandatory last call of every agent.
-- Project and agent are always taken from the run, never from the caller.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_SUBMIT_HANDOFF(
    RUN_ID VARCHAR,
    OUTCOME VARCHAR,
    SUMMARY VARCHAR,
    PAYLOAD_JSON VARCHAR DEFAULT NULL,
    OPEN_QUESTIONS_JSON VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json
import uuid

VALID_OUTCOMES = ("COMPLETE", "PARTIAL", "BLOCKED")


def _as_json(value):
    if value is None or str(value).strip() == "":
        return None
    try:
        json.loads(value)
        return value
    except Exception:
        return json.dumps({"text": value})


def main(session, run_id, outcome, summary, payload_json=None, open_questions_json=None):
    outcome = (outcome or "").strip().upper()
    if outcome not in VALID_OUTCOMES:
        return json.dumps({"error": f"OUTCOME must be one of {', '.join(VALID_OUTCOMES)}."})
    if summary is None or summary.strip() == "":
        return json.dumps({"error": "SUMMARY is required."})

    run = session.sql(
        "SELECT PROJECT_ID, AGENT_NAME, STATUS FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS "
        "WHERE RUN_ID = ?",
        params=[run_id],
    ).collect()
    if not run:
        return json.dumps({"error": f"Run {run_id} does not exist."})
    project_id, agent_name, status = run[0]["PROJECT_ID"], run[0]["AGENT_NAME"], run[0]["STATUS"]

    existing = session.sql(
        "SELECT HANDOFF_ID FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS WHERE RUN_ID = ? LIMIT 1",
        params=[run_id],
    ).collect()
    if existing:
        return json.dumps({
            "handoff_id": existing[0]["HANDOFF_ID"],
            "message": "A handoff already exists for this run. Your run is complete; stop now.",
        })

    if status != "RUNNING":
        return json.dumps({"error": f"Run {run_id} is {status}, not RUNNING."})

    handoff_id = "HND-" + uuid.uuid4().hex[:12].upper()
    session.sql(
        "INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS "
        "(HANDOFF_ID, RUN_ID, PROJECT_ID, AGENT_NAME, OUTCOME, SUMMARY, PAYLOAD, OPEN_QUESTIONS) "
        "SELECT ?, ?, ?, ?, ?, ?, PARSE_JSON(?), PARSE_JSON(?)",
        params=[handoff_id, run_id, project_id, agent_name, outcome, summary,
                _as_json(payload_json), _as_json(open_questions_json)],
    ).collect()

    session.sql(
        "INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG "
        "(PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, 'HANDOFF_SUBMITTED', PARSE_JSON(?)",
        params=[project_id, run_id, agent_name,
                json.dumps({"handoff_id": handoff_id, "outcome": outcome})],
    ).collect()

    approver = session.sql(
        "SELECT APPROVER_ROLE FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?",
        params=[agent_name],
    ).collect()

    return json.dumps({
        "handoff_id": handoff_id,
        "review_by": approver[0]["APPROVER_ROLE"] if approver else None,
        "message": "Handoff submitted for review. Your run is complete; stop now.",
    })
$$;
*
‡≥ÖŸ 25036761fbc54b09baf9f02933fb3582
°
-00-platform/shared-tools/03_tool_log_step.sql√-- Shared tool: record an AGENT_STEP audit event. Project and agent come from the run.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_LOG_STEP(
    RUN_ID VARCHAR,
    STEP_NAME VARCHAR,
    STATUS VARCHAR,
    DETAIL VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_project_id VARCHAR;
    v_agent_name VARCHAR;
    v_run_status VARCHAR;
BEGIN
    SELECT MAX(PROJECT_ID), MAX(AGENT_NAME), MAX(STATUS)
      INTO :v_project_id, :v_agent_name, :v_run_status
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS
     WHERE RUN_ID = :RUN_ID;

    IF (v_run_status IS NULL) THEN
        RETURN TO_JSON(OBJECT_CONSTRUCT('error', 'Run ' || :RUN_ID || ' does not exist.'));
    END IF;
    IF (v_run_status <> 'RUNNING') THEN
        RETURN TO_JSON(OBJECT_CONSTRUCT('error', 'Run ' || :RUN_ID || ' is ' || v_run_status || ', not RUNNING.'));
    END IF;
    IF (STEP_NAME IS NULL OR TRIM(STEP_NAME) = '') THEN
        RETURN TO_JSON(OBJECT_CONSTRUCT('error', 'STEP_NAME is required.'));
    END IF;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG
        (PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL)
    SELECT :v_project_id, :RUN_ID, :v_agent_name, 'AGENT_STEP',
           OBJECT_CONSTRUCT('step_name', :STEP_NAME, 'status', :STATUS, 'detail', :DETAIL);

    RETURN TO_JSON(OBJECT_CONSTRUCT('logged', TRUE, 'run_id', :RUN_ID, 'step_name', :STEP_NAME));
END;
$$;
*
‡≥ÖŸ 99fd42a8a2aeffbba1e9e61cadcf15b4
±
&00-platform/shared-tools/04_grants.sql⁄-- Agents call the shared tools as FW_AGENT_SERVICE.
USE ROLE FW_ADMIN;

GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_GET_PROJECT_CONTEXT(VARCHAR, VARCHAR)
    TO ROLE FW_AGENT_SERVICE;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_SUBMIT_HANDOFF(VARCHAR, VARCHAR, VARCHAR, VARCHAR, VARCHAR)
    TO ROLE FW_AGENT_SERVICE;
GRANT USAGE ON PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_LOG_STEP(VARCHAR, VARCHAR, VARCHAR, VARCHAR)
    TO ROLE FW_AGENT_SERVICE;
*
‡≥ÖŸ 28d19b1b759d0156f0c5f48e11b59ddc
˚
100-environment/platform-setup/warehouse-setup.sqlô-- Warehouse Setup

USE ROLE FW_ADMIN;

CREATE WAREHOUSE IF NOT EXISTS WH_AGENTIC_FW
    WAREHOUSE_SIZE = XSMALL
    AUTO_SUSPEND = 60
    AUTO_RESUME = TRUE
    INITIALLY_SUSPENDED = TRUE
    COMMENT = 'Agentic framework warehouse';

GRANT USAGE ON WAREHOUSE WH_AGENTIC_FW TO ROLE FW_AGENT_SERVICE;
GRANT USAGE ON WAREHOUSE WH_AGENTIC_FW TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON WAREHOUSE WH_AGENTIC_FW TO ROLE FW_READER;

USE ROLE FW_ADMIN;
GRANT USAGE ON WAREHOUSE WH_AGENTIC_FW TO ROLE FW_AGENT_SERVICE;
GRANT USAGE ON WAREHOUSE WH_AGENTIC_FW TO ROLE FW_LEAD_VALIDATOR;
GRANT USAGE ON WAREHOUSE WH_AGENTIC_FW TO ROLE FW_READER;

USE WAREHOUSE WH_AGENTIC_FW;


*
™óÖŸ 9733a98ad77d40d2383fd413e5d3b692
ﬂ#
&00-platform/control-plane/04_views.sqlà#-- Orchestration control plane: status views

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

-- Each handoff with its latest non-SKIP decision.
CREATE OR REPLACE VIEW DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS AS
WITH LATEST_APPROVAL AS (
    SELECT *
    FROM DB_AGENTIC_FW.SCH_DECISIONS.TBL_APPROVALS
    WHERE HANDOFF_ID IS NOT NULL
    QUALIFY ROW_NUMBER() OVER (PARTITION BY HANDOFF_ID ORDER BY DECIDED_AT DESC) = 1
)
SELECT
    H.HANDOFF_ID,
    H.RUN_ID,
    H.PROJECT_ID,
    H.AGENT_NAME,
    H.OUTCOME,
    H.SUMMARY,
    H.PAYLOAD,
    H.OPEN_QUESTIONS,
    H.SUBMITTED_AT,
    COALESCE(A.DECISION, 'PENDING_REVIEW') AS REVIEW_STATUS,
    A.APPROVAL_ID,
    A.COMMENTS AS REVIEW_COMMENTS,
    A.DECIDED_BY,
    A.DECIDED_ROLE,
    A.DECIDED_AT
FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS H
LEFT JOIN LATEST_APPROVAL A
    ON A.HANDOFF_ID = H.HANDOFF_ID;

-- Per project and registered agent (segments up to the project's current one).
CREATE OR REPLACE VIEW DB_AGENTIC_FW.SCH_CONTROL.VW_AGENT_STAGE_STATUS AS
WITH LAST_RUN AS (
    SELECT *
    FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY PROJECT_ID, AGENT_NAME ORDER BY STARTED_AT DESC NULLS LAST) = 1
),
PENDING_REQUEST AS (
    SELECT R.*
    FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST R
    LEFT JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_DISPATCH_LOG D
        ON D.REQUEST_ID = R.REQUEST_ID
    WHERE D.REQUEST_ID IS NULL OR D.OUTCOME IS NULL
    QUALIFY ROW_NUMBER() OVER (PARTITION BY R.PROJECT_ID, R.AGENT_NAME ORDER BY R.REQUESTED_AT DESC) = 1
),
LAST_SKIP AS (
    SELECT *
    FROM DB_AGENTIC_FW.SCH_DECISIONS.TBL_APPROVALS
    WHERE DECISION = 'SKIP'
    QUALIFY ROW_NUMBER() OVER (PARTITION BY PROJECT_ID, AGENT_NAME ORDER BY DECIDED_AT DESC) = 1
),
LAST_HANDOFF AS (
    SELECT *
    FROM DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS
    QUALIFY ROW_NUMBER() OVER (PARTITION BY RUN_ID ORDER BY SUBMITTED_AT DESC) = 1
)
SELECT
    P.PROJECT_ID,
    P.PROJECT_NAME,
    G.SEGMENT_NO,
    G.SEQUENCE_NO,
    G.AGENT_NAME,
    G.DISPLAY_NAME,
    G.APPROVER_ROLE,
    G.REVIEW_SCREEN,
    CASE
        WHEN Q.REQUEST_ID IS NOT NULL
             AND (LR.RUN_ID IS NULL OR Q.REQUESTED_AT > LR.STARTED_AT) THEN 'QUEUED'
        WHEN S.APPROVAL_ID IS NOT NULL
             AND (LR.RUN_ID IS NULL OR S.DECIDED_AT > LR.STARTED_AT) THEN 'SKIPPED'
        WHEN LR.STATUS = 'RUNNING' THEN 'RUNNING'
        WHEN LR.STATUS IN ('FAILED', 'NO_HANDOFF') THEN 'FAILED'
        WHEN H.HANDOFF_ID IS NOT NULL THEN H.REVIEW_STATUS
        ELSE 'NOT_STARTED'
    END AS STAGE_STATUS,
    Q.REQUEST_ID AS QUEUED_REQUEST_ID,
    Q.REQUESTED_AT AS QUEUED_AT,
    LR.RUN_ID AS LAST_RUN_ID,
    LR.RUN_MODE AS LAST_RUN_MODE,
    LR.ATTEMPT_NO AS LAST_ATTEMPT_NO,
    LR.STATUS AS LAST_RUN_STATUS,
    LR.ERROR_MESSAGE AS LAST_RUN_ERROR,
    LR.STARTED_AT AS LAST_RUN_STARTED_AT,
    LR.COMPLETED_AT AS LAST_RUN_COMPLETED_AT,
    H.HANDOFF_ID AS LAST_HANDOFF_ID,
    H.OUTCOME AS LAST_HANDOFF_OUTCOME,
    H.SUMMARY AS LAST_HANDOFF_SUMMARY,
    H.REVIEW_STATUS AS LAST_REVIEW_STATUS,
    H.REVIEW_COMMENTS,
    H.DECIDED_BY AS LAST_DECIDED_BY,
    H.DECIDED_AT AS LAST_DECIDED_AT,
    S.COMMENTS AS SKIP_REASON,
    S.DECIDED_AT AS SKIPPED_AT
FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT P
JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY G
    ON G.IS_ACTIVE AND G.SEGMENT_NO <= P.CURRENT_SEGMENT
LEFT JOIN LAST_RUN LR
    ON LR.PROJECT_ID = P.PROJECT_ID AND LR.AGENT_NAME = G.AGENT_NAME
LEFT JOIN PENDING_REQUEST Q
    ON Q.PROJECT_ID = P.PROJECT_ID AND Q.AGENT_NAME = G.AGENT_NAME
LEFT JOIN LAST_SKIP S
    ON S.PROJECT_ID = P.PROJECT_ID AND S.AGENT_NAME = G.AGENT_NAME
LEFT JOIN LAST_HANDOFF H
    ON H.RUN_ID = LR.RUN_ID;

-- Latest pending handoff per project and agent.
CREATE OR REPLACE VIEW DB_AGENTIC_FW.SCH_CONTROL.VW_REVIEW_QUEUE AS
SELECT
    H.HANDOFF_ID,
    H.RUN_ID,
    H.PROJECT_ID,
    P.PROJECT_NAME,
    P.CLIENT_NAME,
    H.AGENT_NAME,
    G.DISPLAY_NAME,
    G.SEGMENT_NO,
    G.APPROVER_ROLE,
    G.REVIEW_SCREEN,
    H.OUTCOME,
    H.SUMMARY,
    H.PAYLOAD,
    H.OPEN_QUESTIONS,
    H.SUBMITTED_AT
FROM DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS H
JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT P
    ON P.PROJECT_ID = H.PROJECT_ID
LEFT JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY G
    ON G.AGENT_NAME = H.AGENT_NAME
WHERE H.REVIEW_STATUS = 'PENDING_REVIEW'
QUALIFY ROW_NUMBER() OVER (PARTITION BY H.PROJECT_ID, H.AGENT_NAME ORDER BY H.SUBMITTED_AT DESC) = 1;
*
›ÿÑŸ aa6ad8552bb5098bbf828b05fd2bba21
î
'00-platform/control-plane/05_grants.sqlº-- Orchestration control plane: grants
-- FW_AGENT_SERVICE DML on SCH_CONTROL tables comes from the environment's future grants.

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

-- Segment owner role
GRANT INSERT ON TABLE DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST TO ROLE FW_LEAD_VALIDATOR;
GRANT INSERT ON TABLE DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG TO ROLE FW_LEAD_VALIDATOR;
GRANT UPDATE ON TABLE DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT TO ROLE FW_LEAD_VALIDATOR;

-- Agent service: read-only on decisions
GRANT SELECT ON TABLE DB_AGENTIC_FW.SCH_DECISIONS.TBL_APPROVALS TO ROLE FW_AGENT_SERVICE;
GRANT SELECT ON FUTURE TABLES IN SCHEMA DB_AGENTIC_FW.SCH_DECISIONS TO ROLE FW_AGENT_SERVICE;
*
›ÿÑŸ 04219aa25ad1d92969e08cf6424c39b1
Ÿ
,00-platform/control-plane/03_config_seed.sql¸
-- Orchestration control plane: FRAMEWORK_CONFIG seed
-- Insert-only MERGE: existing values are never overwritten.

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

MERGE INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_FRAMEWORK_CONFIG AS T
USING (
    SELECT 'LLM_MODEL' AS CONFIG_KEY, TO_VARIANT('claude-sonnet-4-5') AS CONFIG_VALUE,
           'Cortex model used by agents and tools (must be enabled in the region)' AS DESCRIPTION
    UNION ALL SELECT 'CHUNK_SIZE', TO_VARIANT(1500), 'Document chunk size (characters)'
    UNION ALL SELECT 'CHUNK_OVERLAP', TO_VARIANT(200), 'Overlap between chunks (characters)'
    UNION ALL SELECT 'EXTRACTION_BATCH_CHUNKS', TO_VARIANT(12), 'Chunks per extraction batch'
    UNION ALL SELECT 'EXTRACTION_MAX_BATCHES_PER_CALL', TO_VARIANT(15), 'Max extraction batches per tool call'
    UNION ALL SELECT 'USAGE_LOOKBACK_DAYS', TO_VARIANT(90), 'Query history lookback window (days)'
    UNION ALL SELECT 'CLASSIFY_SAMPLE_COUNT', TO_VARIANT(10000), 'Rows sampled for classification'
    UNION ALL SELECT 'CLASSIFY_AUTO_TAG', TO_VARIANT(TRUE), 'Apply classification tags automatically'
    UNION ALL SELECT 'ASSESS_MAX_SOURCES_PER_CALL', TO_VARIANT(10), 'Max sources assessed per tool call'
) AS S
ON T.CONFIG_KEY = S.CONFIG_KEY
WHEN NOT MATCHED THEN
    INSERT (CONFIG_KEY, CONFIG_VALUE, DESCRIPTION, UPDATED_AT)
    VALUES (S.CONFIG_KEY, S.CONFIG_VALUE, S.DESCRIPTION, SYSDATE());
*
¡ÿÑŸ 1b78d57fdcc605574d60afde31227c2c
∆
'00-platform/control-plane/02_stream.sqlÓ-- Orchestration control plane: run request stream

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE STREAM IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.AGENT_RUN_REQUEST_STREAM
    ON TABLE DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST
    APPEND_ONLY = TRUE;

GRANT SELECT ON STREAM DB_AGENTIC_FW.SCH_CONTROL.AGENT_RUN_REQUEST_STREAM TO ROLE FW_AGENT_SERVICE;
*
æÿÑŸ 5b2b1dbdf899afc589d59fe763853fc1
Ω,
'00-platform/control-plane/01_tables.sqlÂ+-- Orchestration control plane: tables
-- CONTROL objects live in SCH_CONTROL; APPROVALS lives in SCH_DECISIONS.
-- Shared database: CREATE TABLE IF NOT EXISTS only, never CREATE OR REPLACE.

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_FRAMEWORK_CONFIG (
    CONFIG_KEY VARCHAR NOT NULL,
    CONFIG_VALUE VARIANT NOT NULL,
    DESCRIPTION VARCHAR,
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (CONFIG_KEY)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT (
    PROJECT_ID VARCHAR NOT NULL,
    PROJECT_NAME VARCHAR NOT NULL,
    CLIENT_NAME VARCHAR NOT NULL,
    DESCRIPTION VARCHAR,
    STATUS VARCHAR NOT NULL DEFAULT 'ACTIVE', -- ACTIVE | ON_HOLD | AWAITING_NEXT_SEGMENT | COMPLETED
    CURRENT_SEGMENT NUMBER NOT NULL DEFAULT 1,
    CREATED_BY VARCHAR DEFAULT CURRENT_USER(),
    CREATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (PROJECT_ID)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT_ROLE_MAP (
    PROJECT_ID VARCHAR NOT NULL,
    ROLE_NAME VARCHAR NOT NULL,
    PRIMARY KEY (PROJECT_ID, ROLE_NAME)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY (
    AGENT_NAME VARCHAR NOT NULL, -- e.g. REQUIREMENTS_AGENT
    AGENT_FQN VARCHAR NOT NULL, -- passed to DATA_AGENT_RUN
    DISPLAY_NAME VARCHAR NOT NULL,
    SEGMENT_NO NUMBER NOT NULL,
    SEQUENCE_NO NUMBER NOT NULL,
    APPROVER_ROLE VARCHAR NOT NULL, -- role that must be in session to decide
    GATE_PROCEDURE VARCHAR, -- domain checks run before APPROVE is accepted
    TASK_PROMPT VARCHAR, -- appended to every run message
    REVIEW_SCREEN VARCHAR, -- review app screen key, e.g. requirements_review
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE,
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (AGENT_NAME)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT (
    SEGMENT_NO NUMBER NOT NULL,
    SEGMENT_NAME VARCHAR NOT NULL, -- e.g. Discover & Assess
    OWNER_ROLE VARCHAR NOT NULL, -- e.g. FW_LEAD_VALIDATOR
    DESCRIPTION VARCHAR,
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (SEGMENT_NO)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT_ROUTING (
    FROM_AGENT VARCHAR NOT NULL, -- 'START' for the entry point
    TO_AGENT VARCHAR NOT NULL,
    IS_ACTIVE BOOLEAN NOT NULL DEFAULT TRUE,
    PRIMARY KEY (FROM_AGENT, TO_AGENT)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST (
    REQUEST_ID VARCHAR NOT NULL DEFAULT UUID_STRING(),
    PROJECT_ID VARCHAR NOT NULL,
    AGENT_NAME VARCHAR NOT NULL,
    RUN_MODE VARCHAR NOT NULL DEFAULT 'INITIAL', -- INITIAL | REVISION | REOPEN
    REVIEWER_COMMENTS VARCHAR,
    REQUESTED_BY VARCHAR DEFAULT CURRENT_USER(),
    REQUESTED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (REQUEST_ID)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_DISPATCH_LOG (
    REQUEST_ID VARCHAR NOT NULL,
    PROJECT_ID VARCHAR NOT NULL,
    AGENT_NAME VARCHAR NOT NULL,
    RUN_MODE VARCHAR NOT NULL,
    REVIEWER_COMMENTS VARCHAR,
    REQUESTED_BY VARCHAR,
    REQUESTED_AT TIMESTAMP_NTZ,
    PICKED_AT TIMESTAMP_NTZ,
    RUN_ID VARCHAR,
    OUTCOME VARCHAR, -- NULL until processed
    DETAIL VARCHAR,
    PRIMARY KEY (REQUEST_ID)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS (
    RUN_ID VARCHAR NOT NULL,
    REQUEST_ID VARCHAR,
    PROJECT_ID VARCHAR NOT NULL,
    AGENT_NAME VARCHAR NOT NULL,
    RUN_MODE VARCHAR NOT NULL,
    ATTEMPT_NO NUMBER NOT NULL,
    STATUS VARCHAR NOT NULL, -- RUNNING | COMPLETED | NO_HANDOFF | FAILED
    THREAD_ID NUMBER,
    PARENT_MESSAGE_ID NUMBER,
    REQUEST_BODY VARIANT,
    RESPONSE VARIANT,
    RESPONSE_TEXT VARCHAR,
    ERROR_MESSAGE VARCHAR,
    STARTED_AT TIMESTAMP_NTZ,
    COMPLETED_AT TIMESTAMP_NTZ,
    PRIMARY KEY (RUN_ID)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_THREADS (
    PROJECT_ID VARCHAR NOT NULL,
    AGENT_NAME VARCHAR NOT NULL,
    THREAD_ID NUMBER NOT NULL,
    LAST_ASSISTANT_MESSAGE_ID NUMBER NOT NULL,
    UPDATED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (PROJECT_ID, AGENT_NAME)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS (
    HANDOFF_ID VARCHAR NOT NULL,
    RUN_ID VARCHAR NOT NULL,
    PROJECT_ID VARCHAR NOT NULL,
    AGENT_NAME VARCHAR NOT NULL,
    OUTCOME VARCHAR NOT NULL, -- COMPLETE | PARTIAL | BLOCKED
    SUMMARY VARCHAR NOT NULL,
    PAYLOAD VARIANT,
    OPEN_QUESTIONS VARIANT,
    SUBMITTED_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (HANDOFF_ID)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG (
    EVENT_ID VARCHAR NOT NULL DEFAULT UUID_STRING(),
    PROJECT_ID VARCHAR,
    RUN_ID VARCHAR,
    AGENT_NAME VARCHAR,
    ACTOR VARCHAR DEFAULT CURRENT_USER(),
    ACTOR_ROLE VARCHAR DEFAULT CURRENT_ROLE(),
    EVENT_TYPE VARCHAR NOT NULL,
    DETAIL VARIANT,
    EVENT_AT TIMESTAMP_NTZ DEFAULT SYSDATE(),
    PRIMARY KEY (EVENT_ID)
);

CREATE TABLE IF NOT EXISTS DB_AGENTIC_FW.SCH_DECISIONS.TBL_APPROVALS (
    APPROVAL_ID VARCHAR NOT NULL DEFAULT UUID_STRING(),
    PROJECT_ID VARCHAR NOT NULL,
    AGENT_NAME VARCHAR NOT NULL,
    HANDOFF_ID VARCHAR, -- NULL for SKIP
    DECISION VARCHAR NOT NULL, -- APPROVE | MODIFY | REJECT | SKIP | SUPERSEDED
    COMMENTS VARCHAR,
    DECIDED_BY VARCHAR NOT NULL DEFAULT CURRENT_USER(),
    DECIDED_ROLE VARCHAR DEFAULT CURRENT_ROLE(),
    DECIDED_AT TIMESTAMP_NTZ NOT NULL DEFAULT SYSDATE(),
    PRIMARY KEY (APPROVAL_ID)
);
*
ºÿÑŸ 4b176c4a10c1cb5aa48a617913a8bb12
™
100-environment/access-setup/access-privileges.sql»USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

GRANT USAGE ON DATABASE DB_AGENTIC_FW TO ROLE FW_READER;
GRANT USAGE ON SCHEMA DB_AGENTIC_FW.SCH_CONTROL TO ROLE FW_READER;
GRANT USAGE ON SCHEMA DB_AGENTIC_FW.SCH_DECISIONS TO ROLE FW_READER;
GRANT USAGE ON SCHEMA DB_AGENTIC_FW.SCH_AGENTIC_FW TO ROLE FW_READER;
GRANT USAGE ON SCHEMA DB_AGENTIC_FW.SCH_APP TO ROLE FW_READER;


-- SCH_CONTROL: agents read/write, reader sees
GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE ON FUTURE TABLES IN SCHEMA DB_AGENTIC_FW.SCH_CONTROL TO ROLE FW_AGENT_SERVICE;
GRANT USAGE ON FUTURE PROCEDURES IN SCHEMA DB_AGENTIC_FW.SCH_CONTROL TO ROLE FW_AGENT_SERVICE;
GRANT SELECT ON FUTURE TABLES IN SCHEMA DB_AGENTIC_FW.SCH_CONTROL TO ROLE FW_READER;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA DB_AGENTIC_FW.SCH_CONTROL TO ROLE FW_READER;

-- SCH_DECISIONS: only the segment owner inserts; agents read through FW_READER
GRANT INSERT ON FUTURE TABLES IN SCHEMA DB_AGENTIC_FW.SCH_DECISIONS TO ROLE FW_LEAD_VALIDATOR;
GRANT SELECT ON FUTURE TABLES IN SCHEMA DB_AGENTIC_FW.SCH_DECISIONS TO ROLE FW_READER;
GRANT SELECT ON FUTURE VIEWS IN SCHEMA DB_AGENTIC_FW.SCH_DECISIONS TO ROLE FW_READER;

SHOW FUTURE GRANTS IN SCHEMA DB_AGENTIC_FW.SCH_CONTROL;
SHOW FUTURE GRANTS IN SCHEMA DB_AGENTIC_FW.SCH_DECISIONS;

-- SPIKE Test
USE ROLE ACCOUNTADMIN;
GRANT APPLICATION ROLE SNOWFLAKE."CORTEX-MODEL-ROLE-CLAUDE-SONNET-4-5" TO ROLE FW_ADMIN;
GRANT APPLICATION ROLE SNOWFLAKE."CORTEX-MODEL-ROLE-CLAUDE-SONNET-4-5" TO ROLE FW_AGENT_SERVICE;

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;
SELECT AI_COMPLETE('claude-sonnet-4-5', 'Reply with OK');*
ﬁœˇÿ e6ea425a9c477974b7f6f0168c27c846
’
*00-environment/platform-setup/db-setup.sql˙USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE DATABASE IF NOT EXISTS DB_AGENTIC_FW
COMMENT = 'Agentic delivery framework';

CREATE SCHEMA IF NOT EXISTS DB_AGENTIC_FW.SCH_CONTROL
COMMENT = 'Control plane: projects, registry, runs, handoffs, audit';

CREATE SCHEMA IF NOT EXISTS DB_AGENTIC_FW.SCH_DECISIONS
COMMENT = 'Human decisions only; agents can read, never writes';

CREATE SCHEMA IF NOT EXISTS DB_AGENTIC_FW.SCH_AGENTIC_FW
COMMENT = 'Cortex Agent Objects';

CREATE SCHEMA IF NOT EXISTS DB_AGENTIC_FW.SCH_APP
COMMENT = 'Review app (Streamlit)';

CREATE SCHEMA IF NOT EXISTS DB_AGENTIC_FW.SCH_GIT
COMMENT = 'Git secrets';*
åºˇÿ 96bb0860fcaa419ce1c948b037d44bfb
ú
"00-environment/rbac-setup/rbac.sql…
-- Roles & Account Privileges

USE ROLE ACCOUNTADMIN;

CREATE ROLE IF NOT EXISTS FW_ADMIN
COMMENT = 'Deploys and owns agentic framework objects';

CREATE ROLE IF NOT EXISTS FW_AGENT_SERVICE
COMMENT = 'Runs dispatcher task; every agent tool runs as this role';

CREATE ROLE IF NOT EXISTS FW_LEAD_VALIDATOR
COMMENT = 'Segment 1 owner and approver; creates projects in the app';

CREATE ROLE IF NOT EXISTS FW_READER
COMMENT = 'Read-only visibility of framework objects';

-- Hierarchy
GRANT ROLE FW_ADMIN TO ROLE SYSADMIN;
GRANT ROLE FW_AGENT_SERVICE TO ROLE FW_ADMIN;
GRANT ROLE FW_LEAD_VALIDATOR TO ROLE FW_ADMIN;
GRANT ROLE FW_READER TO ROLE FW_AGENT_SERVICE;
GRANT ROLE FW_READER TO ROLE FW_LEAD_VALIDATOR;

GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE FW_AGENT_SERVICE;
GRANT DATABASE ROLE SNOWFLAKE.CORTEX_USER TO ROLE FW_ADMIN;
GRANT DATABASE ROLE SNOWFLAKE.CLASSIFICATION_ADMIN TO ROLE FW_AGENT_SERVICE;
GRANT DATABASE ROLE SNOWFLAKE.OBJECT_VIEWER TO ROLE FW_AGENT_SERVICE;
GRANT DATABASE ROLE SNOWFLAKE.GOVERNANCE_VIEWER TO ROLE FW_AGENT_SERVICE;


GRANT CREATE WAREHOUSE ON ACCOUNT TO ROLE FW_ADMIN;
GRANT CREATE DATABASE ON ACCOUNT TO ROLE FW_ADMIN;

GRANT ROLE FW_ADMIN TO USER MAHAMFARRUKH;
GRANT ROLE FW_LEAD_VALIDATOR TO USER MAHAMFARRUKH;
GRANT ROLE FW_ADMIN TO USER ADITYAKULKARNI;
GRANT ROLE FW_LEAD_VALIDATOR TO USER ADITYAKULKARNI;*
åºˇÿ ef4cd1c9c1da95703702e5a3466e2610