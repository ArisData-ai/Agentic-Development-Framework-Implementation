---
name: segment1-discover-and-assess
description: This skill defines Segment 1, Discover & Assess, as a plug-in to the platform, including its owner role, agent build order, registry and routing rows, and the pilot test that proves it end to end. Use this skill for any task involving building, registering, re-registering, or testing the Requirements, Discovery, and Data Assessment agents as one segment.
---

# Segment 1: Discover & Assess

## Overview

Segment 1 turns a client's unclear starting point into three approved outputs: what they need (requirements baseline), what they have (confirmed scope), and which of it is fit to build on (approved sources). It runs on the shared platform and adds only its own agents, schemas and rows.

    START -> REQUIREMENTS_AGENT -> DISCOVERY_AGENT -> DATA_ASSESSMENT_AGENT -> (Segment 2) DATA_MODELLING_AGENT

- **Owner role:** `FW_LEAD_VALIDATOR` approves every Segment 1 handoff.
- **Exit contract for Segment 2:** `ASSESSMENT.V_APPROVED_SOURCES`, `ASSESSMENT.V_REVIEWED_SENSITIVE_FIELDS`, `REQUIREMENTS.V_APPROVED_REQUIREMENTS` and `DISCOVERY.V_CONFIRMED_SCOPE`.

## When to Use

- Build Segment 1 after the platform exists.
- Re-register the segment after changing an agent.
- Run the Segment 1 pilot.

## Instructions

1. Confirm the platform orchestration is built (`00-platform/orchestration/SKILL.md`, steps 1 to 4).
2. Build the agents in order, each with its own SKILL.md:
    1. `01-requirements-agent/SKILL.md`
    2. `02-discovery-agent/SKILL.md`
    3. `03-data-assessment-agent/SKILL.md`
3. Register the segment with MERGE, so reruns are safe:

    **`CONTROL.TBL_SEGMENT`**

    | SEGMENT_NO | SEGMENT_NAME | OWNER_ROLE |
    | --- | --- | --- |
    | 1 | Discover & Assess | FW_LEAD_VALIDATOR |

    **`CONTROL.TBL_AGENT_REGISTRY`** (APPROVER_ROLE is `FW_LEAD_VALIDATOR` for all four)

    | AGENT_NAME | AGENT_FQN | SEG.SEQ | GATE_PROCEDURE | REVIEW_SCREEN | IS_ACTIVE |
    | --- | --- | --- | --- | --- | --- |
    | REQUIREMENTS_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT` | 1.1 | `<AGENT_DB>.REQUIREMENTS.SP_GATE_REQUIREMENTS` | `requirements_review` | TRUE |
    | DISCOVERY_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` | 1.2 | `<AGENT_DB>.DISCOVERY.SP_GATE_DISCOVERY` | `scope_review` | TRUE |
    | DATA_ASSESSMENT_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.DATA_ASSESSMENT_AGENT` | 1.3 | `<AGENT_DB>.ASSESSMENT.SP_GATE_ASSESSMENT` | `readiness_review` | TRUE |
    | DATA_MODELLING_AGENT | `<AGENT_DB>.<AGENT_SCHEMA>.DATA_MODELLING_AGENT` | 2.1 | none | none | FALSE (placeholder until Segment 2 exists) |

    **`CONTROL.TBL_SEGMENT_ROUTING`**

    | FROM_AGENT | TO_AGENT |
    | --- | --- |
    | START | REQUIREMENTS_AGENT |
    | REQUIREMENTS_AGENT | DISCOVERY_AGENT |
    | DISCOVERY_AGENT | DATA_ASSESSMENT_AGENT |
    | DATA_ASSESSMENT_AGENT | DATA_MODELLING_AGENT |

4. If the dispatcher task is not running yet, resume it as `FW_AGENT_SERVICE`.
5. Run `references/segment1-pilot-test.md` end to end and report what each agent produced.

## Coding Conventions

- Never edit platform objects from a segment; only add rows and segment-owned schemas.
- Keep agent names, gate procedures and review screen keys exactly as listed; the platform and the review app depend on them.
- When Segment 2 is built, its skill activates `DATA_MODELLING_AGENT`, and nothing in Segment 1 changes.

## References

- `references/segment1-pilot-test.md`: Demo source data, steps, expected findings, and non-ideal paths.
