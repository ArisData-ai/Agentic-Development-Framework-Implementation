---
name: platform-orchestration
description: This skill defines the platform orchestrator that chains Cortex Agents across all six delivery segments through SNOWFLAKE.CORTEX.DATA_AGENT_RUN with persistent threads, human approval gates, and routing tables, and tells Cortex Code the order to build the platform and plug segments into it. Use this skill for any task involving setting up the framework, adding a segment or agent to the chain, running or retrying agents, recording segment owner decisions, skipping or reopening a stage, or troubleshooting runs and handoffs.
---

# Platform Orchestration

## Overview

The orchestrator is shared by every segment. It runs each agent as its own visible step and decides what runs next from tables, not from another AI. Every handoff stops at the segment owner. The loop is Sense, Act, Record, Approve, Route:

- **Sense:** A row in `CONTROL.AGENT_RUN_REQUEST` lands on a stream. A task fires only when the stream has data.
- **Act:** `SP_RUN_AGENT` calls `SNOWFLAKE.CORTEX.DATA_AGENT_RUN` with the agent name from `AGENT_REGISTRY`, on that agent's persistent thread for the project.
- **Record:** The agent does its work through tools and finishes with `submit_handoff`.
- **Approve:** The agent's approver role calls `SP_RECORD_DECISION`. APPROVE first runs the agent's gate procedure.
- **Route:** `SP_ROUTE_AFTER` queues the next agent from `SEGMENT_ROUTING`, including across segment boundaries. MODIFY reruns the same agent on its thread with the comments.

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
    - MERGE rows into `SEGMENT`, `AGENT_REGISTRY` and `SEGMENT_ROUTING`;
    - activate the routing edge from the previous segment's last agent.
5. Projects are created only through procedures the app calls, never by hand-written INSERTs.
6. Watch progress in `CONTROL.V_AGENT_STAGE_STATUS`, `CONTROL.V_REVIEW_QUEUE` and `CONTROL.AUDIT_LOG`.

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
