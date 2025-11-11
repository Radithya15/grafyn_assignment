-- 06_stream_task.sql

USE WAREHOUSE FE_WAREHOUSE;
USE DATABASE FE_DEMO_DB;

-- 1. Creating a stream on the orders enriched view to capture new inserts

CREATE OR REPLACE TABLE FEATURE_STORE.ORDERS_ENRICHED_TABLE AS
SELECT * FROM FEATURE_STORE.ORDERS_ENRICHED;

CREATE OR REPLACE STREAM FEATURE_STORE.ORDERS_ENRICHED_STREAM
ON TABLE FEATURE_STORE.ORDERS_ENRICHED_TABLE
APPEND_ONLY = TRUE;

 -- 2.
CREATE OR REPLACE TASK FEATURE_STORE.REFRESH_FEATURES_DAILY
  WAREHOUSE = FE_WAREHOUSE
  SCHEDULE = 'USING CRON 0 3 * * * UTC'
AS
DECLARE
  today DATE := CURRENT_DATE;
BEGIN
  -- Identify customers with new orders since the last run
  FOR cust_id IN (SELECT DISTINCT CUST_ID FROM FEATURE_STORE.ORDERS_ENRICHED_STREAM) DO
    -- Recompute features for each affected customer for the latest snapshot
    MERGE INTO FEATURE_STORE.CUSTOMER_FEATURES tgt
    USING (
      SELECT
        cust_id AS CUST_ID,
        DATE_TRUNC('day', today) AS SNAP_DT,
        DATEDIFF('day',
                 (SELECT MAX(ORDER_DATE) FROM FEATURE_STORE.ORDERS_ENRICHED e
                  WHERE e.CUST_ID = cust_id AND e.ORDER_DATE <= today),
                 today) AS RECENCY_DAYS,
        -- recompute other feature fields (similar to 03_feature_engineering.sql)
        (SELECT COUNT(*) FROM FEATURE_STORE.ORDERS_ENRICHED e
         WHERE e.CUST_ID = cust_id AND e.ORDER_DATE > DATEADD('day',-30,today) AND e.ORDER_DATE <= today) AS ORDERS_30D,
        (SELECT COUNT(*) FROM FEATURE_STORE.ORDERS_ENRICHED e
         WHERE e.CUST_ID = cust_id AND e.ORDER_DATE > DATEADD('day',-90,today) AND e.ORDER_DATE <= today) AS ORDERS_90D,
        (SELECT SUM(e.ORDER_VALUE) FROM FEATURE_STORE.ORDERS_ENRICHED e
         WHERE e.CUST_ID = cust_id AND e.ORDER_DATE > DATEADD('day',-30,today) AND e.ORDER_DATE <= today) AS SPEND_30D
    ) src
    ON tgt.CUST_ID = src.CUST_ID AND tgt.SNAP_DT = src.SNAP_DT
    WHEN MATCHED THEN
      UPDATE SET tgt.RECENCY_DAYS = src.RECENCY_DAYS,
                 tgt.ORDERS_30D   = src.ORDERS_30D,
                 tgt.ORDERS_90D   = src.ORDERS_90D,
                 tgt.SPEND_30D    = src.SPEND_30D
    WHEN NOT MATCHED THEN
      INSERT (CUST_ID, SNAP_DT, RECENCY_DAYS, ORDERS_30D, ORDERS_90D, SPEND_30D)
      VALUES (src.CUST_ID, src.SNAP_DT, src.RECENCY_DAYS, src.ORDERS_30D, src.ORDERS_90D, src.SPEND_30D);

    -- Recompute label for the customer for the new snapshot
    MERGE INTO ML.CUSTOMER_LABELS tgt
    USING (
      SELECT cust_id AS CUST_ID,
             DATE_TRUNC('day', today) AS SNAP_DT,
             IFF(EXISTS (
               SELECT 1 FROM FEATURE_STORE.ORDERS_ENRICHED e
               WHERE e.CUST_ID = cust_id AND e.ORDER_DATE > today AND e.ORDER_DATE <= DATEADD('day',30,today)
             ),1,0) AS REPEAT_30D
    ) src
    ON tgt.CUST_ID = src.CUST_ID AND tgt.SNAP_DT = src.SNAP_DT
    WHEN MATCHED THEN UPDATE SET tgt.REPEAT_30D = src.REPEAT_30D
    WHEN NOT MATCHED THEN INSERT (CUST_ID, SNAP_DT, REPEAT_30D) VALUES (src.CUST_ID, src.SNAP_DT, src.REPEAT_30D);
  END FOR;

  CREATE OR REPLACE TEMPORARY TABLE TEMP_STREAM_CONSUMPTION_TRIGGER AS
  SELECT 
    'Consumed at ' || CURRENT_TIMESTAMP() AS log_message,
    COUNT(*) AS records_processed
  FROM FEATURE_STORE.ORDERS_ENRICHED_STREAM; -- The stream is consumed here

END;
