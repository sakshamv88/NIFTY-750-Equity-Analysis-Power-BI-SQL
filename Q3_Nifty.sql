-- Q3: Which companies grew trailing four-quarter net profit while their
-- share prices fell over the same year? MySQL 8, retrospective comparison.
-- Reported profits can become public after the quarter end.
USE nifty750;

WITH report_period AS (
    SELECT MAX(quarter_end) AS end_q
    FROM fact_financials
    WHERE net_profit IS NOT NULL
),
price_dates AS (
    -- Use the last available market date in each target month.
    SELECT r.end_q,
           (SELECT MAX(date_id) FROM fact_prices
            WHERE date_id BETWEEN DATE_SUB(DATE_ADD(r.end_q, INTERVAL 1 DAY), INTERVAL 13 MONTH)
                              AND LAST_DAY(DATE_SUB(r.end_q, INTERVAL 1 YEAR))) AS start_date,
           (SELECT MAX(date_id) FROM fact_prices
            WHERE date_id BETWEEN DATE_SUB(DATE_ADD(r.end_q, INTERVAL 1 DAY), INTERVAL 1 MONTH)
                              AND r.end_q) AS end_date
    FROM report_period r
),
profit_totals AS (
    -- The warehouse key allows one row per company, quarter end and basis.
    -- Eight distinct fiscal quarter-end dates on one basis are required.
    SELECT f.company_id, f.statement_type,
           SUM(CASE WHEN f.quarter_end > LAST_DAY(DATE_SUB(r.end_q, INTERVAL 1 YEAR))
                    THEN f.net_profit ELSE 0 END) AS recent_profit_cr,
           SUM(CASE WHEN f.quarter_end <= LAST_DAY(DATE_SUB(r.end_q, INTERVAL 1 YEAR))
                    THEN f.net_profit ELSE 0 END) AS prior_profit_cr
    FROM fact_financials f
    CROSS JOIN report_period r
    WHERE f.quarter_end > LAST_DAY(DATE_SUB(r.end_q, INTERVAL 2 YEAR))
      AND f.quarter_end <= r.end_q
      AND MOD(PERIOD_DIFF(EXTRACT(YEAR_MONTH FROM r.end_q),
                          EXTRACT(YEAR_MONTH FROM f.quarter_end)), 3) = 0
      AND f.quarter_end = LAST_DAY(f.quarter_end)
      AND f.net_profit IS NOT NULL
    GROUP BY f.company_id, f.statement_type
    HAVING COUNT(*) = 8
),
preferred_basis AS (
    SELECT t.*, ROW_NUMBER() OVER (
        PARTITION BY company_id ORDER BY (statement_type = 'consolidated') DESC
    ) AS pick
     FROM profit_totals t
)
SELECT s.sector_name, c.symbol, c.company_name, t.statement_type,
       d.end_q AS profit_period_end, t.prior_profit_cr, t.recent_profit_cr,
       ROUND(100 * (t.recent_profit_cr / t.prior_profit_cr - 1), 2) AS profit_growth_pct,
       d.start_date, d.end_date, p0.close_price AS start_price, p1.close_price AS end_price,
       ROUND(100 * (p1.close_price / p0.close_price - 1), 2) AS price_return_pct,
       EXISTS (
           SELECT 1 FROM dq_price_jumps j
           WHERE j.company_id = t.company_id
             AND j.date_id > d.start_date AND j.date_id <= d.end_date
       ) AS had_flagged_move
FROM preferred_basis t
JOIN dim_company c ON c.company_id = t.company_id
JOIN dim_sector s ON s.sector_id = c.sector_id
CROSS JOIN price_dates d
JOIN fact_prices p0 ON p0.company_id = t.company_id AND p0.date_id = d.start_date
JOIN fact_prices p1 ON p1.company_id = t.company_id AND p1.date_id = d.end_date
WHERE t.pick = 1
  AND t.prior_profit_cr > 0
  AND t.recent_profit_cr > t.prior_profit_cr
  AND p1.close_price > 0 AND p1.close_price < p0.close_price
ORDER BY t.recent_profit_cr / t.prior_profit_cr DESC, c.symbol;
