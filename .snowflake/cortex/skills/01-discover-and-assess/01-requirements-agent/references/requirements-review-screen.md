---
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
