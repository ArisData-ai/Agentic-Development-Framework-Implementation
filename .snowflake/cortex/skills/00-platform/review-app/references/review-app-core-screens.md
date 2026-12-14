---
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
    - One row per project from `CONTROL.PROJECT`: name, client, status, current segment, and the latest stage status from `V_AGENT_STAGE_STATUS`.
    - Filters for status and client. A row opens the project page.
2. **New project wizard:**
    1. Name, client and description, then `CONTROL.SP_CREATE_PROJECT`. Keep the returned PROJECT_ID.
    2. Setup steps: for every active agent in segment order, call `render_setup(...)` if its screen module defines one. In Segment 1 this covers objectives, intake upload and tickets (Requirements), and source registration (Discovery).
    3. A summary of what was entered, then **Start project**, which calls `CONTROL.SP_START_PROJECT`.
3. **Project page:**
    - **Tracker:** a stage strip per segment from `V_AGENT_STAGE_STATUS`, with badges for NOT_STARTED, QUEUED, RUNNING, PENDING_REVIEW, APPROVE, MODIFY, REJECT, SUPERSEDED, SKIPPED and FAILED. A pending stage links to its handoff review.
    - **Timeline:** `CONTROL.AUDIT_LOG` for the project, newest first, filterable by agent and event type.
    - **Runs:** `CONTROL.AGENT_RUNS`, showing status, mode, attempt, duration, error, and the agent's response text (collapsed).
    - Refresh every 30 seconds while any stage is QUEUED or RUNNING.
4. **Review inbox:**
    - Rows from `CONTROL.V_REVIEW_QUEUE` where `APPROVER_ROLE` is one of the viewer's owner roles.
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
    - Generic: `CONTROL.FRAMEWORK_CONFIG` read-only, plus the registry and routing read-only.
    - Agent settings: for each agent the viewer owns, its `render_settings(...)`.

## Coding Conventions

- Every write goes through a procedure; show its returned JSON status and message.
- Never show handoffs or projects outside the viewer's `PROJECT_ROLE_MAP` access; the views and policies enforce this, so do not bypass them with owner queries.
- Use plain labels: "Approve", "Send back with comments", "Reject".
