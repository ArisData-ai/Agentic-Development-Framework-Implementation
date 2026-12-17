-- Orchestrator: start a new project by queueing every active START target in TBL_SEGMENT_ROUTING.
USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

CREATE OR REPLACE PROCEDURE DB_AGENTIC_FW.SCH_CONTROL.SP_START_PROJECT(
    PROJECT_ID VARCHAR
)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
    v_status VARCHAR;
    v_targets NUMBER;
    v_allowed NUMBER;
    v_requests NUMBER;
    v_queued NUMBER;
BEGIN
    SELECT MAX(STATUS) INTO :v_status FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_PROJECT WHERE PROJECT_ID = :PROJECT_ID;
    IF (v_status IS NULL) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || COALESCE(:PROJECT_ID, '') || ' does not exist.')::VARCHAR;
    END IF;

    SELECT COUNT(*), COUNT_IF(IS_ROLE_IN_SESSION(G.APPROVER_ROLE))
      INTO :v_targets, :v_allowed
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT_ROUTING R
      JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY G ON G.AGENT_NAME = R.TO_AGENT
     WHERE R.FROM_AGENT = 'START' AND R.IS_ACTIVE AND G.IS_ACTIVE;
    IF (v_targets = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'No active START targets in TBL_SEGMENT_ROUTING. Register a segment before starting projects.')::VARCHAR;
    END IF;
    IF (v_allowed = 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'REFUSED',
            'message', 'The approver role of a START agent must be in session to start a project.')::VARCHAR;
    END IF;
    IF (v_status <> 'ACTIVE') THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || :PROJECT_ID || ' is ' || :v_status || ', not ACTIVE.')::VARCHAR;
    END IF;

    SELECT COUNT(*) INTO :v_requests FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST WHERE PROJECT_ID = :PROJECT_ID;
    IF (v_requests > 0) THEN
        RETURN OBJECT_CONSTRUCT('status', 'ERROR',
            'message', 'Project ' || :PROJECT_ID || ' has already been started.')::VARCHAR;
    END IF;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_RUN_REQUEST (PROJECT_ID, AGENT_NAME, RUN_MODE)
    SELECT :PROJECT_ID, R.TO_AGENT, 'INITIAL'
      FROM DB_AGENTIC_FW.SCH_CONTROL.TBL_SEGMENT_ROUTING R
      JOIN DB_AGENTIC_FW.SCH_CONTROL.TBL_AGENT_REGISTRY G ON G.AGENT_NAME = R.TO_AGENT
     WHERE R.FROM_AGENT = 'START' AND R.IS_ACTIVE AND G.IS_ACTIVE;
    v_queued := SQLROWCOUNT;

    INSERT INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_AUDIT_LOG (PROJECT_ID, EVENT_TYPE, DETAIL)
    SELECT :PROJECT_ID, 'PROJECT_STARTED', OBJECT_CONSTRUCT('queued', :v_queued);

    RETURN OBJECT_CONSTRUCT('status', 'STARTED', 'project_id', :PROJECT_ID, 'queued', :v_queued)::VARCHAR;
END;
$$;
