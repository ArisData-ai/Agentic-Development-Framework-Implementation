# Requirements Agent

**Segment 1: Discover & Assess · Cortex Agent `<AGENT_DB>.<AGENT_SCHEMA>.REQUIREMENTS_AGENT`**

The Requirements Agent turns scattered business inputs into a cited, prioritized, conflict-flagged requirements baseline. It runs end to end on its own, then stops at the Lead Validator, who approves, edits or rejects every requirement before anything moves to Discovery.

## How It Works

| Phase | What the agent does | Tools |
| --- | --- | --- |
| Sense | Detects new files and tickets, parses and chunks them | `process_intake` |
| Act | Extracts requirements with citations; flags contradictions, duplicates, untestable items, missing criteria and objective gaps; checks each objective for coverage; ranks | `extract_requirements`, `detect_findings`, `search_intake`, `add_finding`, `revise_requirement`, `prioritize_requirements` |
| Hand off | Summarises and submits the draft baseline with clarification questions for the client | `get_requirements_summary`, `submit_handoff` |

## Tools

| Tool | Procedure |
| --- | --- |
| `get_project_context` | `CONTROL.TOOL_GET_PROJECT_CONTEXT` |
| `process_intake` | `REQUIREMENTS.TOOL_PROCESS_INTAKE` |
| `search_intake` | `REQUIREMENTS.TOOL_SEARCH_INTAKE` (Cortex Search, always filtered to the project) |
| `extract_requirements` | `REQUIREMENTS.TOOL_EXTRACT_REQUIREMENTS` |
| `detect_findings` | `REQUIREMENTS.TOOL_DETECT_FINDINGS` |
| `add_finding` | `REQUIREMENTS.TOOL_ADD_FINDING` |
| `revise_requirement` | `REQUIREMENTS.TOOL_REVISE_REQUIREMENT` |
| `prioritize_requirements` | `REQUIREMENTS.TOOL_PRIORITIZE_REQUIREMENTS` |
| `get_requirements_summary` | `REQUIREMENTS.TOOL_GET_REQUIREMENTS_SUMMARY` |
| `log_step`, `submit_handoff` | `CONTROL.TOOL_LOG_STEP`, `CONTROL.TOOL_SUBMIT_HANDOFF` |

## Folder Structure

    01-requirements-agent/
    ├── README.md
    ├── SKILL.md
    └── references/
        ├── requirements-agent-specification.md
        ├── requirements-data-model.md
        ├── requirements-extraction-prioritization.md
        ├── requirements-governance-lineage.md
        ├── requirements-intake-indexing.md
        ├── requirements-review-screen.md
        └── requirements-validation-handoff.md

## Prerequisites

- The platform is deployed (`00-platform/orchestration`).
- `AI_COMPLETE`, `AI_PARSE_DOCUMENT` and Cortex Search are available, and `LLM_MODEL` is set.
- Business objectives exist for the project (`SP_ADD_OBJECTIVE`).
- Intake is uploaded under the project's stage folder or loaded as tickets.

## Outputs

- Versioned functional and data requirements, each with source citations
- Findings with severity and clarification questions for the next client session
- Priority ranks with a stored rationale
- Lead Validator decisions and a numbered, signed-off baseline
- `V_APPROVED_REQUIREMENTS` for Discovery and later segments

## Human Accountability

The agent prepares and recommends. Only the Lead Validator approves, and contradictions and untestable statements block approval until a human resolves them. The agent's role cannot write to the decision tables.
