-- Shared tool: store a run's output for review. Mandatory last call of every agent.
-- Project and agent are always taken from the run, never from the caller.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_SUBMIT_HANDOFF(
    RUN_ID VARCHAR,
    OUTCOME VARCHAR,
    SUMMARY VARCHAR,
    PAYLOAD_JSON VARCHAR DEFAULT NULL,
    OPEN_QUESTIONS_JSON VARCHAR DEFAULT NULL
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
import uuid

VALID_OUTCOMES = ("COMPLETE", "PARTIAL", "BLOCKED")


def _as_json(value):
    if value is None or str(value).strip() == "":
        return None
    try:
        json.loads(value)
        return value
    except Exception:
        return json.dumps({"text": value})


def main(session, run_id, outcome, summary, payload_json=None, open_questions_json=None):
    outcome = (outcome or "").strip().upper()
    if outcome not in VALID_OUTCOMES:
        return json.dumps({"error": f"OUTCOME must be one of {', '.join(VALID_OUTCOMES)}."})
    if summary is None or summary.strip() == "":
        return json.dumps({"error": "SUMMARY is required."})

    run = session.sql(
        "SELECT PROJECT_ID, AGENT_NAME, STATUS FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS "
        "WHERE RUN_ID = ?",
        params=[run_id],
    ).collect()
    if not run:
        return json.dumps({"error": f"Run {run_id} does not exist."})
    project_id, agent_name, status = run[0]["PROJECT_ID"], run[0]["AGENT_NAME"], run[0]["STATUS"]

    existing = session.sql(
        "SELECT HANDOFF_ID FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS WHERE RUN_ID = ? LIMIT 1",
        params=[run_id],
    ).collect()
    if existing:
        return json.dumps({
            "handoff_id": existing[0]["HANDOFF_ID"],
            "message": "A handoff already exists for this run. Your run is complete; stop now.",
        })

    if status != "RUNNING":
        return json.dumps({"error": f"Run {run_id} is {status}, not RUNNING."})

    handoff_id = "HND-" + uuid.uuid4().hex[:12].upper()
    session.sql(
        "INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS "
        "(HANDOFF_ID, RUN_ID, PROJECT_ID, AGENT_NAME, OUTCOME, SUMMARY, PAYLOAD, OPEN_QUESTIONS) "
        "SELECT ?, ?, ?, ?, ?, ?, PARSE_JSON(?), PARSE_JSON(?)",
        params=[handoff_id, run_id, project_id, agent_name, outcome, summary,
                _as_json(payload_json), _as_json(open_questions_json)],
    ).collect()

    session.sql(
        "INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG "
        "(PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, 'HANDOFF_SUBMITTED', PARSE_JSON(?)",
        params=[project_id, run_id, agent_name,
                json.dumps({"handoff_id": handoff_id, "outcome": outcome})],
    ).collect()

    approver = session.sql(
        "SELECT APPROVER_ROLE FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?",
        params=[agent_name],
    ).collect()

    return json.dumps({
        "handoff_id": handoff_id,
        "review_by": approver[0]["APPROVER_ROLE"] if approver else None,
        "message": "Handoff submitted for review. Your run is complete; stop now.",
    })
$$;
