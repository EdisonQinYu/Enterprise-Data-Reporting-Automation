-- =============================================================================
-- 02_staging_layer.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : 对 CSV 批量导入后的 staging 表做校验和清洗。
--          包括去重、空值处理、分类字段标准化。
--          这一层不做任何业务计算，只是让数据变得"干净"，原样镜像源数据。
--
-- ⚠️ 当前状态：这个文件里的逻辑已经完整搬到了
--    sql/stored_procedures/sp_refresh_reporting.sql 存储过程里，
--    run_pipeline.py 的自动化流程现在通过 EXEC dbo.sp_refresh_reporting
--    一次性调用 staging + core + reporting 三层逻辑，不再单独执行这个文件。
--
--    保留这个文件的作用：方便你在 SSMS / Azure Data Studio 里手动单独调试
--    "只看 staging 层清洗结果"，或者作为理解每一层具体做了什么的参考文档。
--    如果以后要修改清洗逻辑，记得同时改这里【和】sp_refresh_reporting.sql
--    里对应的部分，避免两边不一致。
-- =============================================================================

USE [bi_reporting_db];
GO

-- =============================================================================
-- 校验报告 —— 清洗之前，先把当前 staging 表里的问题记录写入日志表
-- =============================================================================

DECLARE @run_date DATE = CAST(GETDATE() AS DATE);

INSERT INTO dbo.pipeline_log (run_date, stage, status, message)
VALUES (@run_date, 'Staging', 'Started', 'Staging validation and clean initiated');

-- 校验结果汇总(在 SSMS 里手动运行时，这几个查询结果会直接显示出来，
-- 方便肉眼确认这批数据到底有多少条记录有问题)
SELECT
    'NULL_TRANSACTION_ID'   AS check_name,
    COUNT(*)                AS affected_rows
FROM dbo.stg_sales_raw
WHERE transaction_id IS NULL OR LTRIM(RTRIM(transaction_id)) = ''

UNION ALL SELECT 'NULL_RECORD_DATE',    COUNT(*) FROM dbo.stg_sales_raw WHERE record_date IS NULL
UNION ALL SELECT 'NULL_REVENUE',        COUNT(*) FROM dbo.stg_sales_raw WHERE revenue IS NULL
UNION ALL SELECT 'NEGATIVE_REVENUE',    COUNT(*) FROM dbo.stg_sales_raw WHERE revenue < 0
UNION ALL SELECT 'NEGATIVE_COST',       COUNT(*) FROM dbo.stg_sales_raw WHERE cost < 0
UNION ALL SELECT 'INVALID_DISCOUNT',    COUNT(*) FROM dbo.stg_sales_raw WHERE discount_pct < 0 OR discount_pct > 100
UNION ALL SELECT 'ZERO_UNITS',          COUNT(*) FROM dbo.stg_sales_raw WHERE units_sold <= 0
UNION ALL SELECT 'DUPLICATE_TXN_IDS',   COUNT(*) - COUNT(DISTINCT transaction_id) FROM dbo.stg_sales_raw;

-- =============================================================================
-- 去重 —— 同一个 transaction_id 只保留最早导入的那一条
-- =============================================================================

WITH cte_dupes AS (
    SELECT
        transaction_id,
        -- 按导入时间排序，rn=1 的是最早那条，其余(rn>1)都是重复项，会被删掉
        ROW_NUMBER() OVER (
            PARTITION BY transaction_id
            ORDER BY loaded_at ASC
        ) AS rn
    FROM dbo.stg_sales_raw
)
DELETE FROM dbo.stg_sales_raw
WHERE transaction_id IN (
    SELECT transaction_id FROM cte_dupes WHERE rn > 1
);

-- =============================================================================
-- 剔除关键字段缺失/无效的记录（这些记录没法修复，直接删掉）
-- =============================================================================

DELETE FROM dbo.stg_sales_raw
WHERE transaction_id IS NULL
   OR LTRIM(RTRIM(transaction_id)) = ''
   OR record_date IS NULL
   OR revenue IS NULL
   OR revenue < 0;

-- =============================================================================
-- 自动修正非关键问题（这些不需要删记录，直接修正数值即可）
-- =============================================================================

-- 折扣百分比强制修正到合法的 0～100 区间
UPDATE dbo.stg_sales_raw
SET discount_pct = CASE
    WHEN discount_pct < 0   THEN 0
    WHEN discount_pct > 100 THEN 100
    ELSE discount_pct
END;

-- 销售数量为空或 ≤0 时，默认修正为 1
UPDATE dbo.stg_sales_raw
SET units_sold = 1
WHERE units_sold IS NULL OR units_sold <= 0;

-- 成本为空时，默认修正为 0
UPDATE dbo.stg_sales_raw
SET cost = 0
WHERE cost IS NULL;

-- =============================================================================
-- 分类字段标准化（统一大小写格式，避免因为大小写不同被误判成不同类别）
-- =============================================================================

UPDATE dbo.stg_sales_raw
SET region = CASE LOWER(LTRIM(RTRIM(region)))
    WHEN 'north'         THEN 'North'
    WHEN 'south'         THEN 'South'
    WHEN 'east'          THEN 'East'
    WHEN 'west'          THEN 'West'
    WHEN 'international' THEN 'International'
    ELSE LTRIM(RTRIM(region))
END;

UPDATE dbo.stg_sales_raw
SET channel = CASE LOWER(LTRIM(RTRIM(channel)))
    WHEN 'direct'  THEN 'Direct'
    WHEN 'partner' THEN 'Partner'
    WHEN 'online'  THEN 'Online'
    ELSE LTRIM(RTRIM(channel))
END;

UPDATE dbo.stg_sales_raw
SET customer_segment = CASE LOWER(LTRIM(RTRIM(customer_segment)))
    WHEN 'enterprise' THEN 'Enterprise'
    WHEN 'smb'        THEN 'SMB'
    WHEN 'consumer'   THEN 'Consumer'
    ELSE LTRIM(RTRIM(customer_segment))
END;

-- =============================================================================
-- Staging 层汇总 —— 清洗完成后的最终行数统计
-- =============================================================================

DECLARE @staging_count INT = (SELECT COUNT(*) FROM dbo.stg_sales_raw);

UPDATE dbo.pipeline_log
SET
    status            = 'Completed',
    records_processed = @staging_count,
    end_time          = SYSDATETIME(),
    message           = 'Staging clean complete — ' + CAST(@staging_count AS NVARCHAR) + ' rows validated'
WHERE run_date = @run_date AND stage = 'Staging' AND status = 'Started';

SELECT
    'STAGING_SUMMARY'                       AS layer,
    COUNT(*)                                AS total_rows,
    MIN(record_date)                        AS earliest_date,
    MAX(record_date)                        AS latest_date,
    CAST(SUM(revenue) AS DECIMAL(16,2))     AS total_revenue,
    CAST(AVG(revenue) AS DECIMAL(14,2))     AS avg_revenue,
    COUNT(DISTINCT region)                  AS region_count,
    COUNT(DISTINCT product_name)            AS product_count
FROM dbo.stg_sales_raw;
GO

-- =============================================================================
-- END OF STAGING LAYER
-- =============================================================================