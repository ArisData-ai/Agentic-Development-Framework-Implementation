---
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

1. Each agent with `AGENT_REGISTRY.REVIEW_SCREEN = '<key>'` has a module `screens/<key>.py` on the app stage.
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
