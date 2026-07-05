-- =============================================================================
-- sp_refresh_reporting.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : 把 02/03/04 三个转换脚本(Staging清洗 → Core转换 → Reporting汇总)
--          合并封装成一个存储过程,供 run_pipeline.py 用一条 EXEC 语句调用,
--          避免 Python 端重复维护同一份 SQL 逻辑。
--
-- 修改说明(相对于原始版本):
--   1. 删除了 usp_DailyDataExtraction —— 该存储过程依赖一个项目里从未
--      创建过的视图 dbo.vw_operational_source,执行时必定报错,且写入的
--      dbo.staging_operational_data 表和本项目的销售数据业务完全无关,
--      判断是从其他通用模板项目里直接搬运过来的,予以删除。
--   2. 删除了末尾的 SQL Server Agent Job 调度脚本 —— 本项目采用手动/
--      按需触发(见 config.yaml 中 schedule: manual),不依赖 SQL Server
--      Agent 做定时任务,这部分内容不适用,予以删除。
--   3. 原来的 usp_TransformationLayer 改名为 sp_refresh_reporting,
--      作为本文件唯一保留、且真正会被调用的存储过程。
-- =============================================================================

USE [bi_reporting_db];
GO

CREATE OR ALTER PROCEDURE dbo.sp_refresh_reporting
    @run_date DATE = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @run_date = ISNULL(@run_date, CAST(GETDATE() AS DATE));

    BEGIN TRY

        -- ── 第一步:Staging 层清洗 ──────────────────────────────────────

        INSERT INTO dbo.pipeline_log (run_date, stage, status, message)
        VALUES (@run_date, 'Staging', 'Started', 'Staging validation initiated');

        -- 去重:同一个 transaction_id 只保留最早导入的一条
        WITH cte_dupes AS (
            SELECT transaction_id,
                   ROW_NUMBER() OVER (PARTITION BY transaction_id ORDER BY loaded_at) AS rn
            FROM dbo.stg_sales_raw
        )
        DELETE FROM dbo.stg_sales_raw
        WHERE transaction_id IN (SELECT transaction_id FROM cte_dupes WHERE rn > 1);

        -- 剔除关键字段缺失或收入为负的无效记录
        DELETE FROM dbo.stg_sales_raw
        WHERE transaction_id IS NULL OR record_date IS NULL OR revenue < 0;

        -- 折扣百分比强制修正到 0~100 的合法区间
        UPDATE dbo.stg_sales_raw
        SET discount_pct = CASE
            WHEN discount_pct < 0   THEN 0
            WHEN discount_pct > 100 THEN 100
            ELSE discount_pct END;

        UPDATE dbo.pipeline_log
        SET status = 'Completed', end_time = SYSDATETIME(),
            records_processed = (SELECT COUNT(*) FROM dbo.stg_sales_raw)
        WHERE run_date = @run_date AND stage = 'Staging' AND status = 'Started';

        -- ── 第二步:Core 层转换 ────────────────────────────────────────

        INSERT INTO dbo.pipeline_log (run_date, stage, status, message)
        VALUES (@run_date, 'Transformation', 'Started', 'Core layer transformation initiated');

        -- 全量刷新:先清空再重新计算,保证每次结果都是基于最新 staging 数据算出来的
        TRUNCATE TABLE dbo.core_sales;

        INSERT INTO dbo.core_sales (
            transaction_id, txn_date, txn_year, txn_quarter, txn_month,
            txn_month_label, product_name, product_category, region, sales_rep,
            customer_id, customer_segment, channel, units_sold, unit_price,
            revenue, cost, gross_profit, profit_margin, discount_pct,
            discount_amount, is_profitable
        )
        SELECT
            s.transaction_id,
            s.record_date,
            YEAR(s.record_date),
            DATEPART(QUARTER, s.record_date),
            MONTH(s.record_date),
            FORMAT(s.record_date, 'yyyy-MM'),
            LTRIM(RTRIM(s.product_name)),
            LTRIM(RTRIM(s.product_category)),
            LTRIM(RTRIM(s.region)),
            LTRIM(RTRIM(s.sales_rep)),
            LTRIM(RTRIM(s.customer_id)),
            LTRIM(RTRIM(s.customer_segment)),
            LTRIM(RTRIM(s.channel)),
            s.units_sold,
            s.unit_price,
            ROUND(s.revenue, 2),
            ROUND(s.cost, 2),
            ROUND(s.revenue - s.cost, 2),
            ROUND(ISNULL((s.revenue - s.cost) / NULLIF(s.revenue, 0), 0), 6),
            s.discount_pct,
            ROUND(s.unit_price * s.units_sold * (s.discount_pct / 100.0), 2),
            CASE WHEN (s.revenue - s.cost) > 0 THEN 1 ELSE 0 END
        FROM dbo.stg_sales_raw s
        WHERE s.transaction_id IS NOT NULL
          AND s.record_date    IS NOT NULL
          AND s.revenue        IS NOT NULL;

        UPDATE dbo.pipeline_log
        SET status = 'Completed', end_time = SYSDATETIME(),
            records_processed = (SELECT COUNT(*) FROM dbo.core_sales)
        WHERE run_date = @run_date AND stage = 'Transformation' AND status = 'Started';

        -- ── 第三步:Reporting 层汇总 ───────────────────────────────────

        INSERT INTO dbo.pipeline_log (run_date, stage, status, message)
        VALUES (@run_date, 'Reporting', 'Started', 'Reporting aggregation initiated');

        TRUNCATE TABLE dbo.rpt_monthly_revenue;
        INSERT INTO dbo.rpt_monthly_revenue (month_label, txn_year, txn_month,
            total_revenue, total_cost, total_gross_profit, avg_profit_margin,
            transaction_count, units_sold)
        SELECT txn_month_label, txn_year, txn_month,
            ROUND(SUM(revenue),2), ROUND(SUM(cost),2), ROUND(SUM(gross_profit),2),
            ROUND(AVG(profit_margin),6), COUNT(*), SUM(units_sold)
        FROM dbo.core_sales GROUP BY txn_month_label, txn_year, txn_month;

        TRUNCATE TABLE dbo.rpt_regional_summary;
        INSERT INTO dbo.rpt_regional_summary (region, txn_year,
            total_revenue, total_cost, total_gross_profit, avg_profit_margin, transaction_count)
        SELECT region, txn_year,
            ROUND(SUM(revenue),2), ROUND(SUM(cost),2), ROUND(SUM(gross_profit),2),
            ROUND(AVG(profit_margin),6), COUNT(*)
        FROM dbo.core_sales GROUP BY region, txn_year;

        TRUNCATE TABLE dbo.rpt_product_summary;
        INSERT INTO dbo.rpt_product_summary (product_category, product_name, txn_year,
            total_revenue, total_gross_profit, avg_profit_margin, units_sold, transaction_count)
        SELECT product_category, product_name, txn_year,
            ROUND(SUM(revenue),2), ROUND(SUM(gross_profit),2),
            ROUND(AVG(profit_margin),6), SUM(units_sold), COUNT(*)
        FROM dbo.core_sales GROUP BY product_category, product_name, txn_year;

        UPDATE dbo.pipeline_log
        SET status = 'Completed', end_time = SYSDATETIME(),
            records_processed = (SELECT COUNT(*) FROM dbo.rpt_monthly_revenue)
        WHERE run_date = @run_date AND stage = 'Reporting' AND status = 'Started';

        PRINT 'sp_refresh_reporting completed for ' + CAST(@run_date AS VARCHAR);

        -- 注意:这里没有对 rpt_anomalies 做任何写入操作。
        -- 真正"计算 Z-score、判定异常交易、把结果插入 rpt_anomalies"的逻辑
        -- 目前项目里尚未实现(不属于本次清理范围),所以 rpt_anomalies
        -- 表和依赖它的 vw_anomaly_detection 视图,目前会一直显示 0 条异常。

    END TRY
    BEGIN CATCH

        UPDATE dbo.pipeline_log
        SET status = 'Failed', end_time = SYSDATETIME(), error_message = ERROR_MESSAGE()
        WHERE run_date = @run_date AND status = 'Started';

        THROW;

    END CATCH;

END;
GO

PRINT 'Stored procedure created: sp_refresh_reporting';
GO
-- =============================================================================
-- END OF STORED PROCEDURE
-- =============================================================================