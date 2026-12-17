-- Orchestrator: the approver retries a failed or stuck stage. REVISION if a handoff exists, else INITIAL.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_RETRY_AGENT(
    PROJECT_ID VARCHAR,
    AGENT_NAME VARCHAR,
    COMMENTS VARCHAR DEFAULT NULL
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_role VARCHAR;
    v_projects NUMBER;
    v_handoffs NUMBER;
    v_mode VARCHAR;
    v_comment VARCHAR;
BEGIN
    SELECT MAX(APPROVER_ROLE) INTO :v_role
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY WHERE AGENT_NAME = :AGENT_NAME;
    IF (v_role IS NULL) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Agent ' || COALESCE(:AGENT_NAME, '') || ' is not in TBL_AGENT_REGISTRY.')::VARCHAR;
    END IF;
    IF (NOT IS_ROLE_IN_SESSION(:v_role)) THEN
        RETURN OBJECT_CONSTRUCT('status', 'REFUSED',
            'message', 'Role ' || :v_role || ' must be in session to retry ' || :AGENT_NAME || '.')::VARCHAR;
    END IF;

    SELECT COUNT(*) INTO :v_projects FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT WHERE PROJECT_ID = :PROJECT_ID;
    IF (v_projects = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || COALESCE(:PROJECT_ID, '') || ' does not exist.')::VARCHAR;
    END IF;

    SELECT COUNT(*) INTO :v_handoffs FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_HANDOFFS
     WHERE PROJECT_ID = :PROJECT_ID AND AGENT_NAME = :AGENT_NAME;
    v_mode := IFF(v_handoffs > 0, 'REVISION', 'INITIAL');
    v_comment := 'Resume after the previous run did not finish: continue from saved progress.'
        || IFF(COALESCE(TRIM(:COMMENTS), '') = '', '', ' ' || :COMMENTS);

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE, REVIEWER_COMMENTS)
    VALUES (:PROJECT_ID, :AGENT_NAME, :v_mode, :v_comment);

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG (PROJECT_ID, AGENT_NAME, EVENT_TYPE, DETAIL)
    SELECT :PROJECT_ID, :AGENT_NAME, 'RETRY', OBJECT_CONSTRUCT('run_mode', :v_mode, 'comments', :COMMENTS);

    RETURN OBJECT_CONSTRUCT('status', 'QUEUED', 'agent_name', :AGENT_NAME, 'run_mode', :v_mode)::VARCHAR;
END;
$$;
