-- Shared tool: agent briefing for a project.
-- Returns a VARCHAR JSON string; {"error": ...} if the project does not exist.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_GET_PROJECT_CONTEXT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR
)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
PACKAGES = ('snowflake-snowpark-python')
HANDLER = 'main'
EXECUTE AS CALLER
AS
$$
import json


def _parse(value):
    if value is None:
        return None
    try:
        return json.loads(value)
    except Exception:
        return value


def _rows(session, sql, params):
    return [r.as_dict() for r in session.sql(sql, params=params).collect()]


def _business_objectives(session, project_id):
    """Returns (objectives, warnings); never raises."""
    try:
        rows = session.sql(
            "SELECT TO_JSON(OBJECT_CONSTRUCT(*)) AS R "
            "FROM DB_AGENTIC_FW.SCH_REQUIREMENTS.TBL_BUSINESS_OBJECTIVE WHERE PROJECT_ID = ?",
            params=[project_id],
        ).collect()
        return [json.loads(r["R"]) for r in rows], []
    except Exception as e:
        message = str(e)
        missing_object = "TBL_BUSINESS_OBJECTIVE" in message.upper() or "SCH_REQUIREMENTS" in message.upper()
        if missing_object and "does not exist or not authorized" in message:
            return [], ["TBL_BUSINESS_OBJECTIVE not created yet"]
        return [], [f"business_objectives lookup failed: {message}"]


def main(session, project_id, agent_name):
    project = _rows(
        session,
        "SELECT PROJECT_ID, PROJECT_NAME, CLIENT_NAME, DESCRIPTION, STATUS, CURRENT_SEGMENT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT WHERE PROJECT_ID = ?",
        [project_id],
    )
    if not project:
        return json.dumps({"error": f"Project {project_id} does not exist."})

    stage_status = _rows(
        session,
        "SELECT AGENT_NAME, DISPLAY_NAME, SEGMENT_NO, SEQUENCE_NO, STAGE_STATUS, LAST_RUN_ID, "
        "LAST_HANDOFF_ID, LAST_REVIEW_STATUS, REVIEW_COMMENTS, SKIP_REASON "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.VW_AGENT_STAGE_STATUS WHERE PROJECT_ID = ? "
        "ORDER BY SEGMENT_NO, SEQUENCE_NO",
        [project_id],
    )

    upstream = _rows(
        session,
        "SELECT AGENT_NAME, HANDOFF_ID, OUTCOME, SUMMARY, TO_JSON(PAYLOAD) AS PAYLOAD, "
        "DECIDED_BY, DECIDED_AT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME <> ? AND REVIEW_STATUS = 'APPROVE' "
        "QUALIFY ROW_NUMBER() OVER (PARTITION BY AGENT_NAME ORDER BY SUBMITTED_AT DESC) = 1",
        [project_id, agent_name],
    )
    for r in upstream:
        r["PAYLOAD"] = _parse(r["PAYLOAD"])

    previous = _rows(
        session,
        "SELECT HANDOFF_ID, RUN_ID, OUTCOME, SUMMARY, SUBMITTED_AT, REVIEW_STATUS, "
        "REVIEW_COMMENTS, DECIDED_BY, DECIDED_AT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.VW_HANDOFF_STATUS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ? ORDER BY SUBMITTED_AT DESC LIMIT 3",
        [project_id, agent_name],
    )

    current = _rows(
        session,
        "SELECT RUN_ID, REQUEST_ID, RUN_MODE, ATTEMPT_NO, STATUS, STARTED_AT "
        "FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ? AND STATUS = 'RUNNING' "
        "ORDER BY STARTED_AT DESC NULLS LAST LIMIT 1",
        [project_id, agent_name],
    )

    objectives, warnings = _business_objectives(session, project_id)

    result = {
        "project": project[0],
        "business_objectives": objectives,
        "stage_status": stage_status,
        "approved_upstream_handoffs": upstream,
        "my_previous_handoffs": previous,
        "current_run": current[0] if current else None,
        "note": "A skipped upstream stage has no handoff; do not wait for or expect one.",
    }
    if warnings:
        result["warnings"] = warnings
    return json.dumps(result, default=str)
$$;
