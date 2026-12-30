-- QUESTION 1: Which 5 companies in each sector grew net profit the most?
-- Growth = profit of the last 4 quarters compared with the 4 quarters before that.
-- Only companies with 8 recent quarters and positive profit in both periods are
-- included, because a percentage growth from a loss or a tiny base is misleading.
-- Banks and finance companies are included, since net profit is reported by all.
-- Profit is in Rs crore.
USE nifty750;

WITH one_row_per_quarter AS (          -- Step 1: one row per company per quarter
  SELECT f.company_id, f.quarter_end, f.net_profit,
         ROW_NUMBER() OVER (
           PARTITION BY f.company_id, f.quarter_end
           ORDER BY (f.statement_type = 'consolidated') DESC   -- prefer consolidated
         ) AS pick
  FROM fact_financials f
  WHERE f.net_profit IS NOT NULL
),
numbered AS (                           -- Step 2: number quarters, newest = 1
  SELECT company_id, quarter_end, net_profit,
         ROW_NUMBER() OVER (PARTITION BY company_id ORDER BY quarter_end DESC) AS rn
  FROM one_row_per_quarter
  WHERE pick = 1
),
growth AS (                             -- Step 3: last 4 quarters vs the 4 before
  SELECT company_id,
         SUM(CASE WHEN rn BETWEEN 1 AND 4 THEN net_profit END) AS profit_last_4q,
         SUM(CASE WHEN rn BETWEEN 5 AND 8 THEN net_profit END) AS profit_prev_4q,
         MAX(CASE WHEN rn BETWEEN 1 AND 4 THEN net_profit END)
           / SUM(CASE WHEN rn BETWEEN 1 AND 4 THEN net_profit END) AS biggest_q_share,
         COUNT(*)                                              AS quarters_used,
         MAX(quarter_end)                                      AS latest_quarter
  FROM numbered
  WHERE rn <= 8
  GROUP BY company_id
),
ranked AS (                             -- Step 4: rank inside each sector
  SELECT s.sector_name, c.symbol, c.company_name,
         g.profit_prev_4q, g.profit_last_4q,
         ROUND((g.profit_last_4q / g.profit_prev_4q - 1) * 100, 1) AS growth_pct,
         -- YES means one single quarter made up over half of the last 4 quarters
         -- of profit, so the growth may come from a one off gain, not a trend
         CASE WHEN g.biggest_q_share > 0.5 THEN 'YES' ELSE 'no' END AS one_quarter_driven,
         RANK() OVER (
           PARTITION BY s.sector_name
           ORDER BY (g.profit_last_4q / g.profit_prev_4q) DESC
         ) AS rank_in_sector
  FROM growth g
  JOIN dim_company c ON c.company_id = g.company_id
  JOIN dim_sector  s ON s.sector_id  = c.sector_id
  WHERE g.quarters_used = 8
    AND g.profit_prev_4q > 0
    AND g.profit_last_4q > 0
    AND g.latest_quarter >= (SELECT DATE_SUB(MAX(quarter_end), INTERVAL 3 MONTH)
                             FROM fact_financials)
)
SELECT sector_name, rank_in_sector, symbol, company_name,
       profit_prev_4q, profit_last_4q, growth_pct, one_quarter_driven
FROM ranked
WHERE rank_in_sector <= 5
ORDER BY sector_name, rank_in_sector;
