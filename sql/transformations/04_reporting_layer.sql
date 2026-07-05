-- =============================================================================
-- 04_reporting_layer.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : Core → Reporting 层聚合。预先聚合好的报表数据
--          直接供 Streamlit Dashboard 查询展示(原注释写的是 Power BI，
--          本项目实际用 Streamlit 替代，已更正)。
--          每次运行流水线都会全量刷新一遍。
--
-- ⚠️ 当前状态：这个文件里的逻辑已经完整搬到了
--    sql/stored_procedures/sp_refresh_reporting.sql 存储过程里，
--    run_pipeline.py 现在通过 EXEC dbo.sp_refresh_reporting 一次性调用，
--    不再单独执行这个文件。保留作为手动调试/参考用途。
-- =============================================================================

USE [bi_reporting_db];
GO

DECLARE @run_date DATE = CAST(GETDATE() AS DATE);

INSERT INTO dbo.pipeline_log (run_date, stage, status, message)
VALUES (@run_date, 'Reporting', 'Started', 'Reporting layer aggregation initiated');

-- =============================================================================
-- 1. 月度收入汇总
-- =============================================================================

TRUNCATE TABLE dbo.rpt_monthly_revenue;

INSERT INTO dbo.rpt_monthly_revenue (
    month_label,
    txn_year,
    txn_month,
    total_revenue,
    total_cost,
    total_gross_profit,
    avg_profit_margin,
    transaction_count,
    units_sold
)
SELECT
    txn_month_label                         AS month_label,
    txn_year,
    txn_month,
    ROUND(SUM(revenue), 2)                  AS total_revenue,
    ROUND(SUM(cost), 2)                     AS total_cost,
    ROUND(SUM(gross_profit), 2)             AS total_gross_profit,
    ROUND(AVG(profit_margin), 6)            AS avg_profit_margin,
    COUNT(*)                                AS transaction_count,
    SUM(units_sold)                         AS units_sold
FROM dbo.core_sales
GROUP BY txn_month_label, txn_year, txn_month;

-- =============================================================================
-- 2. 区域汇总
-- =============================================================================

TRUNCATE TABLE dbo.rpt_regional_summary;

INSERT INTO dbo.rpt_regional_summary (
    region,
    txn_year,
    total_revenue,
    total_cost,
    total_gross_profit,
    avg_profit_margin,
    transaction_count
)
SELECT
    region,
    txn_year,
    ROUND(SUM(revenue), 2)          AS total_revenue,
    ROUND(SUM(cost), 2)             AS total_cost,
    ROUND(SUM(gross_profit), 2)     AS total_gross_profit,
    ROUND(AVG(profit_margin), 6)    AS avg_profit_margin,
    COUNT(*)                        AS transaction_count
FROM dbo.core_sales
GROUP BY region, txn_year;

-- =============================================================================
-- 3. 产品汇总
-- =============================================================================

TRUNCATE TABLE dbo.rpt_product_summary;

INSERT INTO dbo.rpt_product_summary (
    product_category,
    product_name,
    txn_year,
    total_revenue,
    total_gross_profit,
    avg_profit_margin,
    units_sold,
    transaction_count
)
SELECT
    product_category,
    product_name,
    txn_year,
    ROUND(SUM(revenue), 2)          AS total_revenue,
    ROUND(SUM(gross_profit), 2)     AS total_gross_profit,
    ROUND(AVG(profit_margin), 6)    AS avg_profit_margin,
    SUM(units_sold)                 AS units_sold,
    COUNT(*)                        AS transaction_count
FROM dbo.core_sales
GROUP BY product_category, product_name, txn_year;

-- =============================================================================
-- 记录本阶段执行完成的日志
-- =============================================================================

UPDATE dbo.pipeline_log
SET
    status            = 'Completed',
    records_processed = (SELECT COUNT(*) FROM dbo.rpt_monthly_revenue)
                      + (SELECT COUNT(*) FROM dbo.rpt_regional_summary)
                      + (SELECT COUNT(*) FROM dbo.rpt_product_summary),
    end_time          = SYSDATETIME(),
    message           = 'Reporting layer aggregation complete'
WHERE run_date = @run_date AND stage = 'Reporting' AND status = 'Started';

-- =============================================================================
-- 校验（在 SSMS 里手动运行时可以直接看到聚合结果是否符合预期）
-- =============================================================================

SELECT 'rpt_monthly_revenue'  AS table_name, COUNT(*) AS row_count FROM dbo.rpt_monthly_revenue
UNION ALL
SELECT 'rpt_regional_summary', COUNT(*) FROM dbo.rpt_regional_summary
UNION ALL
SELECT 'rpt_product_summary',  COUNT(*) FROM dbo.rpt_product_summary;

-- 收入最高的 5 个月份
SELECT TOP 5
    month_label,
    CAST(total_revenue AS DECIMAL(16,0))        AS revenue,
    CAST(total_gross_profit AS DECIMAL(16,0))   AS gross_profit,
    transaction_count
FROM dbo.rpt_monthly_revenue
ORDER BY total_revenue DESC;

-- 各区域业绩概览
SELECT
    region,
    txn_year,
    CAST(total_revenue AS DECIMAL(16,0))            AS revenue,
    CAST(avg_profit_margin * 100 AS DECIMAL(8,1))   AS margin_pct
FROM dbo.rpt_regional_summary
ORDER BY txn_year, total_revenue DESC;
GO

-- =============================================================================
-- END OF REPORTING LAYER
-- =============================================================================