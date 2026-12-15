---
name: requirements-intake-indexing
description: This skill defines how the Requirements Agent detects, parses, chunks, and indexes stakeholder notes, tickets, meeting transcripts, and policy documents through its process_intake and search_intake tools, a directory-enabled stage, AI_PARSE_DOCUMENT, and Cortex Search. Use this skill for any task involving intake upload paths, document parsing failures, chunking settings, ticket intake, or project-filtered intake search.
---

# Requirements Intake and Indexing

## Overview

This skill covers the Sense phase. The agent calls `process_intake` at the start of every run. The tool is idempotent: it registers only files and tickets whose hash it has not seen for the project, so the agent can call it as often as needed.

## When to Use

- Set up where the app uploads intake.
- Investigate a document marked FAILED.
- Tune chunk size, overlap or search lag.
- Explain how search stays inside one project.

## Instructions

1. Upload files to the project folder. The second path segment sets the source type:

        @<AGENT_DB>.REQUIREMENTS.INTAKE_STAGE/<PROJECT_ID>/transcripts/kickoff-2026-11-12.vtt
        @<AGENT_DB>.REQUIREMENTS.INTAKE_STAGE/<PROJECT_ID>/policies/data-retention.pdf

   Folders map to `TRANSCRIPT`, `NOTES`, `TICKET`, `POLICY`; anything else becomes `OTHER`.

2. Load tickets through the app:

        CALL <AGENT_DB>.REQUIREMENTS.SP_ADD_TICKET('<PROJECT_ID>', 'T-101', 'Title', 'Body', 'Author');

3. `process_intake` then:
    - refreshes the stage directory and registers new files by `MD5` (duplicates are skipped);
    - registers new or changed tickets as already-parsed documents;
    - reads text formats directly (`.txt .md .vtt .srt .csv .json .eml`) and parses the rest with `AI_PARSE_DOCUMENT` in LAYOUT mode, up to 25 documents per call;
    - marks empty or unreadable files `FAILED` with the reason, so the Lead Validator sees them;
    - splits text with `SPLIT_TEXT_RECURSIVE_CHARACTER` using `CHUNK_SIZE` and `CHUNK_OVERLAP` from `CONTROL.TBL_FRAMEWORK_CONFIG`;
    - returns totals and tells the agent whether to call again.

4. Chunk IDs are deterministic (`<DOCUMENT_ID>-C0001`), so citations stay stable across reruns.
5. `INTAKE_SEARCH` indexes `INTAKE_CHUNK` with `PROJECT_ID`, `SOURCE_TYPE` and `DOCUMENT_ID` attributes. The agent reaches it only through `search_intake`, which always adds a `PROJECT_ID` filter, so one client's material never appears in another project.

## Coding Conventions

- Never modify raw files in the stage.
- Keep `DOCUMENT_ID` and `CHUNK_ID` as the lineage keys.
- Size `TARGET_LAG` (default 5 minutes) to the review cadence and credit budget. Extraction reads chunks directly, so lag only affects search.
- Route FAILED documents to a human; never drop them silently.
