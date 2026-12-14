---
name: requirements-extraction-prioritization
description: This skill defines how the Requirements Agent extracts cited functional and data requirements, detects conflicts, duplicates, ambiguity and gaps, performs its own objective coverage analysis, and ranks requirements through the extract_requirements, detect_findings, add_finding, revise_requirement, and prioritize_requirements tools. Use this skill for any task involving the extraction contract, finding types and severities, clarification questions, revision runs, or prioritization weights.
---

# Requirements Extraction and Prioritization

## Overview

This skill covers the Act phase. Deterministic tools give complete coverage of the intake; the agent's own reasoning adds the judgement a business analyst would apply, such as whether each objective is really supported.

## When to Use

- Change the extraction prompt or contract.
- Understand why a finding was raised or why it blocks approval.
- Recalibrate ranking.
- Handle reviewer comments in a REVISION run.

## Instructions

1. `extract_requirements` sends unprocessed chunks to `AI_COMPLETE`, one document at a time in batches of `EXTRACTION_BATCH_CHUNKS`, with this contract:

        {"requirements": [{"type": "FUNCTIONAL | DATA", "statement": "The system must ...",
          "acceptance_criteria": null, "objective_id": null, "is_mandatory": false,
          "is_testable": true, "source_chunk_ids": ["DOC-...-C0001"], "confidence": 0.8}]}

    It rejects items with an invalid type, an empty statement, or no citation from the batch. It drops objective ids that do not exist. A batch that fails twice becomes a GAP finding asking for manual review. The agent calls the tool again while `remaining_batches > 0`.

2. `detect_findings` adds:

    | Finding | Severity | Raised by |
    | --- | --- | --- |
    | `MISSING_ACCEPTANCE_CRITERIA` | WARNING | rule |
    | `NO_OBJECTIVE_LINK` | WARNING | rule |
    | `AMBIGUOUS` (not testable) | BLOCKING | rule |
    | `GAP` (objective with no requirement) | WARNING | rule |
    | `DUPLICATE` (links a proposed primary) | WARNING | AI |
    | `CONTRADICTION` (keeps both sides) | BLOCKING | AI |
    | `GAP` (missing data-platform need) | WARNING | AI |

    It also sets `DEPENDENCY_FACTOR` for requirements that enable others. Each finding carries a clarification question for the next client session where one makes sense. Open duplicates are never re-raised.

3. The agent then searches intake per objective and records real gaps with `add_finding`, with its own questions.
4. `prioritize_requirements` scores every current, non-rejected requirement:

        SCORE = (W_OBJECTIVE * OBJECTIVE_WEIGHT + W_MANDATE * IS_MANDATORY + W_DEPENDENCY * DEPENDENCY_FACTOR) * 100

    Weights come from `DECISIONS.REQ_SCORING_CONFIG` (project row first, then `'*'`, default 0.50/0.30/0.20). A rationale string is stored, and DRAFT moves to IN_REVIEW.

5. In REVISION runs, `revise_requirement` creates a new DRAFT version. An undecided previous draft is marked SUPERSEDED. An approved version stays in the baseline until the new one is decided.

## Coding Conventions

- Never invent acceptance criteria, owners or objectives; null is the honest answer.
- Treat confidence as a review signal, never as approval.
- Keep model name and `PROMPT_VERSION` on every row; bump the version when the prompt changes.
- Only the Lead Validator changes weights (`SP_SET_SCORING_WEIGHTS`).
