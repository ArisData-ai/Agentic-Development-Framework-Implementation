# Discovery Agent

**Segment 1: Discover & Assess · Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT`**

The Discovery Agent maps the client's systems, assets and dependencies, and checks them against the approved requirements. It runs a full sweep on its own and stops at the Lead Validator, who confirms scope before Data Assessment starts.

## How It Works

| Phase | What the agent does | Tools |
| --- | --- | --- |
| Sense | Starts or resumes a sweep; snapshots each source's metadata | `start_sweep`, `extract_source_metadata` |
| Act | Detects changes, catalogs assets, maps lineage, checks requirement coverage, traces blast radius | `catalog_assets`, `map_dependencies`, `search_catalog`, `add_finding`, `trace_impact` |
| Hand off | Generates every decision the Lead Validator must make, with recommendations and priority | `build_review_package`, `submit_handoff` |

## Source Types

| Connection method | How metadata arrives |
| --- | --- |
| `SNOWFLAKE_NATIVE` | Read live from `<DB>.INFORMATION_SCHEMA`; lineage from `ACCOUNT_USAGE.OBJECT_DEPENDENCIES` and `ACCESS_HISTORY` |
| `OPENFLOW_LANDED` | An Openflow flow writes to `DISCOVERY.METADATA_LANDING` and `DEPENDENCY_LANDING` |
| `MANUAL_EXPORT` | An approved export is loaded into the same landing tables |

## Findings

| Type | Recommendation examples |
| --- | --- |
| `SCOPE` (one per asset) | IN_SCOPE, LIKELY_OUT_OF_SCOPE (backup/temp names), INVESTIGATE (no deps, no usage) |
| `REMOVAL` | RETIRE (confirm the asset is really gone) |
| `ORPHAN_CANDIDATE` | INVESTIGATE |
| `UNDOCUMENTED`, `UNRESOLVED_DEPENDENCY`, `PARTIAL_COVERAGE` | ACKNOWLEDGE, REGISTER_SOURCE, OBTAIN_ACCESS |
| `CIRCULAR_DEPENDENCY` | INVESTIGATE |
| `REQUIREMENT_COVERAGE_GAP` (agent reasoning) | REGISTER_SOURCE |

## Folder Structure

    02-discovery-agent/
    ├── README.md
    ├── SKILL.md
    └── references/
        ├── discovery-agent-specification.md
        ├── discovery-asset-cataloging.md
        ├── discovery-data-model.md
        ├── discovery-dependency-mapping.md
        ├── discovery-review-screen.md
        ├── discovery-source-metadata-extraction.md
        └── discovery-validation-handoff.md

## Prerequisites

- Platform orchestration deployed; Requirements stage approved or skipped.
- Sources registered with owner-approved access; `FW_AGENT_SERVICE` granted read on Snowflake source databases.
- For lineage and usage evidence: `SNOWFLAKE.OBJECT_VIEWER` and `GOVERNANCE_VIEWER` (Enterprise edition for `ACCESS_HISTORY`).
- For non-Snowflake sources: an Openflow flow or export that fills the landing tables.

## Outputs

- Versioned metadata snapshots and per-sweep change sets
- Governed catalog with documentation, verification and evidence
- Dependency graph with evidence type and confidence, plus unresolved references
- Review package and Lead Validator decisions; `V_CONFIRMED_SCOPE` for Data Assessment

## Human Accountability

The agent recommends scope, retirements and orphan status. It cannot confirm any of them. Only the Lead Validator's decisions release assets downstream.
