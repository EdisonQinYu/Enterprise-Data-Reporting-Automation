-- =============================================================================
-- 01_create_schema.sql
-- 企业级数据报表自动化系统
-- 平台   : Docker 容器中的 MS SQL Server 2022 (T-SQL)
-- 用途   : 创建所有数据库对象 —— 数据表、索引、审计日志表
-- 执行方式: 由 run_pipeline.py 的 Stage 1 自动执行(不需要手动在 SSMS 里跑)
--
-- 修改说明(相对于原始版本):
--   1. 删除了 dbo.staging_operational_data 表 —— 这张表原本是给已被删除的
--      usp_DailyDataExtraction 存储过程使用的通用暂存表，和本项目的销售
--      数据业务无关，现已清理。
--   2. 删除了 dbo.reporting_summary 表 —— 注释写着由 pipeline_runner.py
--      使用，但项目里并没有这个文件，dashboard.py 也从未查询过这张表，
--      属于未使用的孤儿表，现已清理（对应的索引 IX_reporting_summary_date
--      也一并删除）。
-- =============================================================================

USE [bi_reporting_db];
GO

-- =============================================================================
-- 先删除已存在的同名对象，保证这份脚本可以安全地重复执行
-- =============================================================================

IF OBJECT_ID('dbo.rpt_anomalies',            'U') IS NOT NULL DROP TABLE dbo.rpt_anomalies;
IF OBJECT_ID('dbo.rpt_product_summary',      'U') IS NOT NULL DROP TABLE dbo.rpt_product_summary;
IF OBJECT_ID('dbo.rpt_regional_summary',     'U') IS NOT NULL DROP TABLE dbo.rpt_regional_summary;
IF OBJECT_ID('dbo.rpt_monthly_revenue',      'U') IS NOT NULL DROP TABLE dbo.rpt_monthly_revenue;
IF OBJECT_ID('dbo.core_sales',               'U') IS NOT NULL DROP TABLE dbo.core_sales;
IF OBJECT_ID('dbo.stg_sales_raw',            'U') IS NOT NULL DROP TABLE dbo.stg_sales_raw;
IF OBJECT_ID('dbo.pipeline_log',             'U') IS NOT NULL DROP TABLE dbo.pipeline_log;
GO

-- =============================================================================
-- 流水线审计/日志表
-- 记录每一次 pipeline 各阶段的执行情况，方便监控和事后排查
-- =============================================================================

CREATE TABLE dbo.pipeline_log (
    log_id              INT             IDENTITY(1,1)   NOT NULL,
    run_date            DATE            NOT NULL,
    stage               NVARCHAR(50)    NOT NULL,   -- 'Staging' | 'Transformation' | 'Reporting'
    status              NVARCHAR(20)    NOT NULL,   -- 'Started' | 'Completed' | 'Failed'
    message             NVARCHAR(500)   NULL,
    records_processed   INT             NULL,
    start_time          DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    end_time            DATETIME2       NULL,
    -- 计算列：自动算出耗时秒数，不需要手动维护
    duration_seconds    AS              DATEDIFF(SECOND, start_time, ISNULL(end_time, SYSDATETIME())),
    error_message       NVARCHAR(MAX)   NULL,
    CONSTRAINT PK_pipeline_log PRIMARY KEY CLUSTERED (log_id)
);
GO

-- =============================================================================
-- Staging 暂存层
-- 尽量原样保留原始数据结构，不做任何业务加工，只是把 CSV 数据落到数据库里
-- =============================================================================

CREATE TABLE dbo.stg_sales_raw (
    transaction_id      NVARCHAR(20)    NOT NULL,
    record_date         DATE            NOT NULL,
    product_name        NVARCHAR(100)   NOT NULL,
    product_category    NVARCHAR(50)    NOT NULL,
    region              NVARCHAR(50)    NOT NULL,
    sales_rep           NVARCHAR(100)   NOT NULL,
    customer_id         NVARCHAR(20)    NOT NULL,
    customer_segment    NVARCHAR(30)    NOT NULL,
    channel             NVARCHAR(30)    NOT NULL,
    units_sold          INT             NOT NULL DEFAULT 0,
    unit_price          DECIMAL(12,2)   NOT NULL DEFAULT 0,
    revenue             DECIMAL(14,2)   NOT NULL DEFAULT 0,
    cost                DECIMAL(14,2)   NOT NULL DEFAULT 0,
    discount_pct        DECIMAL(6,2)    NOT NULL DEFAULT 0,
    source_system       NVARCHAR(50)    NULL     DEFAULT 'CSV_LOAD',
    loaded_at           DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT PK_stg_sales_raw PRIMARY KEY NONCLUSTERED (transaction_id)
);
GO

-- =============================================================================
-- Core 核心业务层
-- 带有明确的数据类型、经过校验，并且附带所有派生业务指标
-- =============================================================================

CREATE TABLE dbo.core_sales (
    transaction_id      NVARCHAR(20)    NOT NULL,
    txn_date            DATE            NOT NULL,
    txn_year            SMALLINT        NOT NULL,
    txn_quarter         TINYINT         NOT NULL,
    txn_month           TINYINT         NOT NULL,
    txn_month_label     NVARCHAR(7)     NOT NULL,   -- 格式 YYYY-MM
    product_name        NVARCHAR(100)   NOT NULL,
    product_category    NVARCHAR(50)    NOT NULL,
    region              NVARCHAR(50)    NOT NULL,
    sales_rep           NVARCHAR(100)   NOT NULL,
    customer_id         NVARCHAR(20)    NOT NULL,
    customer_segment    NVARCHAR(30)    NOT NULL,
    channel             NVARCHAR(30)    NOT NULL,
    units_sold          INT             NOT NULL,
    unit_price          DECIMAL(12,2)   NOT NULL,
    revenue             DECIMAL(14,2)   NOT NULL,
    cost                DECIMAL(14,2)   NOT NULL,
    gross_profit        DECIMAL(14,2)   NOT NULL,   -- revenue - cost
    profit_margin       DECIMAL(8,6)    NOT NULL,   -- 比率：gross_profit / revenue
    discount_pct        DECIMAL(6,2)    NOT NULL,
    discount_amount     DECIMAL(14,2)   NOT NULL,
    is_profitable       BIT             NOT NULL DEFAULT 1,
    transformed_at      DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT PK_core_sales PRIMARY KEY CLUSTERED (transaction_id)
);
GO

-- =============================================================================
-- Reporting 报表层 —— 预先聚合好，直接供 Streamlit Dashboard 查询展示
-- =============================================================================

CREATE TABLE dbo.rpt_monthly_revenue (
    month_label         NVARCHAR(7)     NOT NULL,   -- 格式 YYYY-MM
    txn_year            SMALLINT        NOT NULL,
    txn_month           TINYINT         NOT NULL,
    total_revenue       DECIMAL(16,2)   NOT NULL DEFAULT 0,
    total_cost          DECIMAL(16,2)   NOT NULL DEFAULT 0,
    total_gross_profit  DECIMAL(16,2)   NOT NULL DEFAULT 0,
    avg_profit_margin   DECIMAL(8,6)    NOT NULL DEFAULT 0,
    transaction_count   INT             NOT NULL DEFAULT 0,
    units_sold          INT             NOT NULL DEFAULT 0,
    refreshed_at        DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT PK_rpt_monthly_revenue PRIMARY KEY CLUSTERED (month_label)
);

CREATE TABLE dbo.rpt_regional_summary (
    region              NVARCHAR(50)    NOT NULL,
    txn_year            SMALLINT        NOT NULL,
    total_revenue       DECIMAL(16,2)   NOT NULL DEFAULT 0,
    total_cost          DECIMAL(16,2)   NOT NULL DEFAULT 0,
    total_gross_profit  DECIMAL(16,2)   NOT NULL DEFAULT 0,
    avg_profit_margin   DECIMAL(8,6)    NOT NULL DEFAULT 0,
    transaction_count   INT             NOT NULL DEFAULT 0,
    refreshed_at        DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT PK_rpt_regional_summary PRIMARY KEY CLUSTERED (region, txn_year)
);

CREATE TABLE dbo.rpt_product_summary (
    product_category    NVARCHAR(50)    NOT NULL,
    product_name        NVARCHAR(100)   NOT NULL,
    txn_year            SMALLINT        NOT NULL,
    total_revenue       DECIMAL(16,2)   NOT NULL DEFAULT 0,
    total_gross_profit  DECIMAL(16,2)   NOT NULL DEFAULT 0,
    avg_profit_margin   DECIMAL(8,6)    NOT NULL DEFAULT 0,
    units_sold          INT             NOT NULL DEFAULT 0,
    transaction_count   INT             NOT NULL DEFAULT 0,
    refreshed_at        DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT PK_rpt_product_summary PRIMARY KEY CLUSTERED (product_name, txn_year)
);

-- 异常交易表：结构已经建好，但目前项目里没有任何代码往这张表写入数据
-- (计算 Z-score 并判定异常的逻辑尚未实现)，dashboard.py 查询出来会一直是空表。
CREATE TABLE dbo.rpt_anomalies (
    anomaly_id          INT             IDENTITY(1,1)   NOT NULL,
    transaction_id      NVARCHAR(20)    NOT NULL,
    txn_date            DATE            NOT NULL,
    product_name        NVARCHAR(100)   NOT NULL,
    region              NVARCHAR(50)    NOT NULL,
    revenue             DECIMAL(14,2)   NOT NULL,
    cost                DECIMAL(14,2)   NOT NULL,
    revenue_zscore      DECIMAL(8,4)    NULL,
    cost_zscore         DECIMAL(8,4)    NULL,
    anomaly_type        NVARCHAR(30)    NULL,   -- 'HIGH_REVENUE' | 'LOW_REVENUE' | 'HIGH_COST' | 'DISCOUNT_OUTLIER'
    detected_at         DATETIME2       NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT PK_rpt_anomalies PRIMARY KEY CLUSTERED (anomaly_id)
);
GO

-- =============================================================================
-- 索引 —— 提升 Dashboard 查询性能
-- =============================================================================

CREATE NONCLUSTERED INDEX IX_core_sales_date
    ON dbo.core_sales (txn_date)
    INCLUDE (revenue, gross_profit, product_category, region);

CREATE NONCLUSTERED INDEX IX_core_sales_year_month
    ON dbo.core_sales (txn_year, txn_month)
    INCLUDE (revenue, gross_profit, transaction_id);

CREATE NONCLUSTERED INDEX IX_core_sales_region
    ON dbo.core_sales (region)
    INCLUDE (txn_year, revenue, gross_profit);

CREATE NONCLUSTERED INDEX IX_core_sales_category
    ON dbo.core_sales (product_category)
    INCLUDE (txn_year, revenue, units_sold);

CREATE NONCLUSTERED INDEX IX_core_sales_channel
    ON dbo.core_sales (channel)
    INCLUDE (revenue, customer_segment);

CREATE NONCLUSTERED INDEX IX_core_sales_rep
    ON dbo.core_sales (sales_rep)
    INCLUDE (region, txn_year, revenue);
GO

PRINT 'Schema creation complete — bi_reporting_db objects created successfully.';
GO
-- =============================================================================
-- END OF SCHEMA
-- =============================================================================