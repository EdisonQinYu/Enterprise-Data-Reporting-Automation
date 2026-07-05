-- =============================================================================
-- vw_anomaly_detection.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : 月度收入波动区间图数据 + 异常交易计数统计。
--          (原注释提到"供 Power BI 使用",本项目实际用 Streamlit 替代)
--
-- ⚠️ 重要提示：这个视图只负责【读取和统计】rpt_anomalies 表里已有的异常记录，
-- 并不负责【计算】哪些交易是异常的。项目里目前没有任何代码会往
-- rpt_anomalies 表里写入数据（既没有 Python 逻辑，也没有对应的 SQL
-- 触发写入），所以这个视图查出来的 anomaly_count / anomalous_revenue
-- 目前会一直是 0。如果以后要让异常检测真正生效，需要单独实现"计算
-- Z-score 并把超过阈值的交易 INSERT 进 rpt_anomalies"这一步逻辑。
-- =============================================================================

USE [bi_reporting_db];
GO

CREATE OR ALTER VIEW dbo.vw_anomaly_detection AS
WITH monthly_stats AS (
    -- 按月统计收入的基础统计量：均值、极值、标准差
    SELECT
        txn_month_label,
        txn_year,
        txn_month,
        COUNT(*)                                AS txn_count,
        CAST(SUM(revenue) AS DECIMAL(16,2))     AS total_revenue,
        CAST(AVG(revenue) AS DECIMAL(14,2))     AS avg_revenue,
        CAST(MIN(revenue) AS DECIMAL(14,2))     AS min_revenue,
        CAST(MAX(revenue) AS DECIMAL(14,2))     AS max_revenue,
        -- 用 T-SQL 内置的 STDEV 聚合函数算标准差
        CAST(STDEV(revenue) AS DECIMAL(14,2))   AS stddev_revenue
    FROM dbo.core_sales
    GROUP BY txn_month_label, txn_year, txn_month
)
SELECT
    ms.txn_month_label,
    ms.txn_year,
    ms.txn_month,
    ms.txn_count,
    ms.total_revenue,
    ms.avg_revenue,
    ms.min_revenue,
    ms.max_revenue,
    ms.stddev_revenue,

    -- 用"均值 ± 2倍标准差"画出正常波动区间的上下界，
    -- 超出这个区间的交易理论上应被视为异常(需要额外逻辑去判定并写入 rpt_anomalies)
    CAST(ms.avg_revenue - 2 * ISNULL(ms.stddev_revenue, 0) AS DECIMAL(14,2)) AS lower_bound_2sd,
    CAST(ms.avg_revenue + 2 * ISNULL(ms.stddev_revenue, 0) AS DECIMAL(14,2)) AS upper_bound_2sd,

    -- 当月异常交易数量(如果 rpt_anomalies 是空的，这里永远是 0)
    ISNULL((
        SELECT COUNT(*)
        FROM dbo.rpt_anomalies a
        WHERE FORMAT(a.txn_date, 'yyyy-MM') = ms.txn_month_label
    ), 0)                                       AS anomaly_count,

    -- 当月异常交易的收入总和(同上，rpt_anomalies 为空时恒为 0)
    ISNULL((
        SELECT CAST(SUM(a.revenue) AS DECIMAL(16,2))
        FROM dbo.rpt_anomalies a
        WHERE FORMAT(a.txn_date, 'yyyy-MM') = ms.txn_month_label
    ), 0)                                       AS anomalous_revenue

FROM monthly_stats ms;
GO

-- =============================================================================
-- vw_product_analysis.sql
-- 用途   : 产品/品类维度的业绩表现分析，含排名和市场份额计算。
--
-- 说明：这个视图和上面的 vw_anomaly_detection 一起被打包在同一个物理文件里
-- (原始文件命名如此，逻辑上其实是两个完全独立的视图)。它才是
-- 之前文档里提到过的"产品分析视图"的真正实现——只是命名和你预期的
-- vw_product_performance 不一样，实际名字是 vw_product_analysis。
-- =============================================================================

CREATE OR ALTER VIEW dbo.vw_product_analysis AS
WITH product_totals AS (
    SELECT
        product_category,
        product_name,
        txn_year,
        SUM(revenue)            AS total_revenue,
        SUM(gross_profit)       AS total_gross_profit,
        AVG(profit_margin)      AS avg_profit_margin,
        SUM(units_sold)         AS units_sold,
        COUNT(*)                AS transaction_count,
        AVG(discount_pct)       AS avg_discount_pct,
        -- 该产品在"所属品类 + 当年"范围内，按收入排第几名
        RANK() OVER (
            PARTITION BY product_category, txn_year
            ORDER BY SUM(revenue) DESC
        )                       AS rank_in_category,
        -- 该产品在"全公司 + 当年"范围内，按收入排第几名
        RANK() OVER (
            PARTITION BY txn_year
            ORDER BY SUM(revenue) DESC
        )                       AS overall_rank
    FROM dbo.core_sales
    GROUP BY product_category, product_name, txn_year
)
SELECT
    pt.product_category,
    pt.product_name,
    pt.txn_year,
    CAST(pt.total_revenue AS DECIMAL(16,2))             AS total_revenue,
    CAST(pt.total_gross_profit AS DECIMAL(16,2))        AS total_gross_profit,
    CAST(pt.avg_profit_margin * 100 AS DECIMAL(8,2))    AS profit_margin_pct,
    pt.units_sold,
    pt.transaction_count,
    CAST(pt.avg_discount_pct AS DECIMAL(6,2))           AS avg_discount_pct,
    pt.rank_in_category,
    pt.overall_rank,
    -- 该产品收入占"所属品类 + 当年"总收入的比例(%)
    CAST(
        pt.total_revenue /
        NULLIF(SUM(pt.total_revenue) OVER (PARTITION BY pt.product_category, pt.txn_year), 0)
        * 100 AS DECIMAL(8,2)
    )                                                   AS category_share_pct
FROM product_totals pt;
GO