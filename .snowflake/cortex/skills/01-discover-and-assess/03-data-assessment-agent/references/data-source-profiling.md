---
name: data-source-profiling
description: This skill defines how the Data Assessment Agent profiles completeness, distinctness, and volume with Snowpark and runs key, format, accepted-value, and referential checks inside its assess_queue tool, using per-source inputs agreed with the Lead Validator. Use this skill for any task involving profiling results, consistency rules, inferred keys, sampling, or per-source assessment configuration.
---

# Data Source Profiling

## Overview

Profiling is the first stage `assess_queue` runs for each source. It pushes all computation into Snowflake and stores metrics only.

## When to Use

- Set expectations for a source (keys, required columns, ranges, rules).
- Explain a consistency score or a NOT_EVALUATED check.
- Profile very large tables.

## Instructions

1. `enqueue_confirmed_scope(project_id, run_id, scope)` queues TABLE and VIEW assets from `DISCOVERY.V_CONFIRMED_SCOPE`.
    - `scope` is `ALL`, or `NOT_YET_ACCEPTED`, which skips sources whose latest decision is ACCEPT.
    - The object is `LANDED_OBJECT_FQN` from the source config if set; otherwise the qualified name for SNOWFLAKE_NATIVE sources; otherwise NULL.
    - A NULL object is queued NOT_EVALUATED and immediately gets a NOT_READY score row with the reason, so the Lead Validator still decides on it.
    - The tool returns `NOTHING_IN_SCOPE` when nothing is queued.
    - `assess_queue(run_id, max_sources)` handles PENDING rows, up to `ASSESS_MAX_SOURCES_PER_CALL` per call. For each source it runs profile, rules, classify and score, each wrapped so a failure is recorded in `ASSESSMENT_RUNS` and the queue continues. It returns `remaining`.
2. Per-source inputs live in `DECISIONS.SOURCE_ASSESSMENT_CONFIG`. They are set by the Lead Validator and the latest row wins:

        CALL <AGENT_DB>.ASSESSMENT.SP_SET_SOURCE_CONFIG('<ASSET_ID>', '{
          "key_columns": ["CUSTOMER_ID"],
          "required_columns": ["CUSTOMER_ID", "EMAIL"],
          "expected_min_rows": 1000, "expected_max_rows": 5000000,
          "accepted_values": {"STATUS": ["A", "I"]},
          "format_rules": {"EMAIL": "^[^@]+@[^@]+\\.[^@]+$"},
          "referential_rules": [{"column": "REGION_ID", "parent_fqn": "DB.S.REGIONS", "parent_column": "REGION_ID"}],
          "sample_pct": 10}');

3. Profiling runs one aggregate query: row count, then non-null count and `APPROX_COUNT_DISTINCT` per column. Types that reject distinct counts fall back to null counts. Results go to `PROFILE_RESULTS` with `IS_APPROX` and `SAMPLE_PCT`.
4. Key uniqueness uses configured keys first, then declared primary keys (`SHOW PRIMARY KEYS`), then up to 3 inferred keys (`*_ID`, `*_KEY`, `*_CODE` with no nulls and at least 98% distinct). Origins are recorded as CONFIGURED, DECLARED or INFERRED.
5. Format, accepted-value and referential checks run only when configured, on the full table.
6. A check that cannot run (column missing, invalid rule, error) is stored as NOT_EVALUATED with the reason. It never counts as a pass.

## Coding Conventions

- Never collect full tables to the client; aggregate in Snowflake.
- Label approximate counts and sampling.
- Store metrics only, never raw values.
- Validate object and column names against the table schema before building queries.
