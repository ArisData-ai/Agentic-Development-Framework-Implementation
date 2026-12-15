---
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
