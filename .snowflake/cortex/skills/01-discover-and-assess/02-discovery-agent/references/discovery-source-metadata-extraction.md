---
name: discovery-source-metadata-extraction
description: This skill defines how the Discovery Agent starts or resumes sweeps and captures versioned metadata snapshots per source through the start_sweep and extract_source_metadata tools, reading Snowflake INFORMATION_SCHEMA or Openflow-landed metadata. Use this skill for any task involving source registration, metadata access approval, sweep resume, snapshot contents, change hashing, or extraction failures for Snowflake, Oracle, SQL Server, Teradata, SAP, Informatica, SSIS, Airflow, or Control-M sources.
---

# Discovery Source Metadata Extraction

## Overview

This skill covers the Sense phase. Each sweep has one EXTRACT row per source plus CATALOG, DEPENDENCIES and PACKAGE rows in `DISCOVERY.DISCOVERY_SWEEP`. Each phase's status lets a later run resume exactly where the last one stopped.

## When to Use

- Register a source or change its access approval.
- Connect a non-Snowflake platform through Openflow.
- Investigate a SKIPPED, FAILED or PARTIAL source.

## Instructions

1. `start_sweep` reuses the latest sweep whose PACKAGE phase is not finished and resets any RUNNING phase. Otherwise it creates `SWP-...` with every active source PENDING. It returns `NO_SOURCES` if nothing is registered, and the agent then submits a BLOCKED handoff.
2. `extract_source_metadata` per source:
    - SKIPPED with a reason when `ACCESS_APPROVED` is false.
    - `SNOWFLAKE_NATIVE`: inserts SCHEMA, TABLE/VIEW (with columns and view definition) and PROCEDURE assets from `<DB>.INFORMATION_SCHEMA`, filtered by `SCHEMA_FILTER`.
    - Landed sources: the latest row per asset from `METADATA_LANDING`. FAILED when nothing has landed.
    - Reruns delete and replace that source's snapshot for the same sweep.
    - Status is COMPLETED, PARTIAL (some queries failed) or FAILED (nothing captured), with the error stored.
3. Openflow or export contract for landed sources:

        INSERT INTO <AGENT_DB>.DISCOVERY.METADATA_LANDING
            (SOURCE_SYSTEM_ID, ASSET_TYPE, ASSET_QUALIFIED_NAME, ATTRIBUTES, EXTRACTION_METHOD)
        SELECT '<SOURCE_ID>', 'TABLE', 'BILLING.INVOICE',
               PARSE_JSON('{"comment":"Invoices","columns":[...],"volatile":{"row_count":120000}}'),
               'OPENFLOW_ORACLE_METADATA';

4. The change hash is `SHA2(TO_JSON(attributes))`. Volatile values sit in `VOLATILE_ATTRIBUTES` (native) or under `ATTRIBUTES:volatile` (landed) and are excluded from the hash.

## Coding Conventions

- Metadata only; never land business records for discovery.
- Snowflake database names must be plain identifiers; they are validated before use.
- Keep credentials in Openflow secret management, never in landing rows or prompts.
- Never report a SKIPPED, FAILED or PARTIAL source as discovered.
