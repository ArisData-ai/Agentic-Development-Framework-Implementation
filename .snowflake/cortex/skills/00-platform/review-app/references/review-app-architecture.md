---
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
    - List the segments with `SELECT SEGMENT_NO, SEGMENT_NAME, OWNER_ROLE FROM CONTROL.SEGMENT WHERE IS_ACTIVE`.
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
    - Map each `AGENT_REGISTRY.REVIEW_SCREEN` key to `screens/<key>.py` and import it with `importlib`.
    - If a key is NULL or the module is missing, use the generic payload viewer, so a new agent can be reviewed before its screen exists.

## Coding Conventions

- Fully qualify all object names with `<AGENT_DB>`.
- Cache read-only lookups (segments, registry, roles) per session; never cache review queues or decisions.
- Show the viewer's user and active owner roles in the sidebar, so reviewers know what they can decide.
- Wrap every procedure call to show its returned status and message, and catch errors into a readable banner.
