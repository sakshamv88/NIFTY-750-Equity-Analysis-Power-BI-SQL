-- =====================================================================
-- NIFTY 750 WAREHOUSE BUILD SCRIPT  (MySQL 8.0 or higher)
-- =====================================================================
-- WHAT THIS DOES
--   Takes your 3 raw tables and builds clean, connected tables:
--     raw_company_master ─┐
--     raw_prices         ─┼─>  dim_sector, dim_company, dim_date,
--     raw_quarterly      ─┘    fact_prices, fact_financials
--   It also writes a log (dq_log) of every problem it finds and fixes.
--
-- BEFORE YOU RUN
--   1. raw_company_master, raw_prices and raw_quarterly must be loaded.
--   2. Your raw tables are never changed. This script only reads them.
--
-- HOW TO RUN
--   Open this file in MySQL Workbench and click the lightning bolt once.
--   It takes about 2 to 5 minutes. You can run it again any time,
--   because it deletes and rebuilds the clean tables each time.
--
-- UNITS
--   Money values from Screener are in Rs crore. Prices are in Rs.
-- =====================================================================

USE nifty750;


-- =====================================================================
-- PART 0. CLEAR OLD CLEAN TABLES (so the script can be re-run)
-- =====================================================================
SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS fact_financials;
DROP TABLE IF EXISTS fact_prices;
DROP TABLE IF EXISTS dim_company;
DROP TABLE IF EXISTS dim_sector;
DROP TABLE IF EXISTS dim_date;
DROP TABLE IF EXISTS company_flags;
DROP TABLE IF EXISTS dq_price_jumps;
DROP TABLE IF EXISTS stg_quarterly;
DROP TABLE IF EXISTS stg_quarterly_clean;
DROP TABLE IF EXISTS stg_quarterly_dedup;
DROP TABLE IF EXISTS dq_log;
SET FOREIGN_KEY_CHECKS = 1;


-- =====================================================================
-- PART 1. LOG TABLE (keeps a record of what we found and fixed)
-- =====================================================================
CREATE TABLE dq_log (
  log_id        INT AUTO_INCREMENT PRIMARY KEY,
  step          VARCHAR(40),
  what_we_found VARCHAR(200),
  row_count     BIGINT,
  what_we_did   VARCHAR(200)
);

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '1 raw check', 'rows in raw_company_master', COUNT(*), 'none, just counted'
FROM raw_company_master;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '1 raw check', 'rows in raw_prices', COUNT(*), 'none, just counted'
FROM raw_prices;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '1 raw check', 'rows in raw_quarterly', COUNT(*), 'none, just counted'
FROM raw_quarterly;


-- =====================================================================
-- PART 2. SECTOR AND COMPANY TABLES (from the NSE company list)
-- =====================================================================

-- 2a. The list has one placeholder row (DUMMYTRVN) that is not a company.
INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '2 company', 'placeholder symbol DUMMYTRVN in company list', COUNT(*),
       'removed from clean tables'
FROM raw_company_master
WHERE TRIM(symbol) = 'DUMMYTRVN';

-- 2b. Sector table: one row per industry.
CREATE TABLE dim_sector (
  sector_id   INT AUTO_INCREMENT PRIMARY KEY,
  sector_name VARCHAR(100) NOT NULL UNIQUE
);

INSERT INTO dim_sector (sector_name)
SELECT DISTINCT TRIM(industry)
FROM raw_company_master
WHERE TRIM(symbol) <> 'DUMMYTRVN'
ORDER BY 1;

-- 2c. Company table: one row per company.
CREATE TABLE dim_company (
  company_id   INT AUTO_INCREMENT PRIMARY KEY,
  symbol       VARCHAR(30)  NOT NULL UNIQUE,
  company_name VARCHAR(200),
  isin_code    VARCHAR(20),
  series       VARCHAR(5),
  sector_id    INT,
  FOREIGN KEY (sector_id) REFERENCES dim_sector (sector_id)
);

INSERT INTO dim_company (symbol, company_name, isin_code, series, sector_id)
SELECT TRIM(m.symbol), TRIM(m.company_name), TRIM(m.isin_code),
       TRIM(m.series), s.sector_id
FROM raw_company_master m
JOIN dim_sector s ON s.sector_name = TRIM(m.industry)
WHERE TRIM(m.symbol) <> 'DUMMYTRVN'
ORDER BY TRIM(m.symbol);


-- =====================================================================
-- PART 3. CLEAN THE QUARTERLY DATA (3 small steps)
-- =====================================================================

-- STEP 3a. Keep only rows that have a real metric name and a real
--          quarter label such as 'Mar 2024' or 'Mar 2024 (S)'.
--          Four companies (BLUEJET, COLPAL, PFIZER, FIVESTAR) came
--          through with broken headers, and those rows are dropped here.
CREATE TABLE stg_quarterly AS
SELECT TRIM(symbol)        AS symbol,
       TRIM(metric)        AS metric,
       TRIM(quarter_label) AS quarter_label,
       TRIM(value_text)    AS value_text
FROM raw_quarterly
WHERE TRIM(metric) <> ''
  AND TRIM(quarter_label) REGEXP '^[A-Za-z]{3} [0-9]{4}( \\(S\\))?$';

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '3a quarterly', 'rows with broken headers or empty metric names',
       (SELECT COUNT(*) FROM raw_quarterly) - COUNT(*),
       'removed from clean tables'
FROM stg_quarterly;

-- STEP 3b. Turn text into proper types.
--   * 'Mar 2024'        becomes the date 2024-03-31
--   * '(S)' in the label means standalone figures (no consolidated
--     figures were available), so we keep that as a flag
--   * '1,234' or '+9%'  becomes the number 1234 or 9
CREATE TABLE stg_quarterly_clean AS
SELECT symbol,
       metric,
       CASE WHEN quarter_label LIKE '%(S)' THEN 'standalone'
            ELSE 'consolidated' END AS statement_type,
       LAST_DAY(STR_TO_DATE(CONCAT('01 ', LEFT(quarter_label, 8)), '%d %b %Y'))
                                    AS quarter_end,
       value_text,
       CASE WHEN REPLACE(REPLACE(REPLACE(value_text, ',', ''), '%', ''), '+', '')
                 REGEXP '^-?[0-9]+(\\.[0-9]+)?$'
            THEN CAST(REPLACE(REPLACE(REPLACE(value_text, ',', ''), '%', ''), '+', '')
                      AS DECIMAL(18,4))
       END AS value_num
FROM stg_quarterly;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '3b quarterly', 'values that are not numbers (blank or text)', COUNT(*),
       'stored as NULL (missing)'
FROM stg_quarterly_clean
WHERE value_num IS NULL;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '3b quarterly', 'rows reported as standalone, not consolidated', COUNT(*),
       'kept, flagged in statement_type'
FROM stg_quarterly_clean
WHERE statement_type = 'standalone';

-- STEP 3c. Remove repeated rows (same company, metric, type and quarter).
CREATE TABLE stg_quarterly_dedup AS
SELECT symbol, metric, statement_type, quarter_end, value_num
FROM (
  SELECT t.*,
         ROW_NUMBER() OVER (
           PARTITION BY symbol, metric, statement_type, quarter_end
           ORDER BY value_text
         ) AS rn
  FROM stg_quarterly_clean t
) x
WHERE rn = 1;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '3c quarterly', 'repeated company, metric and quarter rows',
       (SELECT COUNT(*) FROM stg_quarterly_clean) - COUNT(*),
       'kept one copy of each'
FROM stg_quarterly_dedup;


-- =====================================================================
-- PART 4. DATE TABLE (every price date and every quarter end date)
-- =====================================================================
CREATE TABLE dim_date (
  date_id      DATE PRIMARY KEY,
  year_no      INT,
  quarter_no   INT,
  month_no     INT,
  year_quarter VARCHAR(7)
);

INSERT INTO dim_date (date_id, year_no, quarter_no, month_no, year_quarter)
SELECT d, YEAR(d), QUARTER(d), MONTH(d), CONCAT(YEAR(d), '-Q', QUARTER(d))
FROM (
  SELECT price_date AS d FROM raw_prices
  UNION
  SELECT quarter_end FROM stg_quarterly_dedup
) x
WHERE d IS NOT NULL;


-- =====================================================================
-- PART 5. PRICE FACT TABLE (one row per company per trading day)
-- =====================================================================
CREATE TABLE fact_prices (
  company_id  INT  NOT NULL,
  date_id     DATE NOT NULL,
  close_price DECIMAL(14,4),
  volume      BIGINT,
  PRIMARY KEY (company_id, date_id),
  FOREIGN KEY (company_id) REFERENCES dim_company (company_id),
  FOREIGN KEY (date_id)    REFERENCES dim_date (date_id)
);

INSERT INTO fact_prices (company_id, date_id, close_price, volume)
SELECT c.company_id, p.price_date, p.close_price, p.volume
FROM raw_prices p
JOIN dim_company c ON c.symbol = TRIM(p.symbol)
WHERE p.close_price IS NOT NULL
  AND p.close_price > 0;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '5 prices', 'price rows dropped (no matching company, or missing or zero price)',
       (SELECT COUNT(*) FROM raw_prices) - COUNT(*),
       'removed from clean tables'
FROM fact_prices;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '5 prices', 'days with zero volume (company did not trade)', COUNT(*),
       'kept, because the price is still valid'
FROM fact_prices
WHERE volume = 0;


-- =====================================================================
-- PART 6. FINANCIALS FACT TABLE
--         One row per company per quarter, one column per metric.
-- =====================================================================
CREATE TABLE fact_financials (
  company_id             INT NOT NULL,
  quarter_end            DATE NOT NULL,
  statement_type         VARCHAR(12) NOT NULL,   -- consolidated or standalone
  revenue                DECIMAL(18,4),          -- called Sales or Revenue on Screener
  yoy_revenue_growth_pct DECIMAL(18,4),
  expenses               DECIMAL(18,4),
  operating_profit       DECIMAL(18,4),
  opm_pct                DECIMAL(18,4),
  other_income           DECIMAL(18,4),
  interest               DECIMAL(18,4),
  depreciation           DECIMAL(18,4),
  profit_before_tax      DECIMAL(18,4),
  tax_pct                DECIMAL(18,4),
  net_profit             DECIMAL(18,4),
  eps                    DECIMAL(18,4),
  financing_profit       DECIMAL(18,4),          -- banks and finance companies only
  financing_margin_pct   DECIMAL(18,4),          -- banks and finance companies only
  gross_npa_pct          DECIMAL(18,4),          -- banks only
  net_npa_pct            DECIMAL(18,4),          -- banks only
  PRIMARY KEY (company_id, quarter_end, statement_type),
  FOREIGN KEY (company_id)  REFERENCES dim_company (company_id),
  FOREIGN KEY (quarter_end) REFERENCES dim_date (date_id)
);

INSERT INTO fact_financials
SELECT c.company_id,
       q.quarter_end,
       q.statement_type,
       MAX(CASE WHEN q.metric IN ('Sales', 'Revenue')                         THEN q.value_num END),
       MAX(CASE WHEN q.metric IN ('YoY Sales growth', 'YoY Revenue growth')   THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Expenses'          THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Operating Profit'  THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'OPM %'             THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Other Income'      THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Interest'          THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Depreciation'      THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Profit before tax' THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Tax %'             THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Net Profit'        THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'EPS in Rs'         THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Financing Profit'  THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Financing Margin %' THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Gross NPA %'       THEN q.value_num END),
       MAX(CASE WHEN q.metric = 'Net NPA %'         THEN q.value_num END)
FROM stg_quarterly_dedup q
JOIN dim_company c ON c.symbol = q.symbol
GROUP BY c.company_id, q.quarter_end, q.statement_type;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '6 financials', 'companies in the company list with no quarterly data', COUNT(*),
       'kept in dim_company, no financial rows'
FROM dim_company c
WHERE NOT EXISTS (SELECT 1 FROM fact_financials f WHERE f.company_id = c.company_id);


-- =====================================================================
-- PART 7. COMPANY FLAGS (labels to filter on in your analysis)
-- =====================================================================
CREATE TABLE company_flags AS
SELECT c.company_id,
       c.symbol,
       COALESCE(p.price_days, 0)        AS price_days,
       p.first_price_date,
       CASE WHEN COALESCE(p.price_days, 0) >= 1000 THEN 1 ELSE 0 END
                                        AS enough_price_history,
       COALESCE(f.quarters, 0)          AS quarters_reported,
       CASE WHEN COALESCE(f.quarters, 0) >= 12 THEN 1 ELSE 0 END
                                        AS enough_financial_history,
       COALESCE(f.is_financial, 0)      AS is_bank_or_finance_company,
       COALESCE(f.uses_standalone, 0)   AS has_standalone_quarters
FROM dim_company c
LEFT JOIN (
  SELECT company_id, COUNT(*) AS price_days, MIN(date_id) AS first_price_date
  FROM fact_prices
  GROUP BY company_id
) p ON p.company_id = c.company_id
LEFT JOIN (
  SELECT company_id,
         COUNT(*) AS quarters,
         MAX(CASE WHEN financing_profit IS NOT NULL THEN 1 ELSE 0 END) AS is_financial,
         MAX(CASE WHEN statement_type = 'standalone' THEN 1 ELSE 0 END) AS uses_standalone
  FROM fact_financials
  GROUP BY company_id
) f ON f.company_id = c.company_id;

ALTER TABLE company_flags ADD PRIMARY KEY (company_id);

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '7 flags', 'companies with under 1000 price days (short history)', COUNT(*),
       'kept, flagged enough_price_history = 0'
FROM company_flags
WHERE enough_price_history = 0;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '7 flags', 'companies with under 12 quarters of results', COUNT(*),
       'kept, flagged enough_financial_history = 0'
FROM company_flags
WHERE enough_financial_history = 0;


-- =====================================================================
-- PART 8. UNUSUAL PRICE JUMPS (flagged, never deleted)
--         A move of more than 40 percent in one day can be a real event
--         or a data error such as an unadjusted stock split.
-- =====================================================================
CREATE TABLE dq_price_jumps AS
SELECT company_id, date_id, prev_close, close_price,
       ROUND((close_price / prev_close - 1) * 100, 1) AS pct_move
FROM (
  SELECT company_id, date_id, close_price,
         LAG(close_price) OVER (PARTITION BY company_id ORDER BY date_id) AS prev_close
  FROM fact_prices
) t
WHERE prev_close IS NOT NULL
  AND ABS(close_price / prev_close - 1) > 0.40;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '8 jumps', 'one day price moves above 40 percent', COUNT(*),
       'listed in dq_price_jumps for review, not changed'
FROM dq_price_jumps;


-- =====================================================================
-- PART 9. FINAL CHECKS (every result should be 0 where it says "expect 0")
-- =====================================================================
INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'price rows with no company (expect 0)', COUNT(*), 'check only'
FROM fact_prices p
LEFT JOIN dim_company c ON c.company_id = p.company_id
WHERE c.company_id IS NULL;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'financial rows with no company (expect 0)', COUNT(*), 'check only'
FROM fact_financials f
LEFT JOIN dim_company c ON c.company_id = f.company_id
WHERE c.company_id IS NULL;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'companies with no sector (expect 0)', COUNT(*), 'check only'
FROM dim_company
WHERE sector_id IS NULL;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'net profit missing in financial rows (for information)', COUNT(*), 'check only'
FROM fact_financials
WHERE net_profit IS NULL;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'rows in dim_company', COUNT(*), 'final count' FROM dim_company;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'rows in fact_prices', COUNT(*), 'final count' FROM fact_prices;

INSERT INTO dq_log (step, what_we_found, row_count, what_we_did)
SELECT '9 check', 'rows in fact_financials', COUNT(*), 'final count' FROM fact_financials;


-- =====================================================================
-- DONE. NOW RUN THESE TWO LINES ONE AT A TIME TO SEE THE RESULTS:
--   SELECT * FROM dq_log;
--   SELECT * FROM company_flags LIMIT 20;
-- The dq_log table is the "data problems found and fixed" section
-- of your README.
-- =====================================================================
