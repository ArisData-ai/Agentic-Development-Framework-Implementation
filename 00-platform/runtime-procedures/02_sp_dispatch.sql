-- Orchestrator: drain the run-request stream into TBL_DISPATCH_LOG and run each pending row.
-- Called by TSK_DISPATCH_AGENT_RUNS.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_DISPATCH()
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


def main(session):
    # INSERT ... SELECT from the stream consumes it.
    session.sql(
        f"INSERT INTO {C}.TBL_DISPATCH_LOG (REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS, "
        "REQUESTED_BY, REQUESTED_AT) "
        "SELECT REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS, REQUESTED_BY, REQUESTED_AT "
        f"FROM {C}.AGENT_RUN_REQUEST_STREAM WHERE METADATA$ACTION = 'INSERT'"
    ).collect()

    pending = session.sql(
        f"SELECT REQUEST_ID, PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS FROM {C}.TBL_DISPATCH_LOG "
        "WHERE OUTCOME IS NULL ORDER BY REQUESTED_AT, REQUEST_ID"
    ).collect()

    results = []
    for row in pending:
        session.sql(
            f"UPDATE {C}.TBL_DISPATCH_LOG SET PICKED_AT = SYSDATE() WHERE REQUEST_ID = ?",
            params=[row["REQUEST_ID"]],
        ).collect()
        try:
            raw = session.call(
                f"{C}.SP_RUN_AGENT",
                row["PROJECT_ID"], row["AGENT_NAME"], row["RUN_MODE"], row["REVIEWER_COMMENTS"],
                row["REQUEST_ID"],
            )
            res = json.loads(raw)
            outcome, run_id = res.get("status", "ERROR"), res.get("run_id")
            detail = raw
        except Exception as exc:
            outcome, run_id, detail = "ERROR", None, str(exc)[:4000]
        session.sql(
            f"UPDATE {C}.TBL_DISPATCH_LOG SET OUTCOME = ?, RUN_ID = ?, DETAIL = ? WHERE REQUEST_ID = ?",
            params=[outcome, run_id, detail, row["REQUEST_ID"]],
        ).collect()
        results.append({"request_id": row["REQUEST_ID"], "outcome": outcome, "run_id": run_id})

    return json.dumps({"status": "OK", "dispatched": len(results), "results": results})
$$;
