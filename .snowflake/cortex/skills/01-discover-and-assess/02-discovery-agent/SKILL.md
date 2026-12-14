---
name: discovery-agent-orchestration
description: This skill defines the Discovery Agent, a Cortex Agent that autonomously sweeps registered source systems into a governed inventory, dependency map, and scope review package through custom tools over INFORMATION_SCHEMA, Openflow-landed metadata, and Snowflake Horizon lineage. Use this skill for any task involving deploying, running, chaining, resuming, or troubleshooting the Discovery Agent, source registration, sweep coverage, requirement coverage checks, or Lead Validator scope decisions.
---

# Discovery Agent Orchestration

## Overview

The Discovery Agent is the second agent in Segment 1. It is created as `<AGENT_DB>.<AGENT_SCHEMA>.DISCOVERY_AGENT` and runs after the requirements baseline is approved, or after the stage before it is skipped.

It closes the evidence gap about what the client actually has. It sweeps every registered source, catalogs assets, maps dependencies, checks that the data each approved requirement needs was found, and packages every decision the Lead Validator must make. All of this stays within Snowflake. Snowflake sources are read through `INFORMATION_SCHEMA` and `ACCOUNT_USAGE`. Other platforms are read from metadata that Openflow or an approved export lands in `DISCOVERY.METADATA_LANDING` and `DISCOVERY.DEPENDENCY_LANDING`.

## When to Use

- Deploy or redeploy the Discovery Agent.
- Register sources or approve metadata access for a project.
- Run, resume or revise a sweep.
- Review and confirm scope as the Lead Validator.

## Instructions

1. Build with Cortex Code after the platform orchestration exists, in this order:
    - objects from `references/discovery-data-model.md`;
    - tool procedures from `references/discovery-agent-specification.md`, with behaviour from the extraction, cataloging, dependency and handoff references;
    - human-side procedures and the gate `SP_GATE_DISCOVERY` from `references/discovery-validation-handoff.md`;
    - the CREATE AGENT statement from `references/discovery-agent-specification.md`.

2. Register sources through the app. Only sources with `ACCESS_APPROVED = TRUE` are extracted:

        CALL <AGENT_DB>.DISCOVERY.SP_REGISTER_SOURCE('<PROJECT_ID>', 'CRM', 'SNOWFLAKE',
             'SNOWFLAKE_NATIVE', 'CRM_DB', '%', 'Sales Ops', 'Platform Team', TRUE, 'PROD');
        CALL <AGENT_DB>.DISCOVERY.SP_REGISTER_SOURCE('<PROJECT_ID>', 'Billing', 'ORACLE',
             'OPENFLOW_LANDED', NULL, NULL, 'Finance', 'DBA Team', TRUE, 'PROD');

    Grant `FW_AGENT_SERVICE` read access to each Snowflake source database (see the orchestration environment setup reference).

3. The agent runs this sequence:

        get_project_context -> start_sweep -> extract_source_metadata (per source)
        -> catalog_assets -> map_dependencies
        -> search_catalog + add_finding (requirement coverage) -> trace_impact (key assets)
        -> build_review_package -> submit_handoff

    A sweep that stops midway resumes on the next run without repeating completed phases.

4. The Lead Validator decides findings one by one or in bulk:

        CALL <AGENT_DB>.DISCOVERY.SP_DECIDE_DISCOVERY_BULK('<SWEEP_ID>', 'SCOPE', 'IN_SCOPE', 'CONFIRMED', 'Agreed with client');
        CALL <AGENT_DB>.DISCOVERY.SP_DECIDE_DISCOVERY_FINDING('<FINDING_ID>', 'REJECTED', 'Backup table');

5. Approving the handoff runs `SP_GATE_DISCOVERY`. Every finding in the sweep must be CONFIRMED or REJECTED, and at least one asset must be in scope. DISPUTED or NEEDS_MORE_EVIDENCE means MODIFY, and the agent gathers more evidence.
6. The Data Assessment Agent reads only `DISCOVERY.V_CONFIRMED_SCOPE`.

## Coding Conventions

- Capture metadata only, never business records.
- Use deterministic asset IDs: `AST-` plus MD5 of source, type and qualified name.
- Keep snapshots append-only; exclude volatile values (row counts, bytes, last altered) from the change hash.
- Mark inaccessible assets UNVERIFIED, never REMOVED.
- Never infer owners; take them from the registry or a person.
- Fully qualify objects and parameterize source values.

## References

- `references/discovery-review-screen.md`: Review app screen `scope_review`: setup, review and settings pages.
- `references/discovery-data-model.md`: Tables, views, ID and phase rules.
- `references/discovery-agent-specification.md`: CREATE AGENT contract, instructions, tools, procedure signatures.
- `references/discovery-source-metadata-extraction.md`: Registration, access, snapshots, change detection.
- `references/discovery-asset-cataloging.md`: Catalog upsert, documentation status, removal and verification.
- `references/discovery-dependency-mapping.md`: Lineage evidence, exceptions, impact tracing, cycles, orphans.
- `references/discovery-validation-handoff.md`: Review package, decisions, gate, confirmed scope.
