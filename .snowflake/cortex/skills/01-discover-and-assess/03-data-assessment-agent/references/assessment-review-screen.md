---
name: assessment-review-screen
description: This skill defines the Data Assessment Agent's pages in the shared review app under screen key readiness_review, covering the per-source readiness review with drivers, sensitive fields, agent recommendations, and decisions, run comparison, and settings for scoring versions and per-source assessment inputs. Use this skill for any task involving building or changing screens/readiness_review.py.
---

# Readiness Review Screen

## Overview

Screen key `readiness_review`. It follows the platform screen contract. The owner decides which sources are fit to design on, under which conditions, and which go back to the client for fixes.

## When to Use

- Build or change `screens/readiness_review.py`.
- Explain readiness review to reviewers.

## Instructions

1. **`render_setup`** is not defined: assessment inputs are set in settings once Discovery has confirmed scope.
2. **`render_review(conn, project_id, handoff)`**, with `RUN_ID = handoff.RUN_ID`:
    - **Summary:** counts by band and risk, and score version (from the payload).
    - **Source cards** from `ASSESSMENT.V_REVIEW_PACKAGE` for the run, NOT_READY first. Each card shows:
        - object, source system and owner;
        - completeness, consistency and volume, plus the readiness score and band;
        - risk level;
        - the drivers list;
        - checks not evaluated;
        - sensitive fields: column, category and confidence, with manual-review flags highlighted;
        - "Agent recommends" with its rationale.
    - **Decision form** per source: decision (ACCEPT, DOWNGRADE or RETURN_FOR_REMEDIATION), final band, a required rationale, and conditions. Conditions are required for RETURN_FOR_REMEDIATION and prefilled from the agent rationale for DOWNGRADE. Saved with `ASSESSMENT.SP_DECIDE_ASSESSMENT(RUN_ID, SOURCE_ID, DECISION, FINAL_BAND, RATIONALE, CONDITIONS)`.
    - **Compare runs:** for a source with earlier runs, show readiness and band per run from `ASSESSMENT.ASSESSMENT_SCORES`, noting score-version changes.
    - **Ready to approve:** every source in the run decided, and at least 1 accepted or downgraded.
3. **`render_settings(conn, project_id)`**
    - **Scoring version:** the active row from `ASSESSMENT.V_ACTIVE_SCORING_CONFIG`. Create a new version with `ASSESSMENT.SP_SET_SCORING_CONFIG(SCORE_VERSION, W_COMPLETENESS, W_CONSISTENCY, W_VOLUME, NOT_READY_BELOW, READY_AT_OR_ABOVE)`.
    - **Per-source inputs:**
        - pick a source from `DISCOVERY.V_CONFIRMED_SCOPE`;
        - fill a form for key columns, required columns, row range, accepted values, format rules, referential rules, sample % and landed object;
        - the form builds JSON for `ASSESSMENT.SP_SET_SOURCE_CONFIG(SOURCE_ID, CONFIG_JSON)` and shows the latest saved config from `V_SOURCE_CONFIG`.
    - Note that changes apply on the next run: send the handoff back with Modify, asking for a full rerun.

## Coding Conventions

- Never display sample data values; metrics, column names and categories only.
- Treat UNKNOWN or low-confidence sensitivity as sensitive in the visuals.
- Show the decision and decider on each card once decided.
