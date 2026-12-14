---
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
