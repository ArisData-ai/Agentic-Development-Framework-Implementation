-- Orchestrator: the approver skips an agent's stage, with a reason, and routing continues.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_SKIP_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    REASON VARCHAR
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

C = "DB_AGENTIC_FW.SCH_CONTROL"
D = "DB_AGENTIC_FW.SCH_DECISIONS"


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def main(session, project_id, agent_name, reason):
    try:
        return _skip(session, project_id, agent_name, reason)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _skip(session, project_id, agent_name, reason):
    if session.sql("SELECT CURRENT_ROLE() AS R").collect()[0]["R"] == "FW_AGENT_SERVICE":
        return _out("REFUSED", message="FW_AGENT_SERVICE cannot skip stages.")
    if not (reason or "").strip():
        return _out("ERROR", message="REASON is required.")

    reg = session.sql(
        f"SELECT APPROVER_ROLE FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?", params=[agent_name]
    ).collect()
    if not reg:
        return _out("ERROR", message=f"Agent {agent_name} is not in TBL_AGENT_REGISTRY.")
    approver_role = reg[0]["APPROVER_ROLE"]
    if not session.sql("SELECT IS_ROLE_IN_SESSION(?) AS OK", params=[approver_role]).collect()[0]["OK"]:
        return _out("REFUSED", message=f"Role {approver_role} must be in session to skip {agent_name}.")

    if not session.sql(
        f"SELECT 1 FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect():
        return _out("ERROR", message=f"Project {project_id} does not exist.")

    running = session.sql(
        f"SELECT COUNT(*) AS N FROM {C}.TBL_AGENT_RUNS WHERE PROJECT_ID = ? AND AGENT_NAME = ? "
        "AND STATUS = 'RUNNING'",
        params=[project_id, agent_name],
    ).collect()[0]["N"]
    if running:
        return _out("ERROR", message=f"{agent_name} is RUNNING for {project_id}; wait for it to finish.")

    session.sql(
        f"INSERT INTO {D}.TBL_APPROVALS (PROJECT_ID, AGENT_NAME, HANDOFF_ID, DECISION, COMMENTS) "
        "VALUES (?, ?, NULL, 'SKIP', ?)",
        params=[project_id, agent_name, reason],
    ).collect()
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, 'SKIP', PARSE_JSON(?)",
        params=[project_id, agent_name, json.dumps({"reason": reason})],
    ).collect()
    route = json.loads(session.call(f"{C}.SP_ROUTE_AFTER", project_id, agent_name))
    return _out("SKIPPED", agent_name=agent_name, route=route)
$$;
