-- Orchestrator: the approval button. Records APPROVE / MODIFY / REJECT on an agent's latest handoff.
-- A NULL GATE_PROCEDURE means there is no gate, so APPROVE is treated as passing it.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RECORD_DECISION(
    HANDOFF_ID VARCHAR,
    DECISION VARCHAR,
    COMMENTS VARCHAR DEFAULT NULL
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
import re

C = "DB_AGENTIC_FW.SCH_CONTROL"
D = "DB_AGENTIC_FW.SCH_DECISIONS"
VALID_DECISIONS = ("APPROVE", "MODIFY", "REJECT")
PROC_PATTERN = re.compile(r'^[A-Za-z0-9_$."!]+$')


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def _audit(session, project_id, run_id, agent_name, event_type, detail):
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, ?, PARSE_JSON(?)",
        params=[project_id, run_id, agent_name, event_type, json.dumps(detail, default=str)],
    ).collect()


def main(session, handoff_id, decision, comments=None):
    try:
        return _decide(session, handoff_id, decision, comments)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _decide(session, handoff_id, decision, comments):
    if session.sql("SELECT CURRENT_ROLE() AS R").collect()[0]["R"] == "FW_AGENT_SERVICE":
        return _out("REFUSED", message="FW_AGENT_SERVICE cannot record human decisions.")

    decision = (decision or "").strip().upper()
    if decision not in VALID_DECISIONS:
        return _out("ERROR", message=f"DECISION must be one of {', '.join(VALID_DECISIONS)}.")

    h = session.sql(
        f"SELECT RUN_ID, PROJECT_ID, AGENT_NAME FROM {C}.TBL_HANDOFFS WHERE HANDOFF_ID = ?",
        params=[handoff_id],
    ).collect()
    if not h:
        return _out("ERROR", message=f"Handoff {handoff_id} does not exist.")
    run_id, project_id, agent_name = h[0]["RUN_ID"], h[0]["PROJECT_ID"], h[0]["AGENT_NAME"]

    reg = session.sql(
        f"SELECT APPROVER_ROLE, GATE_PROCEDURE FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?",
        params=[agent_name],
    ).collect()
    if not reg:
        return _out("ERROR", message=f"Agent {agent_name} is not in TBL_AGENT_REGISTRY.")
    approver_role, gate = reg[0]["APPROVER_ROLE"], reg[0]["GATE_PROCEDURE"]

    in_session = session.sql("SELECT IS_ROLE_IN_SESSION(?) AS OK", params=[approver_role]).collect()[0]["OK"]
    if not in_session:
        return _out("REFUSED", message=f"Role {approver_role} must be in session to decide for {agent_name}.")

    latest = session.sql(
        f"SELECT HANDOFF_ID FROM {C}.TBL_HANDOFFS WHERE PROJECT_ID = ? AND AGENT_NAME = ? "
        "ORDER BY SUBMITTED_AT DESC, HANDOFF_ID DESC LIMIT 1",
        params=[project_id, agent_name],
    ).collect()[0]["HANDOFF_ID"]
    if latest != handoff_id:
        return _out("ERROR", message=f"Handoff {handoff_id} is not the latest for {agent_name}; review {latest}.")

    decided = session.sql(
        f"SELECT DECISION FROM {D}.TBL_APPROVALS WHERE HANDOFF_ID = ? ORDER BY DECIDED_AT DESC LIMIT 1",
        params=[handoff_id],
    ).collect()
    if decided:
        return _out("ERROR", message=f"Handoff {handoff_id} is already decided ({decided[0]['DECISION']}).")

    if decision in ("MODIFY", "REJECT") and not (comments or "").strip():
        return _out("ERROR", message=f"COMMENTS are required for {decision}.")

    if decision == "APPROVE" and gate:
        if not PROC_PATTERN.match(gate):
            return _out("ERROR", message=f"GATE_PROCEDURE for {agent_name} is not a valid identifier.")
        raw = session.sql(f"CALL {gate}(?, ?)", params=[project_id, handoff_id]).collect()[0][0]
        try:
            res = json.loads(raw) if isinstance(raw, str) else (raw or {})
        except Exception:
            res = {"ok": False, "message": f"Gate returned non-JSON: {raw}"}
        if not res.get("ok"):
            return _out("BLOCKED_BY_GATE", message=res.get("message"), gate=gate)

    session.sql(
        f"INSERT INTO {D}.TBL_APPROVALS (PROJECT_ID, AGENT_NAME, HANDOFF_ID, DECISION, COMMENTS) "
        "VALUES (?, ?, ?, ?, ?)",
        params=[project_id, agent_name, handoff_id, decision, comments],
    ).collect()

    follow_up = None
    if decision == "APPROVE":
        follow_up = json.loads(session.call(f"{C}.SP_ROUTE_AFTER", project_id, agent_name))
    elif decision == "MODIFY":
        session.sql(
            f"INSERT INTO {C}.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS) "
            "VALUES (?, ?, 'REVISION', ?)",
            params=[project_id, agent_name, comments],
        ).collect()
        follow_up = {"queued": agent_name, "run_mode": "REVISION"}
    else:
        session.sql(
            f"UPDATE {C}.TBL_PROJECT SET STATUS = 'ON_HOLD', UPDATED_AT = SYSDATE() WHERE PROJECT_ID = ?",
            params=[project_id],
        ).collect()
        follow_up = {"project_status": "ON_HOLD"}

    _audit(session, project_id, run_id, agent_name, "HUMAN_DECISION",
           {"handoff_id": handoff_id, "decision": decision, "comments": comments,
            "gate": gate, "follow_up": follow_up})
    return _out("RECORDED", decision=decision, handoff_id=handoff_id, follow_up=follow_up)
$$;
