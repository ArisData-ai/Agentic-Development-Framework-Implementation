# Platform Review App

**Streamlit in Snowflake app shared by all six segments: `<AGENT_DB>.APP.DELIVERY_REVIEW_APP`**

This is where people work with the framework:
- delivery leads create projects and upload client material;
- everyone tracks progress;
- segment owners approve, send back or reject each agent's work, skip or reopen stages, and calibrate settings.

## Who Uses What

| Page | Purpose | Calls |
| --- | --- | --- |
| Portfolio | All projects and where each stands | `PROJECT`, `V_AGENT_STAGE_STATUS` |
| New project | Create a project, then each agent's setup step, then start | `SP_CREATE_PROJECT`, agent setup procedures, `SP_START_PROJECT` |
| Project | Stage tracker across segments, timeline, runs | `V_AGENT_STAGE_STATUS`, `AUDIT_LOG`, `AGENT_RUNS` |
| Review inbox | Handoffs waiting for the viewer's decision | `V_REVIEW_QUEUE` |
| Handoff review | The agent's own review screen plus Approve / Modify / Reject | Agent screen, `SP_RECORD_DECISION` |
| Exceptions | Skip, reopen after a scope change, retry a failure | `SP_SKIP_AGENT`, `SP_REOPEN_AGENT`, `SP_RETRY_AGENT` |
| Settings | Framework config, plus each agent's calibration | Agent settings procedures |

## How Segments Plug In

The core pages never name an agent. Each agent sets a `REVIEW_SCREEN` key in `AGENT_REGISTRY` and supplies `screens/<key>.py`, described in its own `*-review-screen.md` reference. Segment 1 contributes:

| Key | Agent | What the reviewer does |
| --- | --- | --- |
| `requirements_review` | Requirements | Approve, edit or reject requirements; resolve contradictions; copy client questions |
| `scope_review` | Discovery | Confirm or reject assets in scope, in bulk or one by one; check coverage and lineage |
| `readiness_review` | Data Assessment | Accept, downgrade or send back sources; review PII and drivers |

## Identity

The app runs every call with the viewer's own user and role (caller's rights), so each approval is recorded under the reviewer's name and role checks really apply. If caller's rights aren't available in the account, the build stops and says so instead of recording approvals as the app owner.

## Folder Structure

    00-platform/review-app/
    ├── README.md
    ├── SKILL.md
    └── references/
        ├── review-app-architecture.md
        ├── review-app-core-screens.md
        └── review-app-screen-contract.md
