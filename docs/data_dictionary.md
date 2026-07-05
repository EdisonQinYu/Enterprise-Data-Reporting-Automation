# 数据字典 (Data Dictionary)

## 概览

**企业级数据报表自动化系统** 通过一套结构化的 ELT(抽取、加载、转换)流水线,
把原始销售运营数据转化为可供业务分析使用的数据集。

项目采用分层数据架构,把"原始数据接入"、"业务转换"、"报表汇总"、
"分析展示"这几个环节清晰地分开。

```
原始运营数据集
        │
        ▼
Staging 暂存层
        │
        ▼
Core 核心业务层
        │
        ▼
Reporting 报表层
        │
        ▼
分析视图 (Views)
        │
        ▼
交互式 Dashboard 与自动化报表
```

> **说明:** 本文档已按项目实际的数据库结构核对修正——原文档中部分表名/字段名
> (如 `stg_sales_transactions`、`core_sales_transactions`、`rpt_pipeline_execution_log`)
> 与实际执行的 SQL 脚本(`01_create_schema.sql` 等)不一致,现已统一改为实际使用的命名。

---

# 1. 源数据集

## 数据集信息

| 属性 | 值 |
|------------|-------|
| 数据集 | `sales_operations.csv` |
| 位置 | `data/raw/` |
| 数据类型 | 模拟生成的运营销售数据集 |
| 记录数 | 14,400 |
| 时间范围 | 2022年1月 – 2025年12月 |
| 文件格式 | CSV |
| 编码 | UTF-8 |
| 主键 | `transaction_id` |
| 刷新方式 | 按需生成(运行 `generate_dataset.py`) |

---

## 源数据列

| 列名 | 数据类型 | 可为空 | 说明 |
|---------|-----------|----------|-------------|
| transaction_id | STRING | 否 | 交易唯一标识符 |
| date | DATE | 否 | 交易日期 |
| customer_id | STRING | 否 | 客户标识符 |
| customer_segment | STRING | 否 | 客户类型:Enterprise / SMB / Consumer |
| product_name | STRING | 否 | 产品名称 |
| product_category | STRING | 否 | 产品类别 |
| sales_rep | STRING | 否 | 负责该笔交易的销售代表 |
| region | STRING | 否 | 销售区域 |
| channel | STRING | 否 | 销售渠道:Direct / Partner / Online |
| units_sold | INTEGER | 否 | 销售数量 |
| unit_price | DECIMAL | 否 | 折扣前单价 |
| revenue | DECIMAL | 否 | 最终交易收入 |
| cost | DECIMAL | 否 | 销售成本 |
| discount_pct | DECIMAL | 是 | 折扣百分比 |

---

# 2. Staging 暂存层

## 数据表

```
stg_sales_raw
```

### 作用

Staging 层用来存放数据刚导入后的原始记录,主要作用是
**在应用任何业务逻辑之前,先对源数据做校验**。

### 处理内容

- 结构(Schema)校验
- 数据类型校验
- 重复记录检测
- 空值校验
- 无效记录识别
- 分类字段(如区域、渠道)标准化

---

## 校验规则

| 校验规则 | 处理动作 |
|-----------------|--------|
| 缺失 transaction_id | 剔除该记录 |
| 缺失 record_date | 剔除该记录 |
| 收入为负数 | 剔除该记录 |
| transaction_id 重复 | 去除重复项,只保留最早导入的一条 |
| 折扣 > 100% | 强制修正为 100% |
| 折扣 < 0% | 强制修正为 0% |
| 区域字段缺失 | 替换为 "Unknown" |
| 渠道值不规范 | 统一标准化(如大小写、空格) |

---

# 3. Core 核心业务层

## 数据表

```
core_sales
```

### 作用

Core 层存放清洗、校验完成、可直接用于业务分析的交易数据。

这一层是所有下游报表和分析的**唯一可信数据源(Single Source of Truth)**。

---

## 派生业务字段

| 字段 | 计算公式 | 说明 |
|---------|----------|-------------|
| txn_year | YEAR(txn_date) | 交易所在年份 |
| txn_quarter | DATEPART(QUARTER, txn_date) | 交易所在季度 |
| txn_month | MONTH(txn_date) | 交易所在月份 |
| txn_month_label | 格式为 YYYY-MM | 用于报表展示的月份标签 |
| gross_profit | revenue − cost | 毛利 |
| profit_margin | gross_profit ÷ revenue | 毛利率 |
| discount_amount | unit_price × units_sold × (discount_pct ÷ 100) | 折扣金额 |
| is_profitable | gross_profit > 0 | 是否盈利的标志位 |

---

# 4. Reporting 报表层

Reporting 层存放为 Dashboard 展示和业务报表预先聚合好的数据集。

---

## rpt_monthly_revenue(月度收入报表)

### 粒度

每个自然月一条记录。

### 核心指标

- 总收入(Total Revenue)
- 总成本(Total Cost)
- 毛利(Gross Profit)
- 平均毛利率(Average Profit Margin)
- 交易笔数(Transaction Count)
- 销售数量(Units Sold)

---

## rpt_regional_summary(区域汇总报表)

### 粒度

每个 区域 × 年份 一条记录。

### 核心指标

- 收入
- 成本
- 毛利
- 毛利率
- 平均订单金额
- 交易笔数

---

## rpt_product_summary(产品汇总报表)

### 粒度

每个 产品 × 年份 一条记录。

### 核心指标

- 收入
- 毛利
- 销售数量
- 交易笔数

> 注:市场份额(Market Share)、产品排名(Product Ranking)目前需要在
> Dashboard 或分析层现算,`rpt_product_summary` 表本身未直接存储这两个字段。

---

## pipeline_log(流水线执行日志表)

记录每一次 pipeline 运行的执行元数据。

| 字段 | 说明 |
|----------|-------------|
| log_id | 日志记录唯一标识符 |
| run_date | 运行日期 |
| stage | 执行的阶段:Extraction / Transformation / Reporting 等 |
| status | 执行状态:Started / Completed / Failed |
| message | 说明信息 |
| records_processed | 处理的记录数 |
| start_time / end_time | 开始/结束时间 |
| duration_seconds | 执行耗时(秒) |
| error_message | 异常详情(如有) |

---

# 5. 分析视图 (Analytical Views)

分析视图为报表和 Dashboard 展示提供可复用的业务逻辑封装。

> 注:根据项目 `sql/views/` 目录实际内容,目前只有以下 **3 个** 视图,
> 原文档中提到的 `vw_product_performance` 目前并不存在,已从本文档移除。

---

## vw_revenue_trends(收入趋势视图)

### 作用

按月分析收入趋势变化。

### 指标

- 月度收入
- 环比增长(Month-over-Month Growth)
- 同比增长(Year-over-Year Growth)
- 累计总和(Running Total)
- 滚动平均值(Rolling Average)

---

## vw_regional_performance(区域业绩视图)

### 作用

分析各区域的业务表现对比。

### 指标

- 收入占比
- 毛利率
- 同比增长
- 表现最好的销售代表

---

## vw_anomaly_detection(异常检测视图)

### 作用

用统计方法识别异常交易。

### 检测方法

- Z-score(Z分数)分析
- 四分位距(IQR)分析

### 生成字段

- 收入 Z-score
- 成本 Z-score
- 折扣异常标记
- 异常严重程度等级

> **重要提示:** 这个视图对应的计算逻辑目前是否已经真正执行、
> `rpt_anomalies` 表里是否已有数据,还需要单独核实
> (详见 `sql/stored_procedures/sp_refresh_reporting.sql` 是否已被调用)。

---

# 6. 业务指标定义

| 指标 | 计算公式 | 说明 |
|----------|----------|-------------|
| 收入 (Revenue) | Σ Revenue | 折扣后的总销售收入 |
| 成本 (Cost) | Σ Cost | 总销售成本 |
| 毛利 (Gross Profit) | Revenue − Cost | 扣除成本后、未扣运营费用前的利润 |
| 毛利率 (Profit Margin) | Gross Profit ÷ Revenue | 毛利占收入的比例 |
| 平均订单金额 (Average Order Value) | Revenue ÷ Transactions | 平均每笔交易金额 |
| 收入增长率 (Revenue Growth) | (本期 − 上期) ÷ 上期 | 收入增长速度 |
| 市场份额 (Market Share) | Revenue ÷ Total Revenue | 某类别收入占总收入的比例 |

---

# 7. 数据质量标准

流水线在数据写入报表层之前,会对数据做自动校验。

| 质量检查项 | 阈值标准 |
|---------------|-----------|
| 空值比例 | 低于 1% |
| 重复记录 | 0 条 |
| 无效日期 | 0 条 |
| 负数收入 | 0 条 |
| 无效分类值 | 0 条 |
| 流水线成功率 | 高于 99% |
| Dashboard 刷新耗时 | 低于 10 秒 |

---

# 8. 数据血缘 (Data Lineage)

```
sales_operations.csv
          │
          ▼
──────────────────────────────
Staging 暂存层
stg_sales_raw
──────────────────────────────
          │
          ▼
──────────────────────────────
Core 核心层
core_sales
──────────────────────────────
          │
          ▼
──────────────────────────────
Reporting 报表层
──────────────────────────────
│ rpt_monthly_revenue
│ rpt_regional_summary
│ rpt_product_summary
│ rpt_anomalies
│ pipeline_log
──────────────────────────────
          │
          ▼
──────────────────────────────
分析视图 (Analytical Views)
──────────────────────────────
│ vw_revenue_trends
│ vw_regional_performance
│ vw_anomaly_detection
──────────────────────────────
          │
          ▼
──────────────────────────────
业务产出 (Business Outputs)
──────────────────────────────
│ Streamlit Dashboard
│ 高管 KPI 看板
│ 统计分析结果
│ 自动化 Excel 报表(如已实现)
──────────────────────────────
```

---

# 9. 数据刷新策略

项目目前采用 **全量刷新 (Full Refresh)** 的加载策略。

每次运行流水线,执行以下步骤:

1. 生成或加载源数据集
2. 校验并把原始记录导入 staging 层
3. 刷新 Core 业务层数据表
4. 重建 Reporting 报表层数据表
5. 刷新分析视图(如适用)
6. 执行统计异常检测(需确认是否已接入)
7. 生成业务报表(如适用)
8. 更新 Streamlit Dashboard

对于企业级规模的部署场景,当前的全量刷新策略未来可以替换为
基于时间戳水位线(watermark)或变更数据捕获(CDC)的增量加载方式。

---

# 10. 数据治理

## 数据所有者

项目开发者本人

## 数据分类

内部演示用数据集

## 数据敏感度

低。

数据集不包含任何真实的个人身份信息(PII)。
所有客户、销售代表、交易标识符均为模拟生成,仅用于教学和作品展示目的。

## 数据保留策略

流水线的输出数据可随时重新生成。
历史执行日志可保留用于监控和审计目的。

---

# 11. 技术栈

| 组件 | 技术 |
|------------|------------|
| 编程语言 | Python 3.13 |
| 数据库 | Microsoft SQL Server 2022(运行于 Docker 容器,开发/生产环境一致) |
| 数据处理 | Pandas |
| 统计分析 | NumPy, SciPy |
| Dashboard | Streamlit |
| 可视化 | Plotly |
| 数据库连接 | pyodbc |
| 流程编排 | Python Pipeline Controller (`run_pipeline.py`) |
| 运行平台 | macOS / Windows |