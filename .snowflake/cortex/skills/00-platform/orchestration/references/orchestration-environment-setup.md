---
name: orchestration-environment-setup
description: This skill defines the one-time platform environment Cortex Code creates in a client's Snowflake account for the agentic delivery framework, including roles, account privileges, warehouse, database, platform schemas, the standard grant pattern every agent schema follows, and read access to client source databases. Use this skill for any task involving initial framework setup, role design, adding a segment approver role, privilege errors, or granting agents access to a new source database.
---

# Orchestration Environment Setup

## Overview

The client's ACCOUNTADMIN creates a user for our team member. Everything else is created by Cortex Code from this skill. No account setup is in scope. The design has one rule that matters most: the role agents run as can read human decisions but never write them.

## When to Use

- First deployment in a client account.
- An agent tool fails with a privilege error.
- A new source database must be discovered and assessed.

## Instructions

1. Use three placeholders throughout: `<AGENT_DB>`, `<AGENT_SCHEMA>` (holds the agent objects), and `<AGENT_WH>`. Ask the user for their values before generating anything.

### Schema and object names in this account

Wherever any skill names a schema, table or view, use the names below, and fully qualify every
object (for example DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS).

| Name in the skills | Name in this account |
| --- | --- |
| `CONTROL` | `SCH_CONTROL` |
| `DECISIONS` | `SCH_DECISIONS` |
| `APP` | `SCH_APP` |
| `<AGENT_SCHEMA>` | `SCH_AGENTIC_FW` |
| `REQUIREMENTS` | `SCH_REQUIREMENTS` |
| `DISCOVERY` | `SCH_DISCOVERY` |
| `ASSESSMENT` | `SCH_ASSESSMENT` |
| Every table, e.g. `AGENT_RUNS`, `APPROVALS`, `BUSINESS_OBJECTIVE` | `TBL_` + name, e.g. `TBL_AGENT_RUNS`, `TBL_APPROVALS`, `TBL_BUSINESS_OBJECTIVE` |
| Every view, e.g. `V_REVIEW_QUEUE`, `V_CONFIRMED_SCOPE` | `VW_` + name without `V_`, e.g. `VW_REVIEW_QUEUE`, `VW_CONFIRMED_SCOPE` |

Unchanged: column names, streams (`AGENT_RUN_REQUEST_STREAM`), tasks (`TSK_`), procedures (`SP_`, `TOOL_`),
agent names, tool names and review screen keys.

This applies to DDL, grants, procedure bodies, tool identifiers in tool_resources, registry rows
(AGENT_FQN, GATE_PROCEDURE) and Streamlit queries.

2. As ACCOUNTADMIN, create the roles and hierarchy:

    | Role | Purpose | Granted to |
    | --- | --- | --- |
    | `FW_ADMIN` | Deploys and owns framework objects | `SYSADMIN` |
    | `FW_AGENT_SERVICE` | Runs the dispatcher task; every agent tool runs as this role | `FW_ADMIN` |
    | `FW_LEAD_VALIDATOR` | Segment 1 owner and approver; also creates projects in the app | `FW_ADMIN` |
    | `FW_READER` | Read-only visibility | `FW_AGENT_SERVICE`, `FW_LEAD_VALIDATOR` |

3. Grant account privileges:
    - `CREATE DATABASE` and `CREATE WAREHOUSE` to `FW_ADMIN`.
    - `EXECUTE TASK` to `FW_AGENT_SERVICE`.
    - Database roles to `FW_AGENT_SERVICE`: `SNOWFLAKE.CORTEX_USER`, `SNOWFLAKE.CLASSIFICATION_ADMIN`, `SNOWFLAKE.OBJECT_VIEWER` (OBJECT_DEPENDENCIES) and `SNOWFLAKE.GOVERNANCE_VIEWER` (ACCESS_HISTORY).
    - `SNOWFLAKE.CORTEX_USER` to `FW_ADMIN` as well.
    - Optional: `APPLY TAG ON ACCOUNT` to `FW_AGENT_SERVICE`, so classification can auto-tag.
   Each later segment adds its own owner role in the same way, for example `FW_LEAD_ARCHITECT` for Architect & Design. Grant it `FW_READER`, grant it to `FW_ADMIN`, and give it the same DECISIONS and CONTROL grants as `FW_LEAD_VALIDATOR`. A segment's SKILL.md names its owner role.

4. As `FW_ADMIN`, create:
    - the warehouse `<AGENT_WH>` (XSMALL, auto-suspend 60, auto-resume, initially suspended), with USAGE for every framework role;
    - the database `<AGENT_DB>`;
    - the platform schemas `CONTROL`, `DECISIONS`, `<AGENT_SCHEMA>` (agent objects) and `APP` (review app).
5. Add future grants on the platform schemas before any table exists:

    | Schema | FW_AGENT_SERVICE | Segment owner roles | FW_READER |
    | --- | --- | --- | --- |
    | CONTROL | SELECT, INSERT, UPDATE, DELETE, TRUNCATE on tables; USAGE on procedures | explicit grants only | SELECT on tables and views |
    | DECISIONS | SELECT (through FW_READER) | INSERT on tables | SELECT on tables and views |

6. Standard pattern for an agent's working schema. Every agent applies it to the schema it creates, such as `REQUIREMENTS`, `DISCOVERY` or `ASSESSMENT`:
    - `CREATE SCHEMA IF NOT EXISTS <AGENT_DB>.<SCHEMA>`;
    - USAGE on the schema to `FW_READER`;
    - future SELECT, INSERT, UPDATE, DELETE and TRUNCATE on tables, and USAGE on procedures, to `FW_AGENT_SERVICE`;
    - future SELECT on tables and views to `FW_READER`.

7. For every client database registered as a SNOWFLAKE_NATIVE source, grant `FW_AGENT_SERVICE`:
    - USAGE on the database, and on all and future schemas;
    - SELECT on all and future tables and views.

8. The client's admin assigns each segment owner role to its reviewers and `FW_ADMIN` to the delivery engineer.

## Coding Conventions

- Grant to roles, never to users.
- Never grant UPDATE or DELETE on `DECISIONS` to anyone but `FW_ADMIN`.
- Agents never get a segment owner role, and owners never get `FW_AGENT_SERVICE`.
- Keep the setup idempotent (`IF NOT EXISTS`), so it can be rerun safely.
- Confirm Cortex Agents, AI functions and Cortex Search are available in the client's region before building.
