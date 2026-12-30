-- Q2. At each month-end, what would Rs 100 invested equally in each
-- sector's eligible stocks 12 months earlier be worth?
-- MySQL 8. The warehouse copies raw_prices.close_price into fact_prices.
-- Confirm the source's split and bonus adjustments before interpreting ranks.
-- dq_price_jumps records moves above 40% in absolute value between observations.
-- A flagged stock contributes its usual weight and counts once per window.
-- Scope: companies and sector assignments in dim_company. Each window
-- starts with equal weights, holds for 12 months and uses matched prices.
USE nifty750;

WITH month_ends AS (
    -- Use a common market date for every sector. Load complete price
    -- history through each reported month; omit the current calendar month.
    SELECT YEAR(date_id) * 12 + MONTH(date_id) AS month_number,
           MAX(date_id) AS end_date
    FROM fact_prices
    WHERE date_id < DATE_FORMAT(CURRENT_DATE, '%Y-%m-01')
    GROUP BY YEAR(date_id) * 12 + MONTH(date_id)
),
windows_12m AS (
    SELECT end_date, month_number,
           LAG(end_date, 12) OVER (ORDER BY month_number) AS start_date,
           LAG(month_number, 12) OVER (ORDER BY month_number) AS start_month
    FROM month_ends
),
stock_returns AS (
    SELECT w.start_date, w.end_date, c.sector_id,
           p1.close_price / p0.close_price - 1 AS stock_return,
           EXISTS (
               SELECT 1
               FROM dq_price_jumps j
               WHERE j.company_id = p0.company_id
                 AND j.date_id > w.start_date
                 AND j.date_id <= w.end_date
           ) AS had_flagged_move
    FROM windows_12m w
    JOIN fact_prices p0 ON p0.date_id = w.start_date
    JOIN fact_prices p1 ON p1.company_id = p0.company_id
                       AND p1.date_id = w.end_date
    JOIN dim_company c ON c.company_id = p0.company_id
    WHERE w.month_number - w.start_month = 12
      AND p0.close_price > 0
      AND p1.close_price > 0
),
sector_returns AS (
    SELECT start_date, end_date, sector_id,
           COUNT(*) AS stocks_used,
           SUM(had_flagged_move) AS stocks_with_flagged_move,
           AVG(stock_return) AS sector_return
    FROM stock_returns
    GROUP BY start_date, end_date, sector_id
)
SELECT r.start_date, r.end_date, s.sector_name, r.stocks_used,
       r.stocks_with_flagged_move,
       ROUND(100 * r.sector_return, 2) AS return_12m_pct,
       ROUND(100 * (1 + r.sector_return), 2) AS ending_value_rs,
       RANK() OVER (PARTITION BY r.end_date
                    ORDER BY r.sector_return DESC) AS sector_rank
FROM sector_returns r
JOIN dim_sector s ON s.sector_id = r.sector_id
ORDER BY r.end_date DESC, sector_rank, s.sector_name;
