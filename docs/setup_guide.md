# 环境搭建指南 (Setup Guide)

## 概览

本指南提供从全新环境开始,搭建并运行 **企业级数据报表自动化系统** 的完整步骤。

完成搭建后,你将能够:

- 生成模拟的企业销售数据集
- 执行完整的 ETL 流水线
- 刷新报表数据库
- 进行统计异常检测(需确认相关视图/存储过程是否已接入)
- 启动 Streamlit Dashboard
- 生成自动化管理报表(如已实现)

---

# 系统环境要求

| 组件 | 版本 |
|------------|---------|
| 操作系统 | macOS / Windows |
| Python | 3.13 或以上 |
| pip | 最新版 |
| Git | 最新版 |
| Docker Desktop | 最新版 |
| SQL Server | 2022(运行于 Docker 容器内) |
| Streamlit | 最新版 |

> **说明:** 本项目全程使用 **Docker 容器里的 SQL Server** 作为数据库,
> 开发和生产环境一致,没有 SQLite 作为备选方案。

---

# 项目目录结构

```
enterprise-data-reporting/

├── config/
├── data/
│   ├── raw/
│   └── processed/
├── docs/
├── logs/
├── outputs/
├── sql/
│   ├── transformations/
│   ├── views/
│   └── stored_procedures/
├── dashboard.py
├── generate_dataset.py
├── run_pipeline.py
├── test_connection.py
└── requirements.txt
```

> **说明:** 本项目的 SQL Server 容器是通过手动 `docker run` 创建的,不是用
> `docker-compose`。如果是你自己创建的容器,建议记录一下当时用的完整
> `docker run` 命令,以后需要重建容器时能直接复用。

---

# 第一步 —— 克隆仓库

```bash
git clone https://github.com/EdisonQinYu/enterprise data reporting automation.git

cd enterprise-data-reporting
```

---

# 第二步 —— 创建虚拟环境

### macOS

```bash
python3 -m venv .venv

source .venv/bin/activate
```

### Windows

```bash
python -m venv .venv

.venv\Scripts\activate
```

---

# 第三步 —— 安装项目依赖

```bash
pip install -r requirements.txt
```

验证安装是否成功:

```bash
python -c "import pandas, numpy, streamlit, plotly, sqlalchemy, pyodbc; print('Environment Ready')"
```

预期输出:

```
Environment Ready
```

---

# 第四步 —— 启动 Docker 里的 SQL Server 容器

在跑任何 pipeline 阶段之前,必须先确保 SQL Server 容器处于运行状态。

### 检查容器是否已经存在

```bash
docker ps -a
```

在列表里找你的 SQL Server 容器(会显示你创建时用的名字/ID)。

### 如果容器已存在 —— 直接启动

```bash
docker start <容器名或ID>
```

### 如果容器不存在 —— 新建一个

```bash
docker run -e "ACCEPT_EULA=Y" -e "SA_PASSWORD=<你的密码>" \
  -p 1433:1433 --name <容器名> \
  -d mcr.microsoft.com/mssql/server:2022-latest
```

把 `<容器名>` 和 `<你的密码>` 替换成实际值,密码要和 `config/config.yaml`
里的配置保持一致。

### 确认容器正在运行

```bash
docker ps
```

应该能看到容器状态显示为 `Up`。

---

# 第五步 —— 运行完整流水线(建库、建表、导入数据、分层转换一步到位)

现在 `run_pipeline.py` 已经能**自动完成从零开始的全部初始化工作**,
不需要再手动判断"数据库是不是空的"、也不需要手动一个个执行 SQL 文件。

具体来说,`run_pipeline.py` 的 Stage 1 会自动:

1. 检查 `bi_reporting_db` 是否存在,不存在就自动创建
2. 执行 `01_create_schema.sql` 建表
3. 读取 `data/raw/sales_operations.csv` 并写入 staging 表

Stage 2 会自动依次执行 staging 清洗、core 层转换、reporting 层汇总。

直接运行:

```bash
python run_pipeline.py
```

第一次运行时(全新容器、空数据库),整个过程大约需要几秒到十几秒,
具体取决于你的机器性能。

### 示例控制台输出

```
╔══════════════════════════════════════════════════════════════════════╗
║                Enterprise Data Reporting Automation                 ║
╚══════════════════════════════════════════════════════════════════════╝

========================================
         System Health Check
========================================
Docker                    PASS
SQL Server                PASS
Database                  PASS (或 PENDING (will be created) —— 全新容器时会显示这个)
Python Environment        PASS
ODBC Driver               PASS
Dashboard                 PASS
----------------------------------------
Overall Status            READY
========================================

Starting Stage 0: Synthetic Dataset Generation...
14400 rows generated
Stage 0 Completed in 1.2s

Starting Stage 1: Load raw operational dataset into SQL Server staging table.
14400 rows loaded into stg_sales_raw
Stage 1 Completed in 1.8s

Starting Stage 2: Refresh Enterprise Data Warehouse
Stage 2 Completed in 2.1s

Starting Stage 3: Statistical Analytics Engine
Stage 3 Completed in 0.3s

==============================================================
                  PIPELINE EXECUTION SUMMARY
==============================================================
Stage 0: Dataset Generation     ........ SUCCESS
Stage 1: Data Ingestion         ........ SUCCESS
Stage 2: Data Warehouse Refresh ........ SUCCESS
Stage 3: Statistical Analytics  ........ SUCCESS
Stage 4: Dashboard Validation   ........ SUCCESS
--------------------------------------------------------------
Rows Processed             : 14400
Reporting Tables           : (真实查询 sys.tables 得到的数量)
Analytical Views           : (真实查询 sys.views 得到的数量)
==============================================================
```

> **注意:** 这里的数字(行数、表数量、视图数量)都是**真实查询数据库得到的**,
> 不是写死在代码里的固定值,每次运行结果可能略有不同,属于正常现象。

> 如果 `Docker` 或 `Database` 健康检查失败,回到第四步确认容器是否正在运行(`docker ps`)。

---

# 第六步 —— 启动 Dashboard

```bash
streamlit run dashboard.py
```

或者:

```bash
python run_pipeline.py --dashboard
```

在浏览器打开:

```
http://localhost:8501
```

---

# 第七步 —— 输出文件

成功运行后,会生成以下文件:

```
logs/
    pipeline.log          # 完整执行日志

data/raw/
    sales_operations.csv  # 生成的模拟数据集
```

> 说明:原文档中提到的 `outputs/` 目录下的图片报表
> (`executive_overview_dashboard.png` 等)和 `data/processed/` 下的 Excel
> 报表,目前是否已经真正实现需要单独确认,如果对应的代码逻辑还没写,
> 这些文件不会自动生成。

---

# 单独运行某一个阶段

如果只想跑流水线中的某一部分,而不是全部重跑:

只生成数据集:

```bash
python run_pipeline.py --generate
```

只跑数据导入(含建库建表):

```bash
python run_pipeline.py --stage ingest
```

只跑数仓转换(staging → core → reporting):

```bash
python run_pipeline.py --stage transform
```

只跑统计分析:

```bash
python run_pipeline.py --stage analytics
```

只启动 Dashboard:

```bash
python run_pipeline.py --stage dashboard
```

---

# 项目整体流程

```
启动 Docker 里的 SQL Server 容器

↓

生成模拟数据集

↓

建库 + 建表 + 数据导入

↓

数仓分层转换(Staging → Core → Reporting)

↓

统计分析

↓

Dashboard 展示
```

---

# Docker 容器管理

### 停止容器(如果配置了 volume,数据不会丢失)

```bash
docker stop <容器名或ID>
```

### 之后再重新启动

```bash
docker start <容器名或ID>
```

### 彻底删除容器(⚠️ 如果没配置 volume,数据会一并丢失)

```bash
docker rm <容器名或ID>
```

### 查看容器日志(排查连接问题时很有用)

```bash
docker logs <容器名或ID>
```

---

# 常见问题排查

| 问题 | 解决方法 |
|-----------|----------|
| 找不到数据集 | 先运行 `python run_pipeline.py --generate` |
| Python 依赖包缺失 | 运行 `pip install -r requirements.txt` |
| 提示 Streamlit 未安装 | 运行 `pip install streamlit` |
| Dashboard 打不开 | 确认 8501 端口没有被占用 |
| 数据库连接失败 | 运行 `docker ps` 确认 SQL Server 容器正在运行 |
| 提示表不存在 | 直接重新运行 `python run_pipeline.py`,Stage 1 会自动重建 |
| 流水线运行中途报错 | 查看 `logs/pipeline.log` 定位具体出错的阶段 |
| 容器无法启动 | 运行 `docker logs <容器名或ID>` 查看具体错误信息 |

---

# 预计运行耗时

| 阶段 | 大致耗时 |
|---------|-----------------|
| Docker 容器启动 | 5–15 秒 |
| 数据集生成 | 1–2 秒 |
| 数据导入(含建库建表) | 1–3 秒 |
| 数仓分层转换 | 2–3 秒 |
| 统计分析 | 小于 1 秒 |

容器已经在运行的情况下,完整跑一遍大约总共:

```
6–10 秒
```

---

# 技术栈

| 层级 | 技术 |
|---------|------------|
| 编程语言 | Python 3.13 |
| 数据处理 | Pandas |
| 数据库 | Microsoft SQL Server 2022(Docker) |
| 数据库驱动 | pyodbc |
| Dashboard | Streamlit |
| 可视化 | Plotly |
| 日志 | Python 内置 logging 模块 |
| 运行平台 | macOS / Windows |

---

# 后续可以看的文档

完成环境搭建后,可以查看 **docs/** 目录下的其他文档:

- **architecture.md** —— 系统架构与流水线设计
- **data_dictionary.md** —— 数据集和数据库结构说明
- **setup_guide.md** —— 本安装与运行指南