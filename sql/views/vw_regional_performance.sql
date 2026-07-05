-- =============================================================================
-- vw_regional_performance.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : 按区域统计收入、利润和同比增长情况。
--          (原注释提到"供 Power BI 使用",本项目实际用 Streamlit 替代)
-- =============================================================================

USE [bi_reporting_db];
GO

CREATE OR ALTER VIEW dbo.vw_regional_performance AS
WITH regional_yoy AS (
    -- 通过自连接(self-join)把"今年"和"去年同区域"的数据拼在同一行，方便算同比
    SELECT
        r.region,
        r.txn_year,
        r.total_revenue,
        r.total_cost,
        r.total_gross_profit,
        r.avg_profit_margin,
        r.transaction_count,
        py.total_revenue    AS prior_year_revenue,
        py.total_gross_profit AS prior_year_profit
    FROM dbo.rpt_regional_summary r
    LEFT JOIN dbo.rpt_regional_summary py
        ON py.region   = r.region
       AND py.txn_year = r.txn_year - 1
),
top_reps AS (
    -- 找出每个 区域+年份 组合里，收入最高的那个销售代表
    SELECT
        region,
        txn_year,
        sales_rep,
        SUM(revenue)    AS rep_revenue,
        RANK() OVER (
            PARTITION BY region, txn_year
            ORDER BY SUM(revenue) DESC
        )               AS rep_rank
    FROM dbo.core_sales
    GROUP BY region, txn_year, sales_rep
)
SELECT
    r.region,
    r.txn_year,
    CAST(r.total_revenue AS DECIMAL(16,2))              AS total_revenue,
    CAST(r.total_cost AS DECIMAL(16,2))                 AS total_cost,
    CAST(r.total_gross_profit AS DECIMAL(16,2))         AS total_gross_profit,
    CAST(r.avg_profit_margin * 100 AS DECIMAL(8,2))     AS profit_margin_pct,
    r.transaction_count,

    -- 同比收入增长率(%)
    CASE
        WHEN r.prior_year_revenue IS NULL OR r.prior_year_revenue = 0 THEN NULL
        ELSE CAST(
            (r.total_revenue - r.prior_year_revenue) / r.prior_year_revenue * 100
            AS DECIMAL(8,2)
        )
    END                                                 AS yoy_revenue_growth_pct,

    -- 该区域收入占当年全部区域总收入的比例(%)
    CAST(
        r.total_revenue /
        NULLIF(SUM(r.total_revenue) OVER (PARTITION BY r.txn_year), 0) * 100
        AS DECIMAL(8,2)
    )                                                   AS region_revenue_share_pct,

    -- 平均每笔交易金额
    CAST(
        r.total_revenue / NULLIF(r.transaction_count, 0)
        AS DECIMAL(14,2)
    )                                                   AS avg_transaction_value,

    -- 该区域该年份表现最好的销售代表，及其贡献的收入
    tr.sales_rep                                        AS top_sales_rep,
    CAST(tr.rep_revenue AS DECIMAL(14,2))               AS top_rep_revenue

FROM regional_yoy r
LEFT JOIN top_reps tr
    ON tr.region   = r.region
   AND tr.txn_year = r.txn_year
   AND tr.rep_rank = 1;
GO