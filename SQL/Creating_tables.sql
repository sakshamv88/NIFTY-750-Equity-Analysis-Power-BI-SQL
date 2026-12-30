create database nifty750;
use nifty750;

create table raw_company_master(
  company_name VARCHAR(200),
  industry     VARCHAR(100),
  symbol       VARCHAR(30),
  series       VARCHAR(5),
  isin_code    VARCHAR(20)
);

CREATE TABLE raw_prices (
  symbol      VARCHAR(30),
  price_date  DATE,
  close_price DECIMAL(14,4),
  volume      BIGINT
);

set global local_infile=1;

USE nifty750;

SELECT 'fact_prices' AS table_name, COUNT(*) AS row_count FROM fact_prices
UNION ALL SELECT 'fact_financials', COUNT(*) FROM fact_financials
UNION ALL SELECT 'dim_company', COUNT(*) FROM dim_company
UNION ALL SELECT 'company_flags', COUNT(*) FROM company_flags
UNION ALL SELECT 'dq_log', COUNT(*) FROM dq_log;

SELECT 'raw_quarterly' AS tbl, COUNT(*) AS n FROM raw_quarterly
UNION ALL SELECT 'stg_quarterly', COUNT(*) FROM stg_quarterly
UNION ALL SELECT 'stg_quarterly_clean', COUNT(*) FROM stg_quarterly_clean
UNION ALL SELECT 'stg_quarterly_dedup', COUNT(*) FROM stg_quarterly_dedup
UNION ALL SELECT 'dim_company', COUNT(*) FROM dim_company
UNION ALL SELECT 'fact_financials', COUNT(*) FROM fact_financials;
