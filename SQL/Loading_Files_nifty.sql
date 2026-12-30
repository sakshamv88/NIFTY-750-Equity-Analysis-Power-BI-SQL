USE nifty750;

LOAD DATA LOCAL INFILE 'C:/Users/SAKSHAM/Downloads/nifty750_master.csv.csv'
INTO TABLE raw_company_master
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(company_name, industry, symbol, series, @isin)
SET isin_code = TRIM(REPLACE(@isin, '\r', ''));

LOAD DATA LOCAL INFILE 'C:/Users/SAKSHAM/Downloads/raw_prices.csv'
INTO TABLE raw_prices
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(symbol, price_date, @close, @vol)
SET close_price = NULLIF(TRIM(@close), ''),
    volume = NULLIF(TRIM(REPLACE(@vol, '\r', '')), '');
    
SELECT COUNT(*) FROM raw_company_master;

SELECT COUNT(*) AS total_rows,
       COUNT(DISTINCT symbol) AS companies,
       MIN(price_date) AS first_date,
       MAX(price_date) AS last_date,
       SUM(volume IS NULL) AS null_volume,
       SUM(volume = 0) AS zero_volume
FROM raw_prices;

SELECT * FROM raw_prices WHERE symbol = '360ONE' ORDER BY price_date LIMIT 3;
USE nifty750;

CREATE TABLE raw_quarterly (
  symbol        VARCHAR(30),
  metric        VARCHAR(100),
  quarter_label VARCHAR(40),
  value_text    VARCHAR(30)
);

LOAD DATA LOCAL INFILE 'C:/Users/SAKSHAM/Downloads/raw_quarterly_long.csv'
INTO TABLE raw_quarterly
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(symbol, metric, quarter_label, @val)
SET value_text = TRIM(REPLACE(@val, '\r', ''));
