---
name: discovery-review-screen
description: This skill defines the Discovery Agent's pages in the shared review app under screen key scope_review, covering source registration and access approval during project setup, the scope and findings review with bulk and single decisions, coverage, and impact views. Use this skill for any task involving building or changing screens/scope_review.py.
---

# Scope Review Screen

## Overview

Screen key `scope_review`. It follows the platform screen contract. The owner confirms what is in scope, using the agent's recommendations, coverage and lineage as evidence.

## When to Use

- Build or change `screens/scope_review.py`.
- Explain scope review to reviewers.

## Instructions

1. **`render_setup(conn, project_id)`**
    - **Register a source:**
        - fields for name, technology, connection method, Snowflake database and schema filter (native only), business and technical owner, environment, and access approved;
        - saved with `DISCOVERY.SP_REGISTER_SOURCE(...)`, using the argument order from the agent specification.
    - **Registered sources** from `DISCOVERY.SOURCE_SYSTEM`, with an access toggle that calls `DISCOVERY.SP_SET_SOURCE_ACCESS(SOURCE_SYSTEM_ID, ACCESS_APPROVED)`.
    - Explain that non-Snowflake sources need an Openflow flow or export to land metadata first.
2. **`render_review(conn, project_id, handoff)`**
    - Find the sweep: `PAYLOAD:sweep_id`, else the PACKAGE row for the handoff's RUN_ID in `DISCOVERY.DISCOVERY_SWEEP`.
    - **Coverage banner** from `DISCOVERY.V_SWEEP_COVERAGE`: each source's status. Anything not COMPLETED is shown in red with its error.
    - **Inventory and changes:** counts by source and asset type, and NEW, CHANGED, REMOVED and UNVERIFIED counts from the payload.
    - **Findings** from `DISCOVERY.V_FINDING_STATUS` for the sweep:
        - grouped by type, then recommendation, ordered by priority;
        - columns: summary, recommendation (labelled "Agent recommends"), priority, evidence (collapsed) and decision status.
    - **Bulk decision bar** per type and recommendation group: a decision status and a required rationale, then `DISCOVERY.SP_DECIDE_DISCOVERY_BULK(SWEEP_ID, FINDING_TYPE, RECOMMENDATION, DECISION_STATUS, RATIONALE)`.
    - **Single decision** per finding: `DISCOVERY.SP_DECIDE_DISCOVERY_FINDING(FINDING_ID, DECISION_STATUS, RATIONALE)`, where the status is CONFIRMED, REJECTED, DISPUTED or NEEDS_MORE_EVIDENCE.
    - **Impact view:** select an asset to list its downstream and upstream assets. Call `DISCOVERY.TOOL_TRACE_IMPACT(ASSET_ID, DIRECTION, MAX_DEPTH)`, which is read-only and runs as the viewer.
    - **Requirement coverage:** list REQUIREMENT_COVERAGE_GAP findings next to the requirement text from `REQUIREMENTS.V_APPROVED_REQUIREMENTS`.
    - **Ready to approve:**
        - 0 findings PENDING;
        - 0 findings DISPUTED or NEEDS_MORE_EVIDENCE (otherwise suggest Modify);
        - at least 1 asset confirmed in scope.
3. **`render_settings(conn, project_id)`**: the source registry and access toggles, the same as setup, for changes mid-project.

## Coding Conventions

- Bulk actions show how many findings they will affect before running.
- Keep REMOVAL and ORPHAN findings visually distinct: confirming them means retiring an asset.
- Never show business records; only metadata from the catalog.
