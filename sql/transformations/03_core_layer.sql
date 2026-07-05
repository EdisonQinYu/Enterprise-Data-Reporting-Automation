-- =============================================================================
-- 03_core_layer.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : Staging → Core 转换，加入业务逻辑、日期拆解、以及所有派生的
--          财务指标。采用全量刷新模式(TRUNCATE + INSERT)。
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
VALUES (@run_date, 'Transformation', 'Started', 'Core layer transformation initiated');

-- =============================================================================
-- 全量刷新模式：先清空表，再基于最新的 staging 数据重新计算插入
-- =============================================================================

TRUNCATE TABLE dbo.core_sales;

INSERT INTO dbo.core_sales (
    transaction_id,
    txn_date,
    txn_year,
    txn_quarter,
    txn_month,
    txn_month_label,
    product_name,
    product_category,
    region,
    sales_rep,
    customer_id,
    customer_segment,
    channel,
    units_sold,
    unit_price,
    revenue,
    cost,
    gross_profit,
    profit_margin,
    discount_pct,
    discount_amount,
    is_profitable
)
SELECT
    -- 主键
    s.transaction_id,

    -- 日期拆解（用 T-SQL 内置函数把日期拆成年/季度/月，方便后续按不同粒度聚合）
    s.record_date                                           AS txn_date,
    YEAR(s.record_date)                                     AS txn_year,
    DATEPART(QUARTER, s.record_date)                        AS txn_quarter,
    MONTH(s.record_date)                                    AS txn_month,
    FORMAT(s.record_date, 'yyyy-MM')                        AS txn_month_label,

    -- 维度字段（统一去除首尾空格）
    LTRIM(RTRIM(s.product_name))        AS product_name,
    LTRIM(RTRIM(s.product_category))    AS product_category,
    LTRIM(RTRIM(s.region))              AS region,
    LTRIM(RTRIM(s.sales_rep))           AS sales_rep,
    LTRIM(RTRIM(s.customer_id))         AS customer_id,
    LTRIM(RTRIM(s.customer_segment))    AS customer_segment,
    LTRIM(RTRIM(s.channel))             AS channel,
    s.units_sold,
    s.unit_price,

    -- 财务指标
    ROUND(s.revenue, 2)                                     AS revenue,
    ROUND(s.cost, 2)                                        AS cost,
    ROUND(s.revenue - s.cost, 2)                            AS gross_profit,

    -- 毛利率（用 NULLIF 防止收入为 0 时除零报错）
    ROUND(
        ISNULL((s.revenue - s.cost) / NULLIF(s.revenue, 0), 0),
        6
    )                                                       AS profit_margin,

    -- 折扣相关
    s.discount_pct,
    ROUND(
        s.unit_price * s.units_sold * (s.discount_pct / 100.0),
        2
    )                                                       AS discount_amount,

    -- 是否盈利的标志位
    CASE
        WHEN (s.revenue - s.cost) > 0 THEN 1
        ELSE 0
    END                                                     AS is_profitable

FROM dbo.stg_sales_raw s
WHERE s.transaction_id IS NOT NULL
  AND s.record_date    IS NOT NULL
  AND s.revenue        IS NOT NULL;

-- =============================================================================
-- 记录本阶段执行完成的日志
-- =============================================================================

DECLARE @core_count INT = (SELECT COUNT(*) FROM dbo.core_sales);

UPDATE dbo.pipeline_log
SET
    status            = 'Completed',
    records_processed = @core_count,
    end_time          = SYSDATETIME(),
    message           = 'Core transformation complete — ' + CAST(@core_count AS NVARCHAR) + ' rows loaded'
WHERE run_date = @run_date AND stage = 'Transformation' AND status = 'Started';

-- =============================================================================
-- Core 层校验汇总（在 SSMS 里手动运行时可以直接看到这几个统计结果）
-- =============================================================================

SELECT
    'CORE_SUMMARY'                              AS layer,
    COUNT(*)                                    AS total_rows,
    COUNT(DISTINCT txn_year)                    AS years_loaded,
    COUNT(DISTINCT region)                      AS regions,
    COUNT(DISTINCT product_category)            AS categories,
    COUNT(DISTINCT sales_rep)                   AS sales_reps,
    CAST(SUM(revenue) AS DECIMAL(16,2))         AS total_revenue,
    CAST(SUM(gross_profit) AS DECIMAL(16,2))    AS total_gross_profit,
    CAST(AVG(profit_margin) * 100 AS DECIMAL(8,2)) AS avg_profit_margin_pct,
    SUM(CASE WHEN is_profitable = 0 THEN 1 ELSE 0 END) AS unprofitable_txns
FROM dbo.core_sales;

-- 按年份拆分的同比数据概览
SELECT
    txn_year,
    COUNT(*)                                        AS transactions,
    CAST(SUM(revenue) AS DECIMAL(16,2))             AS total_revenue,
    CAST(SUM(gross_profit) AS DECIMAL(16,2))        AS total_gross_profit,
    CAST(AVG(profit_margin) * 100 AS DECIMAL(8,2))  AS avg_margin_pct
FROM dbo.core_sales
GROUP BY txn_year
ORDER BY txn_year;
GO

-- =============================================================================
-- END OF CORE LAYER
-- =============================================================================