---
name: migration-readiness-scoring
description: This skill defines how the Data Assessment Agent turns profiling, consistency, volume, and sensitivity results into dimension scores, a readiness score, a risk level, a readiness band, and explanatory drivers using Lead Validator-calibrated configuration. Use this skill for any task involving readiness bands, scoring weights, thresholds, score versions, or explaining why a source is NOT_READY.
---

# Migration Readiness Scoring

## Overview

Scoring is the last stage of `assess_queue`. It is deterministic for the same inputs and score version, and every result carries the drivers that explain it.

## When to Use

- Calibrate weights and thresholds for an engagement.
- Explain a score or band.
- Compare runs across score versions.

## Instructions

1. Dimensions, 0 to 100:
    - **Completeness:** 100 minus the average null % over required columns (all columns if none are configured).
    - **Consistency:** passed ÷ checked across all evaluated rules. Missing when no rule could run.
    - **Volume:** 100 inside the configured range, 50 outside, 0 when empty. Without a range: 100 if non-empty, with a driver saying so.
2. Risk: HIGH for any IDENTIFIER, SENSITIVE or UNKNOWN finding; MEDIUM for QUASI_IDENTIFIER; LOW otherwise.
3. Band, using the latest `DECISIONS.ASSESSMENT_SCORING_CONFIG` row:

        READINESS = W_COMPLETENESS * COMPLETENESS + W_CONSISTENCY * CONSISTENCY + W_VOLUME * VOLUME
        NOT_READY   if any stage failed, any dimension missing, or READINESS < NOT_READY_BELOW
        CONDITIONAL if READINESS < READY_AT_OR_ABOVE or RISK = HIGH
        READY       otherwise

4. Drivers record high null rates, failed checks with counts and origin, sensitive column counts, empty sources, and every default the score relied on.
5. Calibrate with a new version so scores stay comparable:

        CALL <AGENT_DB>.ASSESSMENT.SP_SET_SCORING_CONFIG('v2', 0.40, 0.50, 0.10, 65, 85);

    Then MODIFY the handoff asking for a full rerun, and the agent uses scope `ALL`.

## Coding Conventions

- Keep weights, thresholds and `SCORE_VERSION` in configuration, never in code paths.
- Preserve dimension scores in `DIMENSION_SCORES` so every result can be explained.
- Note version changes when comparing runs.
