-- 03_feature_engineering.sql
--
-- This script computes engineered features for each customer at monthly
-- snapshot dates using Snowflake SQL.  It stores the results in the
-- FEATURE_STORE schema.  Features include recency, frequency and monetary
-- metrics over multiple time windows, utilisation ratios, discounts and
-- one‑hot encodings for market segments.

-- Set context
USE WAREHOUSE FE_WAREHOUSE;
USE DATABASE FE_DEMO_DB;

-- 1. Prepare helper views

CREATE OR REPLACE VIEW FEATURE_STORE.ORDER_AGG AS
SELECT
    L_ORDERKEY       AS ORDER_KEY,
    SUM(L_EXTENDEDPRICE * (1 - L_DISCOUNT))        AS ORDER_VALUE,
    SUM(L_QUANTITY)                                AS ORDER_QTY,
    AVG(L_DISCOUNT)                                AS AVG_DISCOUNT
FROM RAW.LINEITEM
GROUP BY L_ORDERKEY;


CREATE OR REPLACE VIEW FEATURE_STORE.ORDERS_ENRICHED AS
SELECT
    o.O_ORDERKEY      AS ORDER_KEY,
    o.O_CUSTKEY       AS CUST_ID,
    o.O_ORDERDATE     AS ORDER_DATE,
    v.ORDER_VALUE     AS ORDER_VALUE,
    v.ORDER_QTY       AS ORDER_QTY,
    v.AVG_DISCOUNT    AS ORDER_AVG_DISCOUNT
FROM RAW.ORDERS o
LEFT JOIN FEATURE_STORE.ORDER_AGG v
  ON v.ORDER_KEY = o.O_ORDERKEY;

-- 1.3 Create a table of monthly snapshot dates.  We choose distinct
-- months from the orders table to avoid unnecessary snapshots.
CREATE OR REPLACE TABLE ML.SNAPSHOT_DATES AS
SELECT DISTINCT DATE_TRUNC('month', ORDER_DATE) AS SNAP_DT
FROM FEATURE_STORE.ORDERS_ENRICHED
ORDER BY SNAP_DT;

-- 2. Build customer‑month grid

CREATE OR REPLACE TEMPORARY TABLE FEATURE_STORE.CUST_SNAPSHOT_GRID AS
SELECT
    c.C_CUSTKEY AS CUST_ID,
    s.SNAP_DT   AS SNAP_DT
FROM RAW.CUSTOMER c
CROSS JOIN ML.SNAPSHOT_DATES s;

-- 3. Compute features per customer per snapshot

CREATE OR REPLACE TABLE FEATURE_STORE.CUSTOMER_FEATURES AS
SELECT
    g.CUST_ID,
    g.SNAP_DT,

    -- Recency: days since the last order before or on the snapshot date
    DATEDIFF('day',
             (SELECT MAX(e.ORDER_DATE)
              FROM FEATURE_STORE.ORDERS_ENRICHED e
              WHERE e.CUST_ID = g.CUST_ID
                AND e.ORDER_DATE <= g.SNAP_DT),
             g.SNAP_DT) AS RECENCY_DAYS,

    -- Tenure: days since first order
    DATEDIFF('day',
             (SELECT MIN(e.ORDER_DATE)
              FROM FEATURE_STORE.ORDERS_ENRICHED e
              WHERE e.CUST_ID = g.CUST_ID
                AND e.ORDER_DATE <= g.SNAP_DT),
             g.SNAP_DT) AS TENURE_DAYS,

    -- Frequency: number of orders in past 30/90/365 days
    (SELECT COUNT(*) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -30, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS ORDERS_30D,

    (SELECT COUNT(*) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -90, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS ORDERS_90D,

    (SELECT COUNT(*) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -365, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS ORDERS_365D,

    -- Items: total quantity of items purchased in past windows
    (SELECT SUM(e.ORDER_QTY) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -30, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS ITEMS_30D,

    (SELECT SUM(e.ORDER_QTY) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -90, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS ITEMS_90D,

    (SELECT SUM(e.ORDER_QTY) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -365, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS ITEMS_365D,

    -- Monetary value: total spend in past windows
    (SELECT SUM(e.ORDER_VALUE) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -30, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS SPEND_30D,

    (SELECT SUM(e.ORDER_VALUE) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -90, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS SPEND_90D,

    (SELECT SUM(e.ORDER_VALUE) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -365, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS SPEND_365D,

    -- Average discount in past 365 days
    (SELECT AVG(e.ORDER_AVG_DISCOUNT) FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -365, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS AVG_DISCOUNT_365D,

    -- Utilisation ratio: spend in last 365 days divided by total number of items
    -- We take spend/quantity to measure average spend per item.  If no items,
    -- divide by NULLIF to avoid division by zero.
    (SELECT SUM(e.ORDER_VALUE) / NULLIF(SUM(e.ORDER_QTY), 0)
     FROM FEATURE_STORE.ORDERS_ENRICHED e
     WHERE e.CUST_ID = g.CUST_ID
       AND e.ORDER_DATE > DATEADD('day', -365, g.SNAP_DT)
       AND e.ORDER_DATE <= g.SNAP_DT) AS AVG_VALUE_PER_ITEM_365D,

    -- One‑hot encodings for customer market segment
    -- We fetch the segment from the CUSTOMER view
    CASE WHEN c.C_MKTSEGMENT = 'AUTOMOBILE' THEN 1 ELSE 0 END AS SEG_AUTOMOBILE,
    CASE WHEN c.C_MKTSEGMENT = 'BUILDING'   THEN 1 ELSE 0 END AS SEG_BUILDING,
    CASE WHEN c.C_MKTSEGMENT = 'FURNITURE'  THEN 1 ELSE 0 END AS SEG_FURNITURE,
    CASE WHEN c.C_MKTSEGMENT = 'HOUSEHOLD'  THEN 1 ELSE 0 END AS SEG_HOUSEHOLD,
    CASE WHEN c.C_MKTSEGMENT = 'MACHINERY'  THEN 1 ELSE 0 END AS SEG_MACHINERY

FROM FEATURE_STORE.CUST_SNAPSHOT_GRID g
-- Join customer to access demographic attributes
LEFT JOIN RAW.CUSTOMER c
  ON c.C_CUSTKEY = g.CUST_ID;

-- 4. Clean up temporary objects
DROP TABLE IF EXISTS FEATURE_STORE.CUST_SNAPSHOT_GRID;