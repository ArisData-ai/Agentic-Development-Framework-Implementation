-- Orchestrator: run one agent through SNOWFLAKE.CORTEX.DATA_AGENT_RUN on its persistent thread.
-- First call: no thread in the body, third argument TRUE.
-- Follow-up: thread_id and parent_message_id (last assistant message id) in the body, only the new
-- user message, third argument FALSE. Ids come back in metadata.thread_id / metadata.assistant_message_id.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RUN_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    RUN_MODE VARCHAR DEFAULT 'INITIAL',
    REVIEWER_COMMENTS VARCHAR DEFAULT NULL,
    REQUEST_ID VARCHAR DEFAULT NULL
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
import uuid

C = "DB_AGENTIC_FW.SCH_CONTROL"
VALID_MODES = ("INITIAL", "REVISION", "REOPEN")
FQN_PATTERN = re.compile(r'^[A-Za-z0-9_$."!]+$')
DEFAULT_PROMPT = (
    "Run your full workflow for this project now. Do not ask the user questions: make reasonable "
    "assumptions and record anything unresolved as open questions. Finish by calling submit_handoff."
)
MAX_TEXT = 16000


def _out(status, **kw):
    return json.dumps({"status": status, **kw}, default=str)


def _esc(value):
    return value.replace("\\", "\\\\").replace("'", "''")


def _audit(session, project_id, run_id, agent_name, event_type, detail):
    session.sql(
        f"INSERT INTO {C}.TBL_AUDIT_LOG (PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL) "
        "SELECT ?, ?, ?, ?, PARSE_JSON(?)",
        params=[project_id, run_id, agent_name, event_type, json.dumps(detail, default=str)],
    ).collect()


def _call_agent(session, fqn, body, create_thread):
    flag = "TRUE" if create_thread else "FALSE"
    row = session.sql(
        f"SELECT SNOWFLAKE.CORTEX.DATA_AGENT_RUN('{_esc(fqn)}', '{_esc(json.dumps(body))}', {flag}) AS R"
    ).collect()[0]
    raw = row["R"]
    return json.loads(raw) if isinstance(raw, str) else raw


def _body(message, thread):
    body = {"messages": [{"role": "user", "content": [{"type": "text", "text": message}]}]}
    if thread:
        body["thread_id"] = int(thread["THREAD_ID"])
        body["parent_message_id"] = int(thread["LAST_ASSISTANT_MESSAGE_ID"])
    return body


def _response_text(resp):
    parts = []
    for item in (resp or {}).get("content") or []:
        if isinstance(item, dict) and item.get("type") == "text" and item.get("text"):
            parts.append(item["text"])
    return "\n".join(parts)[:MAX_TEXT]


def main(session, project_id, agent_name, run_mode="INITIAL", reviewer_comments=None, request_id=None):
    try:
        return _run(session, project_id, agent_name, run_mode, reviewer_comments, request_id)
    except Exception as exc:
        return _out("ERROR", message=str(exc)[:4000])


def _run(session, project_id, agent_name, run_mode, reviewer_comments, request_id):
    run_mode = (run_mode or "INITIAL").strip().upper()
    if run_mode not in VALID_MODES:
        return _out("ERROR", message=f"RUN_MODE must be one of {', '.join(VALID_MODES)}.")

    reg = session.sql(
        f"SELECT AGENT_FQN, TASK_PROMPT FROM {C}.TBL_AGENT_REGISTRY WHERE AGENT_NAME = ? AND IS_ACTIVE",
        params=[agent_name],
    ).collect()
    if not reg:
        return _out("ERROR", message=f"No active agent named {agent_name} in TBL_AGENT_REGISTRY.")
    fqn = reg[0]["AGENT_FQN"]
    if not fqn or not FQN_PATTERN.match(fqn):
        return _out("ERROR", message=f"AGENT_FQN for {agent_name} is not a valid identifier.")
    task_prompt = reg[0]["TASK_PROMPT"] or DEFAULT_PROMPT

    proj = session.sql(
        f"SELECT STATUS FROM {C}.TBL_PROJECT WHERE PROJECT_ID = ?", params=[project_id]
    ).collect()
    if not proj:
        return _out("ERROR", message=f"Project {project_id} does not exist.")
    if proj[0]["STATUS"] != "ACTIVE":
        return _out("SKIPPED", message=f"Project {project_id} is {proj[0]['STATUS']}, not ACTIVE.")

    runs = session.sql(
        f"SELECT COUNT(*) AS N, COUNT_IF(STATUS = 'RUNNING') AS R FROM {C}.TBL_AGENT_RUNS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ?",
        params=[project_id, agent_name],
    ).collect()[0]
    if runs["R"] > 0:
        return _out("SKIPPED_BUSY", message=f"{agent_name} already has a RUNNING run for {project_id}.")

    run_id = "RUN-" + uuid.uuid4().hex[:12].upper()
    attempt_no = int(runs["N"]) + 1

    lines = [
        f"PROJECT_ID: {project_id}",
        f"RUN_ID: {run_id}",
        f"RUN_MODE: {run_mode}",
        f"AGENT_NAME: {agent_name}",
    ]
    if reviewer_comments:
        lines.append(f"REVIEWER_COMMENTS: {reviewer_comments}")
    message = "\n".join(lines) + "\n\n" + task_prompt

    threads = session.sql(
        f"SELECT THREAD_ID, LAST_ASSISTANT_MESSAGE_ID FROM {C}.TBL_AGENT_THREADS "
        "WHERE PROJECT_ID = ? AND AGENT_NAME = ?",
        params=[project_id, agent_name],
    ).collect()
    thread = threads[0] if threads else None
    body = _body(message, thread)

    session.sql(
        f"INSERT INTO {C}.TBL_AGENT_RUNS (RUN_ID, REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, ATTEMPT_NO, "
        "STATUS, THREAD_ID, PARENT_MESSAGE_ID, REQUEST_BODY, STARTED_AT) "
        "SELECT ?, ?, ?, ?, ?, ?, 'RUNNING', ?, ?, PARSE_JSON(?), SYSDATE()",
        params=[
            run_id, request_id, project_id, agent_name, run_mode, attempt_no,
            body.get("thread_id"), body.get("parent_message_id"), json.dumps(body),
        ],
    ).collect()
    _audit(session, project_id, run_id, agent_name, "RUN_STARTED",
           {"run_mode": run_mode, "attempt_no": attempt_no, "request_id": request_id,
            "thread_id": body.get("thread_id")})

    try:
        try:
            resp = _call_agent(session, fqn, body, create_thread=thread is None)
        except Exception as exc:
            if thread is None:
                raise
            _audit(session, project_id, run_id, agent_name, "THREAD_RESET",
                   {"old_thread_id": body.get("thread_id"), "error": str(exc)[:4000]})
            body = _body(message, None)
            session.sql(
                f"UPDATE {C}.TBL_AGENT_RUNS SET THREAD_ID = NULL, PARENT_MESSAGE_ID = NULL, "
                "REQUEST_BODY = PARSE_JSON(?) WHERE RUN_ID = ?",
                params=[json.dumps(body), run_id],
            ).collect()
            resp = _call_agent(session, fqn, body, create_thread=True)
    except Exception as exc:
        err = str(exc)[:4000]
        session.sql(
            f"UPDATE {C}.TBL_AGENT_RUNS SET STATUS = 'FAILED', ERROR_MESSAGE = ?, COMPLETED_AT = SYSDATE() "
            "WHERE RUN_ID = ?",
            params=[err, run_id],
        ).collect()
        _audit(session, project_id, run_id, agent_name, "RUN_FAILED", {"error": err})
        return _out("FAILED", run_id=run_id, message=err)

    resp = resp if isinstance(resp, dict) else {"raw": resp}
    meta = resp.get("metadata") or {}
    new_thread_id = resp.get("thread_id") or meta.get("thread_id")
    new_message_id = meta.get("assistant_message_id")
    if new_thread_id is not None and new_message_id is not None:
        session.sql(
            f"MERGE INTO {C}.TBL_AGENT_THREADS T "
            "USING (SELECT ? AS PROJECT_ID, ? AS AGENT_NAME, ?::NUMBER AS THREAD_ID, ?::NUMBER AS MSG_ID) S "
            "ON T.PROJECT_ID = S.PROJECT_ID AND T.AGENT_NAME = S.AGENT_NAME "
            "WHEN MATCHED THEN UPDATE SET THREAD_ID = S.THREAD_ID, LAST_ASSISTANT_MESSAGE_ID = S.MSG_ID, "
            "UPDATED_AT = SYSDATE() "
            "WHEN NOT MATCHED THEN INSERT (PROJECT_ID, AGENT_NAME, THREAD_ID, LAST_ASSISTANT_MESSAGE_ID) "
            "VALUES (S.PROJECT_ID, S.AGENT_NAME, S.THREAD_ID, S.MSG_ID)",
            params=[project_id, agent_name, int(new_thread_id), int(new_message_id)],
        ).collect()

    has_handoff = session.sql(
        f"SELECT COUNT(*) AS N FROM {C}.TBL_HANDOFFS WHERE RUN_ID = ?", params=[run_id]
    ).collect()[0]["N"] > 0
    status = "COMPLETED" if has_handoff else "NO_HANDOFF"
    warnings = resp.get("warnings") or meta.get("warnings")
    text = _response_text(resp)

    session.sql(
        f"UPDATE {C}.TBL_AGENT_RUNS SET STATUS = ?, THREAD_ID = ?, RESPONSE = PARSE_JSON(?), "
        "RESPONSE_TEXT = ?, COMPLETED_AT = SYSDATE() WHERE RUN_ID = ?",
        params=[
            status,
            int(new_thread_id) if new_thread_id is not None else None,
            json.dumps(resp, default=str),
            text,
            run_id,
        ],
    ).collect()
    _audit(session, project_id, run_id, agent_name, "RUN_FINISHED",
           {"status": status, "thread_id": new_thread_id, "assistant_message_id": new_message_id,
            "warnings": warnings})
    return _out(status, run_id=run_id, thread_id=new_thread_id, attempt_no=attempt_no)
$$;
