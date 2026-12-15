-- Orchestration control plane: FRAMEWORK_CONFIG seed
-- Insert-only MERGE: existing values are never overwritten.

USE ROLE FW_ADMIN;
USE WAREHOUSE WH_AGENTIC_FW;

MERGE INTO DB_AGENTIC_FW.SCH_CONTROL.TBL_FRAMEWORK_CONFIG AS T
USING (
    SELECT 'LLM_MODEL' AS CONFIG_KEY, TO_VARIANT('claude-sonnet-4-5') AS CONFIG_VALUE,
           'Cortex model used by agents and tools (must be enabled in the region)' AS DESCRIPTION
    UNION ALL SELECT 'CHUNK_SIZE', TO_VARIANT(1500), 'Document chunk size (characters)'
    UNION ALL SELECT 'CHUNK_OVERLAP', TO_VARIANT(200), 'Overlap between chunks (characters)'
    UNION ALL SELECT 'EXTRACTION_BATCH_CHUNKS', TO_VARIANT(12), 'Chunks per extraction batch'
    UNION ALL SELECT 'EXTRACTION_MAX_BATCHES_PER_CALL', TO_VARIANT(15), 'Max extraction batches per tool call'
    UNION ALL SELECT 'USAGE_LOOKBACK_DAYS', TO_VARIANT(90), 'Query history lookback window (days)'
    UNION ALL SELECT 'CLASSIFY_SAMPLE_COUNT', TO_VARIANT(10000), 'Rows sampled for classification'
    UNION ALL SELECT 'CLASSIFY_AUTO_TAG', TO_VARIANT(TRUE), 'Apply classification tags automatically'
    UNION ALL SELECT 'ASSESS_MAX_SOURCES_PER_CALL', TO_VARIANT(10), 'Max sources assessed per tool call'
) AS S
ON T.CONFIG_KEY = S.CONFIG_KEY
WHEN NOT MATCHED THEN
    INSERT (CONFIG_KEY, CONFIG_VALUE, DESCRIPTION, UPDATED_AT)
    VALUES (S.CONFIG_KEY, S.CONFIG_VALUE, S.DESCRIPTION, SYSDATE());
