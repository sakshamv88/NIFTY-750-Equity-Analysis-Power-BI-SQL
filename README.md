# Nifty 750 analysis with MySQL and Power BI

I built a MySQL database of 750 Indian listed companies and used it to answer three questions:

1. Which companies grew their profit the most inside each sector?
2. Which sectors gave the best return over a rolling 12 months?
3. Which companies made more profit but saw their share price fall?

The results are shown in a two page Power BI report.

![Sector performance page](images/page1_sector_performance.png)
![Company earnings and prices page](images/page2_company_earnings.png)

## What I found

**1. Big profit growth often comes from a weak starting year, not a strong ending year.**
Across the top 5 companies in each of 22 sectors (101 companies), 15 companies grew profit by more than 300%. Titagarh Rail Systems went from ₹7 crore to ₹215 crore, a rise of 2,971%. Most of that jump is because one loss quarter of ₹124 crore sat in the earlier period. Signature Global is another case. One quarter made ₹1,152 crore of its ₹1,157 crore profit over the last four quarters. I added a flag for this. It marks 14 of the 101 companies.

**2. Small sectors can top the ranking. The ranking needs care.**
I ranked sectors by their 12 month return at 83 month ends, from January 2020 to November 2026. Utilities came first 19 times. It had only 2 or 3 stocks in every window. Forest Materials came first 7 times with a single stock. Together, 26 of the 83 first places went to sectors with 3 or fewer stocks. In the latest window (November 2026), Telecommunication led with 44.38% across 13 stocks, followed by Healthcare at 27.17% across 68 stocks. The report shows the stock count next to each return so readers can judge how much to trust it.

**3. 217 companies earned more profit while their share price fell.**
This is for the year ending 30 September 2026, across 20 sectors. Financial Services has the most, with 45 companies. The middle company in this group grew profit by 19.9% while its price fell by 16.8%. Apollo Tyres is one example. Its last four quarters of profit rose from ₹793 crore to ₹1,743 crore, while its price fell from ₹467.01 to ₹404.70, a decrease of 13.34%. I did not compare this with the market, so some of these price falls may be a general market fall and not something about these companies.

## The data

| Source | What it gives | Rows |
|---|---|---|
| NSE index file (niftyindices.com) | Company name, sector, ISIN | 751 companies |
| Yahoo Finance (yfinance) | Daily closing price and volume from 2019 | 1,224,046 rows, 750 companies |
| Screener.in | Quarterly results (sales, profit, EPS and others) | 9,421 company quarters, 747 companies |

The raw files are not in this repository. See "Run it yourself" for how to download them again.

Money values from Screener are in ₹ crore. Prices are in ₹.

## How the database is organised

```mermaid
flowchart TD
    S[dim_sector] --> C[dim_company]
    C --> P[fact_prices]
    C --> F[fact_financials]
    D[dim_date] --> P
    D --> F
```

| Table | One row is |
|---|---|
| `dim_sector` | One industry (22) |
| `dim_company` | One company (750) |
| `dim_date` | One date |
| `fact_prices` | One company on one trading day |
| `fact_financials` | One company in one quarter, on a consolidated or standalone basis |

The three raw tables (`raw_company_master`, `raw_prices`, `raw_quarterly`) are never changed. The build script only reads them.

## Problems I found in the data and what I did

The build script writes every step to a table called `dq_log`.

| Problem | Count | What I did |
|---|---|---|
| Placeholder symbol in the NSE file | 1 | Removed |
| Quarterly rows with broken headers (4 companies) | 46 | Removed |
| Companies with no quarterly data | 7 | Kept in the company table, no financial rows |
| Quarterly figures reported as standalone, not consolidated | 733 company quarters | Kept and flagged, and my queries prefer consolidated |
| Companies with under 1,000 price days | 135 | Kept and flagged |
| Companies with under 12 quarters of results | 62 | Kept and flagged |
| Days with zero volume | 2,866 | Kept, because the price is still valid |
| Daily price moves above 40% | 32 | Listed in `dq_price_jumps`, not changed |

Banks and finance companies report different line items (financing profit and bad loan ratios), so those have their own columns. Net profit is the one measure every company has, so my comparisons use it.

## The three SQL analyses

| Question | Method |
|---|---|
| **Q1. Top 5 profit growers per sector** | Add up net profit for the last 4 quarters and for the 4 before that. Keep companies with 8 quarters and positive profit in both periods. Rank inside each sector with `RANK()`. Flag companies where one quarter is over half of the recent profit. |
| **Q2. 12 month sector returns** | Find month ends 12 months apart with `LAG()`. Work out each stock's return, then average within each sector with equal weights. Rank sectors at each month end. Count stocks and flagged price moves. |
| **Q3. Profit up, price down** | Compare two consecutive 4 quarter profit totals on one reporting basis. Join prices at both year ends. Keep companies with higher profit and a lower price. |

Skills used: CTEs, window functions (`ROW_NUMBER`, `RANK`, `LAG`), joins across a star schema, and `CASE` pivoting.

## What these results cannot tell you

- **Sector ranking in Q2 is weak for small sectors.** Sectors with few stocks can move a lot and may top the ranking just by luck.
- **Q2 uses today's company list for past years.** Companies that were dropped or delisted are missing, which tends to make past returns look better.
- **Q3 has no market comparison.** A price fall may reflect the market, not the company itself.
- **Q3 uses the quarter end date for the price.** Results are usually published weeks later, so an investor could not have known this profit on that day.
- **Q1 percentages depend on the starting profit.** Growth from a small profit looks huge.
- **I did not check each company for share splits or bonus issues.** The 32 large price moves are listed so they can be reviewed.
- **Profit and price are not causes of each other.** These are comparisons, not proof.

## Run it yourself

You need MySQL 8.0 or higher and MySQL Workbench. Loading about 1.2 million rows takes a while, so raise the Workbench read timeout (Edit, Preferences, SQL Editor, MySQL Session) to 3600 seconds.

1. Get the data:
   - The company list from niftyindices.com (the Nifty 750 constituents).
   - Prices with the `yfinance` Python library, using the symbol plus `.NS`, from 2019.
   - Quarterly results from Screener.in, for personal use and following their terms.
2. Run `SQL Commands/Creating_tables.sql`.
3. Run `SQL Commands/Loading_Files_nifty.sql`, after changing `YOUR_FOLDER` to the folder holding your files.
4. Run `SQL Commands/NIFTY_Workbench.sql` to build the clean tables. Then run `SELECT * FROM dq_log;` to see the checks.
5. Run `Q1_Nifty.sql`, `Q2_Nifty.sql` and `Q3_Nifty.sql` and export each result as a CSV.
6. Open `NIFTY750_BI_Report.pbix` in Power BI Desktop and point its three sources to your CSV files.

| SQL result | CSV file in `Processed Dataset` | Power BI table |
|---|---|---|
| Q1 | `NIFTY_project_result_q1.csv` | `Q1_Profit_Growth` |
| Q2 | `NIFTY_project_result_q2.csv` | `Q2_Sector_Returns` |
| Q3 | `NIFTY_project_result_q3.csv` | `Q3_ProfitUp_PriceDown` |

## The Power BI report

- **Sector Performance:** compares the 22 sectors for November 2026, with the 12 month return history for the sector you pick.
- **Company Earnings and Prices:** shows the top profit growers for a chosen sector, and a scatter chart of profit growth against price return for the Q3 companies.

## Repository contents

```
README.md
NIFTY750_BI_Report.pbix
SQL Commands/       table creation, loading, warehouse build, Q1, Q2, Q3
Processed Dataset/  the three result CSV files
images/             report screenshots
```
