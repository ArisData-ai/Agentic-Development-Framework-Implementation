---
name: discovery-dependency-mapping
description: This skill defines how the Discovery Agent builds the dependency graph from Snowflake OBJECT_DEPENDENCIES, ACCESS_HISTORY write lineage, and landed dependency metadata, keeps unresolved references as exceptions, and traces impact, cycles, and orphans through the map_dependencies and trace_impact tools. Use this skill for any task involving lineage evidence, blast radius, circular dependencies, orphan detection, or missing upstream sources.
---

# Discovery Dependency Mapping

## Overview

This skill covers the lineage part of the Act phase. Only cataloged assets are linked. Anything else stays visible as an exception, because a reference to an uncataloged object often means a source is missing from scope.

## When to Use

- Understand where an edge came from and how confident it is.
- Find the blast radius of an asset.
- Explain an orphan or unresolved-dependency finding.

## Instructions

1. `map_dependencies` runs after `catalog_assets` and collects evidence per extracted source:

    | Evidence type | Source | Confidence |
    | --- | --- | --- |
    | `SNOWFLAKE_OBJECT_DEPENDENCIES` | `ACCOUNT_USAGE.OBJECT_DEPENDENCIES` (views, references) | HIGH |
    | `ACCESS_HISTORY_WRITE` | `ACCOUNT_USAGE.ACCESS_HISTORY`, last 30 days of writes | MEDIUM |
    | `LANDED_METADATA` | `DISCOVERY.DEPENDENCY_LANDING` | MEDIUM |

2. Edges resolve by qualified name to catalog assets of the project and MERGE into `ASSET_DEPENDENCY`. Unmatched references go to `DEPENDENCY_EXCEPTION`.
3. For fully extracted sources, edges not seen in this sweep become `IS_CURRENT = FALSE`.
4. If an evidence source is unavailable (edition, privileges), the phase is PARTIAL and the warning is returned. `ACCOUNT_USAGE` can lag up to 3 hours.
5. `trace_impact(asset_id, direction, max_depth)` walks the graph with cycle protection and a depth limit of 20 or less.
6. `build_review_package` uses the graph for:
    - **Priority:** 10 points per downstream dependent and 5 per upstream dependency.
    - **Orphans:** an asset is flagged only when it has no current edges and no access in `USAGE_LOOKBACK_DAYS`. Without usage evidence nothing is labelled an orphan.
    - **Cycles:** depth-first search over current edges, up to 20 cycles.

## Coding Conventions

- Upstream feeds downstream, consistently.
- Store evidence for every edge; never guess relationships.
- Treat orphan status as a finding; retirement needs human review.
