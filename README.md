# Agentic Development Framework – Implementation

Code that Cortex Code generated from the Agentic Delivery Framework skills, for ArisData's internal Snowflake account.
Segment 1 (Discover & Assess) first. Plan: Segment 1 implementation plan (Maham & Aditya).

## Skills in use

- Source: skills repo
- Copy lives in `.snowflake/cortex/skills/` (Cortex Code reads it from here)
- Skill fixes: change the skills repo first, copy the file here, regenerate, commit both together

## Placeholders

| Placeholder | Value |
| --- | --- |
| `<AGENT_DB>` | `DB_AGENTIC_FW` |
| `<AGENT_SCHEMA>` | `SCH_AGENTIC_FW` |
| `<AGENT_WH>` | `WH_AGENTIC_FW` (XSMALL, auto-suspend 60 s) |
| `LLM_MODEL` | `claude-sonnet-4-5` |

## Schema names

| In the skills | In this account |
| --- | --- |
| `CONTROL` | `SCH_CONTROL` |
| `DECISIONS` | `SCH_DECISIONS` |
| `APP` | `SCH_APP` |
| `<AGENT_SCHEMA>` | `SCH_AGENTIC_FW` |
| `REQUIREMENTS` | `SCH_REQUIREMENTS` |
| `DISCOVERY` | `SCH_DISCOVERY` |
| `ASSESSMENT` | `SCH_ASSESSMENT` |



## Roles

| Role | Used for |
| --- | --- |
| `FW_ADMIN` | Build and own all framework objects |
| `FW_AGENT_SERVICE` | Runs agents, tools and the dispatcher task; can read but never write SCH_DECISIONS |
| `FW_LEAD_VALIDATOR` | Segment 1 approver; creates and starts projects |
| `FW_READER` | Read-only |

Both developers hold FW_ADMIN and FW_LEAD_VALIDATOR. Build as FW_ADMIN, approve as FW_LEAD_VALIDATOR.

## Repo layout

| Folder | Contents |
| --- | --- |
| `00-environment/` | Roles, grants, warehouse, database, schemas |
| `00-platform/control-plane/` | Control tables, stream, config seed, views, grants |
| `00-platform/shared-tools/` | get_project_context, submit_handoff, log_step |
| `00-platform/runtime-procedures/` | Run, dispatch, decide, route, skip/reopen/retry, project procedures |
| `01-discover-and-assess/` | Requirements, Discovery and Data Assessment agents |
| `seeds/` | DEV SEED scripts, clean and pilot datasets |