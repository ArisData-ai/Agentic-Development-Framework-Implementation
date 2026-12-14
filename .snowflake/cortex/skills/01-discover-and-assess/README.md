# Segment 1: Discover & Assess

Three autonomous Cortex Agents that plug into the shared platform, with the segment owner (`FW_LEAD_VALIDATOR`) approving each handoff:

    START -> REQUIREMENTS_AGENT -> [owner] -> DISCOVERY_AGENT -> [owner]
          -> DATA_ASSESSMENT_AGENT -> [owner] -> Segment 2 (DATA_MODELLING_AGENT, inactive until built)

| Agent | Object | Returns after approval | Review screen |
| --- | --- | --- | --- |
| Requirements | `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT` | Signed-off requirements baseline (`V_APPROVED_REQUIREMENTS`) | `requirements_review` |
| Discovery | `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` | Confirmed scope with inventory and dependencies (`V_CONFIRMED_SCOPE`) | `scope_review` |
| Data Assessment | `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT` | Approved sources and reviewed sensitive fields (`V_APPROVED_SOURCES`) | `readiness_review` |

## Folder Structure

    01-discover-and-assess/
    ├── README.md
    ├── SKILL.md                        build order, registry and routing rows
    ├── references/
    │   └── segment1-pilot-test.md
    ├── 01-requirements-agent/          SKILL.md, README.md, 7 references
    ├── 02-discovery-agent/             SKILL.md, README.md, 7 references
    └── 03-data-assessment-agent/       SKILL.md, README.md, 7 references

Each agent has the following references:
- one per phase, describing behaviour and rules;
- `*-data-model.md`, with tables and views;
- `*-agent-specification.md`, with the CREATE AGENT contract, tools and procedures;
- `*-review-screen.md`, describing its page in the review app.

## Known Limits

- Runs are synchronous, so each agent run has a 15-minute ceiling. Tools work in batches and resume.
- Non-Snowflake sources need an Openflow flow or export to land metadata, and their data must be in Snowflake before assessment.
