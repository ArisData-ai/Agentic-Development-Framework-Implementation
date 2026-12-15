---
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
 