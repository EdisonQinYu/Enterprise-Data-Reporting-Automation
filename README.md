# 📊 企业级数据报表自动化系统（Enterprise Data Reporting Automation）

> 一个基于 **Python、Docker SQL Server、T-SQL、Streamlit 和 Plotly** 构建的端到端自动化商业数据分析项目。

本项目模拟了企业如何通过自动化 ETL（Extract、Transform、Load）流程，将原始业务数据转换为交互式商业仪表板（Dashboard），实现完整的数据分析与报表自动化。

整个项目基于 **macOS** 独立设计与实现，展示了数据工程、SQL 开发、统计分析以及数据可视化等综合能力。

---

# 🚀 项目亮点

- 📈 自动生成包含 **10,800 条销售交易记录**（2022–2025）的模拟业务数据集
- 🐳 使用 **Docker** 搭建 **Microsoft SQL Server** 数据库环境
- 🔄 开发自动化 **Python ETL 数据处理流程**，实现数据清洗、汇总及报表生成
- 📊 使用 **Streamlit Dashboard** 替代传统 Power BI，实现交互式数据可视化
- 📉 基于 **Z-Score** 方法实现统计异常值检测（Anomaly Detection）
- 📅 支持按年份动态筛选数据并实时更新 KPI 指标
- 📦 项目可在 macOS 本地环境中完整复现（Python 虚拟环境 + Docker）

---

# 🏗 系统架构

```text
模拟销售数据集
        │
        ▼
Python 数据生成器
(generate_dataset.py)
        │
        ▼
Docker SQL Server
(bi_reporting_db)
        │
        ▼
Python ETL 数据处理流程
(pyodbc + pandas)
        │
        ▼
报表数据表（rpt_*）
        │
        ▼
Streamlit 交互式仪表板
```

---

# 🛠 技术栈

| 技术 | 用途 |
|------|------|
| Python 3.13 | 数据处理与自动化 |
| Docker Desktop | SQL Server 容器部署 |
| SQL Server 2022 | 数据仓库 |
| T-SQL | 数据抽取与汇总 |
| pandas | 数据清洗与转换 |
| NumPy | 数值计算 |
| SciPy | 统计分析 |
| pyodbc | SQL Server 数据连接 |
| Streamlit | Web 可视化仪表板 |
| Plotly | 交互式图表 |
| OpenPyXL | Excel 报表生成 |
| Git & GitHub | 版本控制 |

---

# 📂 项目结构

```text
Enterprise Data Report/

│
├── config/
│
├── data/
│   ├── raw/
│   │     sales_operations.csv
│   └── processed/
│
├── sql/
│   ├── views/
│   ├── stored_procedures/
│   └── transformations/
│
├── dashboard.py
├── generate_dataset.py
├── run_pipeline.py
│
├── requirements.txt
└── README.md
```

---

# 📦 数据集说明

项目首先生成一份模拟企业销售数据集。

## 数据集特征

| 项目 | 内容 |
|------|------|
| 文件 | `data/raw/sales_operations.csv` |
| 数据量 | 14,400 条 |
| 时间范围 | 2022–2025 |
| 销售区域 | North、South、East、West、International |
| 产品类别 | Hardware、Software、Electronics、Services |
| 客户类型 | Enterprise、SMB、Consumer |
| 销售渠道 | Direct、Partner、Online |

每条交易记录包含：

- Transaction ID（交易编号）
- Date（日期）
- product Name（产品名称）
- Product Category（产品大类）
- Region（销售区域）
- Sales Rep（负责销售代表）
- Customer ID（客户编号）
- Customer Segment（客户类型）
- Channel（销售渠道）
- Units Sold（销售数量）
- Unit Price（商品单价）
- Revenue（销售收入）
- Cost（销售成本）
- Discount（折扣率）


为了展示异常检测功能，项目额外注入约 **2% 的异常交易数据**。

---

# ⚙ 数据处理流程（Pipeline）

整个自动化流程分为四个阶段。

## 第一阶段：生成模拟数据

```bash
python generate_dataset.py
```

输出：

```text
data/raw/sales_operations.csv
```

---

## 第二阶段：导入 SQL Server

将原始销售数据导入 Docker 容器中的 SQL Server 数据库。

数据库：

```text
bi_reporting_db
```

---

## 第三阶段：自动化 ETL

```bash
python run_pipeline.py
```

该流程完成：

- 数据验证（Validation）
- 缺失值检测
- 月度销售汇总
- 区域销售汇总
- 产品销售汇总
- 统计异常值检测
- 报表数据生成

生成以下报表数据表：

```text
rpt_monthly_revenue

rpt_regional_summary

rpt_product_summary

rpt_anomalies
```

---

## 第四阶段：启动交互式 Dashboard

```bash
streamlit run dashboard.py
```

Dashboard 会自动读取 SQL Server 中最新的数据并进行可视化展示。

---

# 📊 Dashboard 功能

Streamlit Dashboard 包含：

## 📈 企业 KPI

- 总销售额（Total Revenue）
- 毛利润（Gross Profit）
- 利润率（Profit Margin）
- 异常交易数量（Detected Anomalies）

---

## 📉 销售趋势分析

- 月销售趋势
- 收入增长趋势

---

## 🌍 区域销售分析

按地区展示销售收入，并支持交互式比较。

---

## 🛒 产品销售分析

按销售收入展示 Top 10 产品排行。

---

## 🚨 异常监控

使用 Z-Score 方法自动识别异常交易。

---

## 🎛 动态筛选

用户可按年份查看不同时间的数据。

支持年份：

```text
2022

2023

2024

2025
```

---

# 🐳 macOS 运行说明

## 1️⃣ 克隆项目

```bash
git clone https://github.com/EdisonQinYu/Enterprise Data Reporting Automation.git

cd Enterprise Data Reporting Automation
```

---

## 2️⃣ 创建 Python 虚拟环境

```bash
python3 -m venv .venv
```

---

## 3️⃣ 激活虚拟环境

```bash
source .venv/bin/activate
```

---

## 4️⃣ 安装依赖

```bash
pip install --upgrade pip

pip install -r requirements.txt
```

---

## 5️⃣ 启动 Docker

打开 Docker Desktop。

启动 SQL Server 容器：

```bash
docker start bi-sqlserver
```

验证：

```bash
docker ps
```

---

## 6️⃣ 生成模拟数据

```bash
python generate_dataset.py
```

---

## 7️⃣ 执行 ETL 流程

```bash
python run_pipeline.py
```

---

## 8️⃣ 启动 Dashboard

```bash
streamlit run dashboard.py
```

浏览器访问：

```text
http://localhost:8501
```

---

# 📈 Dashboard 展示内容

Dashboard 提供企业管理层常用的数据分析指标，包括：

- 💰 销售收入 KPI
- 📊 毛利润 KPI
- 📈 利润率 KPI
- 📉 收入趋势分析
- 🌍 区域销售表现
- 🛒 产品销售排行
- 🚨 异常交易检测
- 🎛 交互式数据筛选

> （可在此处插入 Dashboard 截图）

---

# 📚 使用的统计分析方法

本项目涉及以下统计分析方法：

- 描述性统计（Descriptive Statistics）
- 销售收入汇总分析
- 利润率分析
- Z-Score 异常检测
- 时间序列汇总
- 企业 KPI 指标监控

---

# 💡 后续改进方向

计划增加以下功能：

- 用户登录认证
- Docker Compose 一键部署
- 云数据库支持
- REST API 接口
- 定时自动执行 ETL
- AI 自动生成经营分析报告
- 基于大语言模型（LLM）的自然语言数据查询

---

# 👨‍💻 作者

**Thomas Qin**

独立完成的数据分析项目

---

# 📄 项目说明

本项目仅用于学习、研究及个人作品集展示。

项目灵感来源于企业级 BI 自动化报表流程，并在此基础上独立实现了基于 **Docker + SQL Server + Streamlit** 的完整自动化数据分析系统。