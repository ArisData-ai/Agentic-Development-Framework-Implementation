-- Orchestrator: after an agent is approved or skipped, queue every active TO_AGENT from TBL_SEGMENT_ROUTING.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_ROUTE_AFTER(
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

C = "DB_AGENTIC_FW.SCH_CONTROL"


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def _audit(session, project_id, agent_name, event_type, detail):
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, PARSE_JSON(?)",
        params=[project_id, agent_name, event_type, json.dumps(detail, default=str)],
    ).collect()


def main(session, project_id, agent_name):
    try:
        return _route(session, project_id, agent_name)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _route(session, project_id, agent_name):
    proj = session.sql(
        f"SELECT CURRENT_SEGMENT FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect()
    if not proj:
        return _out("ERROR", message=f"Project {project_id} does not exist.")
    current_segment = int(proj[0]["CURRENT_SEGMENT"])

    targets = session.sql(
        f"SELECT R.TO_AGENT, R.IS_ACTIVE AND COALESCE(G.IS_ACTIVE, FALSE) AS ACTIVE, G.SEGMENT_NO "
        f"FROM {C}.TBL_SEGMENT_ROUTING R LEFT JOIN {C}.TBL_AGENT_REGISTRY G ON G.AGENT_NAME = R.TO_AGENT "
        "WHERE R.FROM_AGENT = ? ORDER BY G.SEGMENT_NO, G.SEQUENCE_NO, R.TO_AGENT",
        params=[agent_name],
    ).collect()

    if not targets:
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET STATUS = 'COMPLETED', UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[project_id],
        ).collect()
        _audit(session, project_id, agent_name, "ROUTE", {"result": "PROJECT_COMPLETED"})
        return _out("COMPLETED", message=f"No routes after {agent_name}; project completed.")

    active = [t for t in targets if t["ACTIVE"]]
    if not active:
        segs = [int(t["SEGMENT_NO"]) for t in targets if t["SEGMENT_NO"] is not None]
        next_segment = max(min(segs), current_segment + 1) if segs else current_segment + 1
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET STATUS = 'AWAITING_NEXT_SEGMENT', CURRENT_SEGMENT = ?, "
            "UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[next_segment, project_id],
        ).collect()
        _audit(session, project_id, agent_name, "ROUTE",
               {"result": "AWAITING_NEXT_SEGMENT", "next_segment": next_segment,
                "inactive_targets": [t["TO_AGENT"] for t in targets]})
        return _out("AWAITING_NEXT_SEGMENT", next_segment=next_segment)

    queued = []
    for t in active:
        ran = session.sql(
            f"SELECT COUNT(*) AS N FROM {C}.TBL_AGENT_RUNS WHERE PROJECT_ID = ? AND AGENT_NAME = ?",
            params=[project_id, t["TO_AGENT"]],
        ).collect()[0]["N"] > 0
        mode = "REOPEN" if ran else "INITIAL"
        comment = f"Upstream stage {agent_name} was re-approved; update your outputs." if ran else None
        session.sql(
            f"INSERT INTO {C}.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS) "
            "VALUES (?, ?, ?, ?)",
            params=[project_id, t["TO_AGENT"], mode, comment],
        ).collect()
        queued.append({"agent_name": t["TO_AGENT"], "run_mode": mode})

    max_segment = max(int(t["SEGMENT_NO"]) for t in active)
    if max_segment > current_segment:
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET CURRENT_SEGMENT = ?, UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[max_segment, project_id],
        ).collect()
    _audit(session, project_id, agent_name, "ROUTE", {"result": "QUEUED", "queued": queued})
    return _out("QUEUED", queued=queued)
$$;
