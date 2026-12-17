-- Orchestrator: scope change. Supersede approved downstream stages and rerun the agent in REOPEN mode.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_REOPEN_AGENT(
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
        return _reopen(session, project_id, agent_name, reason)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _downstream(session, agent_name):
    edges = session.sql(f"SELECT FROM_AGENT, TO_AGENT FROM {C}.TBL_SEGMENT_ROUTING").collect()
    children = {}
    for e in edges:
        children.setdefault(e["FROM_AGENT"], []).append(e["TO_AGENT"])
    seen, stack = [], list(children.get(agent_name, []))
    while stack:
        a = stack.pop(0)
        if a == agent_name or a in seen:
            continue
        seen.append(a)
        stack.extend(children.get(a, []))
    return seen


def _reopen(session, project_id, agent_name, reason):
    if session.sql("SELECT CURRENT_ROLE() AS R").collect()[0]["R"] == "FW_AGENT_SERVICE":
        return _out("REFUSED", message="FW_AGENT_SERVICE cannot reopen stages.")
    if not (reason or "").strip():
        return _out("ERROR", message="REASON is required.")

    reg = session.sql(
        f"SELECT APPROVER_ROLE, SEGMENT_NO FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ?",
        params=[agent_name],
    ).collect()
    if not reg:
        return _out("ERROR", message=f"Agent {agent_name} is not in TBL_AGENT_REGISTRY.")
    approver_role, segment_no = reg[0]["APPROVER_ROLE"], int(reg[0]["SEGMENT_NO"])
    if not session.sql("SELECT IS_ROLE_IN_SESSION(?) AS OK", params=[approver_role]).collect()[0]["OK"]:
        return _out("REFUSED", message=f"Role {approver_role} must be in session to reopen {agent_name}.")

    if not session.sql(
        f"SELECT 1 FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect():
        return _out("ERROR", message=f"Project {project_id} does not exist.")

    superseded = []
    for downstream in _downstream(session, agent_name):
        latest = session.sql(
            f"SELECT H.HANDOFF_ID, A.DECISION FROM {C}.TBL_HANDOFFS H "
            f"LEFT JOIN {D}.TBL_APPROVALS A ON A.HANDOFF_ID = H.HANDOFF_ID "
            "WHERE H.PROJECT_ID = ? AND H.AGENT_NAME = ? "
            "ORDER BY H.SUBMITTED_AT DESC, A.DECIDED_AT DESC NULLS LAST LIMIT 1",
            params=[project_id, downstream],
        ).collect()
        if latest and latest[0]["DECISION"] == "APPROVE":
            session.sql(
                f"INSERT INTO {D}.TBL_APPROVALS (PROJECT_ID, AGENT_NAME, HANDOFF_ID, DECISION, COMMENTS) "
                "VALUES (?, ?, ?, 'SUPERSEDED', ?)",
                params=[project_id, downstream, latest[0]["HANDOFF_ID"],
                        f"Superseded: {agent_name} reopened. {reason}"],
            ).collect()
            superseded.append(downstream)

    session.sql(
        f"UPDATE {C}.TBL_PROJECT SET STATUS = 'ACTIVE', CURRENT_SEGMENT = ?, UPDATED_AT = SYSDATE() "
        "WHERE PROJECT_ID = ?",
        params=[segment_no, project_id],
    ).collect()
    session.sql(
        f"INSERT INTO {C}.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS) "
        "VALUES (?, ?, 'REOPEN', ?)",
        params=[project_id, agent_name, reason],
    ).collect()
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, 'REOPEN', PARSE_JSON(?)",
        params=[project_id, agent_name, json.dumps({"reason": reason, "superseded": superseded})],
    ).collect()
    return _out("REOPENED", agent_name=agent_name, superseded=superseded)
$$;
