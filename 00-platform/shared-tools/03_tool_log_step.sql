-- Shared tool: record an AGENT_STEP audit event. Project and agent come from the run.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.TOOL_LOG_STEP(
    RUN_ID VARCHAR,
    STEP_NAME VARCHAR,
    STATUS VARCHAR,
    DETAIL VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_project_id VARCHAR;
    v_agent_name VARCHAR;
    v_run_status VARCHAR;
BEGIN
    SELECT MAX(PROJECT_ID), MAX(AGENT_NAME), MAX(STATUS)
      INTO :v_project_id, :v_agent_name, :v_run_status
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUNS
     WHERE RUN_ID = :RUN_ID;

    IF (v_run_status IS NULL) THEN
        RETURN TO_JSON(OBJECT_CONSTRUCT('error', 'Run ' || :RUN_ID || ' does not exist.'));
    END IF;
    IF (v_run_status <> 'RUNNING') THEN
        RETURN TO_JSON(OBJECT_CONSTRUCT('error', 'Run ' || :RUN_ID || ' is ' || v_run_status || ', not RUNNING.'));
    END IF;
    IF (STEP_NAME IS NULL OR TRIM(STEP_NAME) = '') THEN
        RETURN TO_JSON(OBJECT_CONSTRUCT('error', 'STEP_NAME is required.'));
    END IF;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG
        (PROJECT_ID, RUN_ID, AGENT_NAME, EVENT_TYPE, DETAIL)
    SELECT :v_project_id, :RUN_ID, :v_agent_name, 'AGENT_STEP',
           OBJECT_CONSTRUCT('step_name', :STEP_NAME, 'status', :STATUS, 'detail', :DETAIL);

    RETURN TO_JSON(OBJECT_CONSTRUCT('logged', TRUE, 'run_id', :RUN_ID, 'step_name', :STEP_NAME));
END;
$$;
