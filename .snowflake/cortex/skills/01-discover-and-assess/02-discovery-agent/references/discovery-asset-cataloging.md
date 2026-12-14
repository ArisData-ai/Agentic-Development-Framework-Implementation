---
name: discovery-asset-cataloging
description: This skill defines how the Discovery Agent classifies changes between sweeps and upserts governed catalog records with documentation, ownership, verification, confidence, and evidence through the catalog_assets and search_catalog tools. Use this skill for any task involving the discovered asset inventory, NEW/CHANGED/REMOVED/UNVERIFIED changes, ownership handling, or keyword checks of requirement coverage.
---

# Discovery Asset Cataloging

## Overview

This skill covers the catalog part of the Act phase. `catalog_assets` turns snapshots into a consistent inventory that architects, migration leads and later agents can trust.

## When to Use

- Explain why an asset is NEW, CHANGED, REMOVAL_PENDING_REVIEW or UNVERIFIED.
- Check documentation and ownership coverage.
- Find whether required data was discovered.

## Instructions

1. `catalog_assets` refuses to run while any source is PENDING or RUNNING.
2. For each extracted source, it compares this sweep's snapshot with the last COMPLETED sweep for that source and writes `ASSET_CHANGE`. REMOVED is only trusted when this sweep's extraction was COMPLETED.
3. It MERGEs into `DISCOVERED_ASSET`:
    - `ASSET_ID = 'AST-' || UPPER(MD5(source | type | qualified name))`
    - `IS_DOCUMENTED` when a comment or description exists
    - `CONFIDENCE_LEVEL` HIGH for INFORMATION_SCHEMA, MEDIUM for landed metadata
    - evidence: extraction method, hash, sweep, owner role, volatile stats
    - owners from the source registry, and only while the catalog value is still `UNKNOWN`
4. Removed assets become `REMOVAL_PENDING_REVIEW`. They are retired only when the Lead Validator confirms the REMOVAL finding.
5. Assets of FAILED or SKIPPED sources become `UNVERIFIED` and stay in the inventory.
6. `search_catalog(project_id, keyword)` matches names, descriptions and column names. The agent uses it to compare approved data requirements with what exists, and records `REQUIREMENT_COVERAGE_GAP` findings when nothing matches.

## Coding Conventions

- Upsert with MERGE and deterministic IDs.
- Preserve source-native names and attributes.
- Never overwrite a human-confirmed owner with an extracted value.
- Apply Horizon scope tags to client objects only if the client approves (`APPLY TAG`); scope decisions already live in `DECISIONS.DISCOVERY_DECISION`.
