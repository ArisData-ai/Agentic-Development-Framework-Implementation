---
name: platform-review-app
description: This skill defines the Streamlit in Snowflake review app shared by every segment, where delivery leads create projects and upload intake, everyone tracks stage status, and segment owners approve, modify, or reject agent handoffs, skip or reopen stages, and calibrate settings. Use this skill for any task involving building, extending, or troubleshooting the review app, its core pages, role-aware navigation, or the plug-in contract agents use to add their own review screens.
---

# Platform Review App

## Overview

The review app is the human side of the framework. It has no business logic of its own: every action calls a platform or agent procedure, and every list reads a view. The same app serves all six segments:

- **Core pages** are generic and driven by the registry: projects, tracker, inbox, decisions and exceptions.
- **Review screens** are contributed by each agent through a screen key in `AGENT_REGISTRY.REVIEW_SCREEN`. A new segment adds pages without touching the core.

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
5. Walk the Segment 1 pilot through the app instead of worksheets. Every decision should appear in `DECISIONS.APPROVALS` under the reviewer's name.

## Coding Conventions

- Never write SQL that changes data directly; call the procedures.
- Never hard-code segment or agent names in core pages; read `SEGMENT` and `AGENT_REGISTRY`.
- Show procedure results verbatim, including gate messages, so reviewers see exactly why an approval was blocked.
- Bind every user value as a parameter; never format it into SQL text.
- Require a comment before MODIFY, REJECT, skip and reopen, and confirm before every irreversible action.
- Keep agent payloads and long text collapsed by default; show summaries first.

## References

- `references/review-app-architecture.md`: Hosting, files, identity and rights, roles, navigation, screen loader.
- `references/review-app-core-screens.md`: Portfolio, new project, project tracker, inbox, handoff review, exceptions, settings.
- `references/review-app-screen-contract.md`: How agents contribute setup, review and settings screens.
