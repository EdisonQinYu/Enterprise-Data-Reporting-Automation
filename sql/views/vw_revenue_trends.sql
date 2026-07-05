-- =============================================================================
-- vw_revenue_trends.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : 月度收入趋势分析,包含环比(MoM)和同比(YoY)增长率对比。
--          (原注释提到"供 Power BI 使用",本项目实际用 Streamlit 替代)
-- =============================================================================

USE [bi_reporting_db];
GO

CREATE OR ALTER VIEW dbo.vw_revenue_trends AS
WITH monthly AS (
    -- 直接读取 reporting 层已经按月聚合好的数据，不重复计算
    SELECT
        month_label,
        txn_year,
        txn_month,
        total_revenue,
        total_cost,
        total_gross_profit,
        avg_profit_margin,
        transaction_count,
        units_sold
    FROM dbo.rpt_monthly_revenue
),
with_lag AS (
    SELECT
        m.month_label,
        m.txn_year,
        m.txn_month,
        m.total_revenue,
        m.total_cost,
        m.total_gross_profit,
        m.avg_profit_margin,
        m.transaction_count,
        m.units_sold,
        -- 用 LAG 窗口函数取"上一个月"的收入，用于计算环比(MoM)增长
        LAG(m.total_revenue, 1) OVER (ORDER BY m.txn_year, m.txn_month)    AS prev_month_revenue,
        -- 用自连接(self-join)取"去年同月"的收入，用于计算同比(YoY)增长
        py.total_revenue                                                     AS prev_year_revenue
    FROM monthly m
    LEFT JOIN monthly py
        ON py.txn_year  = m.txn_year - 1
       AND py.txn_month = m.txn_month
)
SELECT
    month_label,
    txn_year,
    txn_month,
    CAST(total_revenue AS DECIMAL(16,2))            AS total_revenue,
    CAST(total_cost AS DECIMAL(16,2))               AS total_cost,
    CAST(total_gross_profit AS DECIMAL(16,2))       AS total_gross_profit,
    CAST(avg_profit_margin * 100 AS DECIMAL(8,2))   AS profit_margin_pct,
    transaction_count,
    units_sold,

    -- 环比增长率(%)：和上个月相比涨了/跌了多少
    CASE
        WHEN prev_month_revenue IS NULL OR prev_month_revenue = 0 THEN NULL
        ELSE CAST(
            (total_revenue - prev_month_revenue) / prev_month_revenue * 100
            AS DECIMAL(8,2)
        )
    END                                             AS mom_growth_pct,

    -- 同比增长率(%)：和去年同月相比涨了/跌了多少
    CASE
        WHEN prev_year_revenue IS NULL OR prev_year_revenue = 0 THEN NULL
        ELSE CAST(
            (total_revenue - prev_year_revenue) / prev_year_revenue * 100
            AS DECIMAL(8,2)
        )
    END                                             AS yoy_growth_pct,

    -- 年初至今累计收入(YTD)：每年1月重新从0开始累计
    SUM(total_revenue) OVER (
        PARTITION BY txn_year
        ORDER BY txn_month
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    )                                               AS ytd_revenue

FROM with_lag;
GO

-- 快速预览：查看最近12条数据是否符合预期
SELECT TOP 12 * FROM dbo.vw_revenue_trends ORDER BY txn_year, txn_month;
GO