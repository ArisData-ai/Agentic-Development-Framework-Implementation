---
name: data-sensitivity-classification
description: This skill defines how the Data Assessment Agent classifies source columns with SYSTEM$CLASSIFY inside assess_queue, applies system tags when privileges allow, flags low-confidence and suspiciously named columns for manual review, and records sensitivity findings for risk scoring and the Governance Agent. Use this skill for any task involving PII detection, privacy categories, classification failures, or sensitive field lists.
---

# Data Sensitivity Classification

## Overview

Classification is the second stage of `assess_queue`. It finds sensitive fields early so compliance can review them before data reaches a pipeline. Masking and access policies stay with the Governance Agent in Segment 2.

## When to Use

- Explain a source's risk level.
- Review fields flagged for manual review.
- Hand reviewed sensitive fields to governance.

## Instructions

1. The tool calls `SYSTEM$CLASSIFY('<fqn>', {'auto_tag': true, 'sample_count': N})`. If tagging is not permitted it retries without `auto_tag`. Sample size and auto-tagging come from `CONTROL.TBL_FRAMEWORK_CONFIG`.
2. Each recommended column is stored in `SENSITIVITY_FINDINGS` with semantic category, privacy category and confidence. LOW confidence sets `NEEDS_MANUAL_REVIEW`.
3. Columns whose names suggest personal or financial data but received no classification are stored as `UNKNOWN` with manual review. Examples: EMAIL, PHONE, DOB, ADDRESS, SALARY, ACCOUNT, PASSPORT, GENDER, DIAGNOSIS, NAME.
4. If classification fails entirely, one `*` row is stored as `UNKNOWN`, the CLASSIFY stage is FAILED, and the source cannot be READY.
5. After the Lead Validator accepts or downgrades a source, its fields appear in `ASSESSMENT.V_REVIEWED_SENSITIVE_FIELDS` as design input for governance.

## Coding Conventions

- Store column names and categories only, never sample values.
- Treat UNKNOWN and ambiguous results as sensitive until a reviewer confirms otherwise.
- Keep classification separate from policy creation.
- Grant `SNOWFLAKE.CLASSIFICATION_ADMIN` to the agent role; `APPLY TAG` is optional.
