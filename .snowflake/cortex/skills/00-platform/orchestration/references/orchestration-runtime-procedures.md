---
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
 