---
name: requirements-governance-lineage
description: This skill defines how the Requirements Agent keeps intake governed and requirement lineage auditable through framework roles, Snowflake Horizon tags, masking and row access policies, append-only decision tables, and the traceability view. Use this skill for any task involving RBAC for requirements data, sensitive intake text, project-level access, audit evidence, or objective-to-source-to-decision lineage.
---

# Requirements Governance and Lineage

## Overview

Every approved requirement traces to its objective, its source chunks, the Lead Validator's decision, and a baseline version. Grants make sure no agent can produce that decision.

## When to Use

- Review who can see intake or decisions.
- Prove where a requirement came from.
- Produce audit or compliance evidence.

## Instructions

1. Roles come from the orchestration environment setup: `FW_AGENT_SERVICE` (agent tools), `FW_LEAD_VALIDATOR` (decisions), `FW_READER` (read-only), `FW_ADMIN` (deploy).
2. Intake tables carry `REQUIREMENTS.SENSITIVITY = 'CONFIDENTIAL'`.
3. `MASK_INTAKE_TEXT` masks `PARSED_TEXT` and `CHUNK_TEXT` for everyone except the Lead Validator, the agent service and the admin role that owns the search service.
4. `PROJECT_ACCESS` limits `REQUIREMENT` rows to roles mapped in `CONTROL.TBL_PROJECT_ROLE_MAP`. `SP_CREATE_PROJECT` maps the validator and reader roles.
5. Trace any requirement:

        SELECT * FROM <AGENT_DB>.REQUIREMENTS.V_REQUIREMENT_TRACE
        WHERE REQUIREMENT_ID = '<REQ_ID>' ORDER BY VERSION;

6. `SP_GATE_REQUIREMENTS` blocks sign-off when an approved requirement has no source row.
7. Use `CONTROL.TBL_AUDIT_LOG` for agent steps and decisions, and Horizon access history for who read governed intake.
8. Align stage and table retention with client policy and legal holds.

## Coding Conventions

- Grant to roles only, never to users.
- Keep restricted source text out of handoffs, logs and notifications; summarise instead.
- Test masking and row access with each role before go-live. Masking on `CHUNK_TEXT` relies on the search service refreshing as `FW_ADMIN`; confirm search results after deployment.
- Treat missing lineage as a release-blocking defect.
