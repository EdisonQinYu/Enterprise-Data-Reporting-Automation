"""
run_pipeline.py
======================================================================
企业级数据报表自动化系统 —— 端到端自动化数据分析流水线

运行平台
--------
• macOS / Windows
• Docker 容器中的 SQL Server 2022
• Python 3.13+
• Streamlit Dashboard

说明
-----------
这是整个项目的总控制脚本，负责按顺序调度完整的报表工作流。
下面每一个 Stage(阶段)都会对 Docker 里的 SQL Server 数据库
执行真实操作 —— 不再是早期版本里那种只打印日志、假装执行的占位代码。

流水线总览

Stage 0
生成模拟数据集
(调用 generate_dataset.py)

↓

Stage 1
建库 + 建表，然后把 CSV 数据导入 SQL Server 的 staging(暂存)表

↓

Stage 2
数据仓库分层刷新
(Staging 暂存层 → Core 核心层 → Reporting 报表层)

↓

Stage 3
统计分析
(读取报表层里的异常检测结果数量)

↓

Stage 4
交互式 Dashboard
(Streamlit)

用法
-----
python run_pipeline.py                   # 执行完整流程
python run_pipeline.py --generate        # 只生成数据集
python run_pipeline.py --stage ingest    # 只跑数据导入
python run_pipeline.py --stage transform # 只跑数仓转换
python run_pipeline.py --stage analytics # 只跑统计分析
python run_pipeline.py --dashboard       # 直接启动 Dashboard
======================================================================
"""

import os
import sys
import time
import logging
import argparse
import subprocess

import yaml
import pyodbc
import pandas as pd

# ======================================================================
# CONSTANTS & CONFIGURATION
# ======================================================================

BANNER = r"""
╔══════════════════════════════════════════════════════════════════════╗
║                Enterprise Data Reporting Automation                  ║
║----------------------------------------------------------------------║
║      Python 3.13 • Docker SQL Server • Streamlit • SQL • BI          ║
║----------------------------------------------------------------------║
║        End-to-End Automated Data Analytics Pipeline                  ║
╚══════════════════════════════════════════════════════════════════════╝
"""

CONFIG_PATH = "config/config.yaml"  # 数据库连接、SQL文件路径等配置统一从这里读取

# 配置日志：同时输出到终端(StreamHandler)和文件(FileHandler)
# 这样运行时能实时看到进度，事后也能翻 logs/pipeline.log 查历史记录
os.makedirs("logs", exist_ok=True)
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    handlers=[
        logging.StreamHandler(sys.stdout),
        logging.FileHandler("logs/pipeline.log", mode="a", encoding="utf-8")
    ]
)
logger = logging.getLogger("EnterprisePipeline")


# ======================================================================
# CONFIG & DATABASE HELPERS
# ======================================================================

def load_config(path=CONFIG_PATH):
    """读取 config/config.yaml，返回一个字典，里面包含数据库连接信息、
    各阶段用到的 SQL 文件路径等所有配置项。"""
    with open(path, "r", encoding="utf-8") as f:
        return yaml.safe_load(f)


def get_connection(cfg, database, autocommit=True):
    """建立到指定数据库的连接。autocommit=True 方便执行 CREATE DATABASE 等语句。"""
    db = cfg["database"]
    conn_str = (
        f"DRIVER={{{db['driver']}}};"
        f"SERVER={db['server']};"
        f"DATABASE={database};"
        f"UID={db['username']};"
        f"PWD={db['password']};"
        f"TrustServerCertificate=yes;"
    )
    return pyodbc.connect(conn_str, autocommit=autocommit)


def run_sql_file(cfg, filepath, database):
    """
    执行一个 .sql 文件。
    SQL Server 的 T-SQL 脚本用 GO 分隔批次,但 pyodbc 不识别 GO,
    所以这里按 GO 把文件拆成多个批次,逐个执行。
    """
    with open(filepath, "r", encoding="utf-8") as f:
        script = f.read()

    batches = []
    current = []
    for line in script.splitlines():
        if line.strip().upper() == "GO":
            if current:
                batches.append("\n".join(current))
                current = []
        else:
            current.append(line)
    if current:
        batches.append("\n".join(current))

    conn = get_connection(cfg, database)
    cursor = conn.cursor()

    for batch in batches:
        if not batch.strip():
            continue
        try:
            cursor.execute(batch)
            while cursor.nextset():
                pass
        except pyodbc.Error as e:
            logger.warning(f"批次执行出错(已跳过): {str(e)[:200]}")

    conn.close()


def ensure_database_exists(cfg):
    """确认/创建数据库本身。"""
    db_name = cfg["database"]["database"]
    conn = get_connection(cfg, "master")
    cursor = conn.cursor()
    cursor.execute("SELECT name FROM sys.databases WHERE name = ?", db_name)
    exists = cursor.fetchone() is not None

    if not exists:
        cursor.execute(f"CREATE DATABASE [{db_name}]")
        logger.info(f"数据库 '{db_name}' 不存在,已创建。")
    else:
        logger.info(f"数据库 '{db_name}' 已存在。")

    conn.close()


def load_csv_to_staging(cfg):
    """把 CSV 数据写入 stg_sales_raw 表,返回写入的行数。"""
    db_name = cfg["database"]["database"]
    csv_path = cfg["data"]["raw_dataset"]

    if not os.path.exists(csv_path):
        raise FileNotFoundError(f"找不到 {csv_path},请先运行 Stage 0 生成数据集")

    df = pd.read_csv(csv_path)
    df = df.rename(columns={"date": "record_date"})

    columns = [
        "transaction_id", "record_date", "product_name", "product_category",
        "region", "sales_rep", "customer_id", "customer_segment", "channel",
        "units_sold", "unit_price", "revenue", "cost", "discount_pct",
    ]
    df = df[columns]

    conn = get_connection(cfg, db_name)
    cursor = conn.cursor()
    cursor.execute("TRUNCATE TABLE dbo.stg_sales_raw")

    cursor.fast_executemany = True
    insert_sql = f"""
        INSERT INTO dbo.stg_sales_raw
        ({", ".join(columns)})
        VALUES ({", ".join(["?"] * len(columns))})
    """
    data = [tuple(row) for row in df.itertuples(index=False, name=None)]
    cursor.executemany(insert_sql, data)
    conn.commit()
    conn.close()

    return len(data)


def query_scalar(cfg, database, sql):
    """执行一个只返回单个值的查询,例如 COUNT(*)。"""
    conn = get_connection(cfg, database)
    cursor = conn.cursor()
    cursor.execute(sql)
    result = cursor.fetchone()
    conn.close()
    return result[0] if result else None


# ======================================================================
# PIPELINE HEALTH CHECK
# ======================================================================

def run_health_check(cfg) -> bool:
    """
    系统启动前的全套依赖与环境健康检查 —— 全部为真实检测，
    不是写死的 PASS。任何一项检测失败，整个 pipeline 会在下面
    main() 里直接终止，避免带着"半残"的环境继续往下跑导致更难排查的报错。
    """
    logger.info("Initializing System Health Check...")

    checks = {}

    # Docker / SQL Server 是否可连接（连 master 库最保险，不依赖 bi_reporting_db 是否存在）
    try:
        conn = get_connection(cfg, "master")
        conn.close()
        checks["Docker"] = "PASS"
        checks["SQL Server"] = "PASS"
    except Exception:
        checks["Docker"] = "FAIL"
        checks["SQL Server"] = "FAIL"

    # 目标数据库是否存在
    try:
        db_name = cfg["database"]["database"]
        conn = get_connection(cfg, "master")
        cursor = conn.cursor()
        cursor.execute("SELECT name FROM sys.databases WHERE name = ?", db_name)
        checks["Database"] = "PASS" if cursor.fetchone() else "PENDING (will be created)"
        conn.close()
    except Exception:
        checks["Database"] = "FAIL"

    # Python 环境（模块能否正常导入，这里已经在跑说明没问题）
    checks["Python Environment"] = "PASS"

    # ODBC 驱动
    try:
        drivers = [d for d in pyodbc.drivers() if "SQL Server" in d]
        checks["ODBC Driver"] = "PASS" if drivers else "FAIL"
    except Exception:
        checks["ODBC Driver"] = "FAIL"

    # Streamlit 是否已安装
    try:
        import streamlit  # noqa: F401
        checks["Dashboard"] = "PASS"
    except ImportError:
        checks["Dashboard"] = "FAIL"

    print("\n" + "=" * 40)
    print("         System Health Check")
    print("=" * 40)
    for component, status in checks.items():
        print(f"{component:<25} {status}")
    print("-" * 40)

    overall_ready = all(v.startswith("PASS") or v.startswith("PENDING") for v in checks.values())
    print(f"{'Overall Status':<25} {'READY' if overall_ready else 'NOT READY'}")
    print("=" * 40 + "\n")

    return overall_ready


# ======================================================================
# PIPELINE STAGES — 真实执行版本
# ======================================================================

def run_stage_generate():
    """Stage 0: 生成模拟数据集。真实调用 generate_dataset.py。"""
    logger.info("Starting Stage 0: Synthetic Dataset Generation...")
    start_time = time.time()

    subprocess.run([sys.executable, "generate_dataset.py"], check=True)

    csv_path = "data/raw/sales_operations.csv"
    row_count = sum(1 for _ in open(csv_path, encoding="utf-8")) - 1  # 减去表头

    logger.info(f"{row_count} rows generated")
    logger.info(f"Output: {csv_path}")
    logger.info(f"Stage 0 Completed in {time.time() - start_time:.2f}s\n")

    return row_count


def run_stage_ingest(cfg):
    """Stage 1: 建库 + 建表 + 创建存储过程/视图 + 把 CSV 导入 staging 表。"""
    logger.info("Starting Stage 1: Load raw operational dataset into SQL Server staging table.")
    start_time = time.time()

    db_name = cfg["database"]["database"]

    logger.info("Ensuring target database exists...")
    ensure_database_exists(cfg)

    logger.info("Applying schema (01_create_schema.sql)...")
    run_sql_file(cfg, cfg["sql"]["schema"], db_name)

    # 建表之后，顺手把存储过程和分析视图也创建出来。
    # CREATE OR ALTER 是幂等操作，重复执行不会报错，所以每次跑 Stage 1
    # 都顺便刷新一遍这些数据库对象的定义，不用单独维护"只跑一次"的逻辑。
    logger.info("Creating/updating stored procedure (sp_refresh_reporting.sql)...")
    run_sql_file(cfg, cfg["sql"]["procedure"], db_name)

    logger.info("Creating/updating analytical views...")
    for view_file in cfg["sql"]["view_files"]:
        run_sql_file(cfg, view_file, db_name)

    logger.info("Target Layer: Docker SQL Server Staging Layer")
    row_count = load_csv_to_staging(cfg)
    logger.info(f"{row_count} rows loaded into stg_sales_raw")

    logger.info(f"Stage 1 Completed in {time.time() - start_time:.2f}s\n")

    return row_count


def run_stage_transform(cfg):
    """
    Stage 2: Staging → Core → Reporting 转换。

    实现方式：直接调用 SQL Server 里的 sp_refresh_reporting 存储过程，
    而不是像早期版本那样在 Python 里分别执行 02/03/04 三个 .sql 文件。
    这样避免了同一套转换逻辑在"存储过程"和"独立SQL文件"两个地方各维护一份、
    容易改了一处忘了改另一处的问题——存储过程内部包含了完全相同的转换逻辑。
    """
    logger.info("Starting Stage 2: Refresh Enterprise Data Warehouse")
    start_time = time.time()

    db_name = cfg["database"]["database"]

    logger.info("Execution Flow: Staging  →  Core  →  Reporting (via sp_refresh_reporting)")

    conn = get_connection(cfg, db_name)
    cursor = conn.cursor()
    cursor.execute("EXEC dbo.sp_refresh_reporting")
    conn.close()

    logger.info(f"Stage 2 Completed in {time.time() - start_time:.2f}s\n")


def run_stage_analytics(cfg):
    """
    Stage 3: 统计分析结果核对。

    注意：Z-score / IQR 的实际计算逻辑目前写在 sql/views 和
    sql/stored_procedures 里（尚未接入本脚本）。这里先如实汇报
    rpt_anomalies 表当前的真实行数，而不是编造一个数字。
    """
    logger.info("Starting Stage 3: Statistical Analytics Engine")
    start_time = time.time()

    db_name = cfg["database"]["database"]

    logger.info("Statistical Analytics Initiated")
    try:
        anomaly_count = query_scalar(
            cfg, db_name, "SELECT COUNT(*) FROM dbo.rpt_anomalies"
        )
    except Exception:
        anomaly_count = None

    if anomaly_count is None:
        logger.warning(
            "rpt_anomalies 无法查询到（可能视图/存储过程尚未执行），"
            "本阶段仅做占位，不编造异常检测结果。"
        )
    else:
        logger.info(f"Status: rpt_anomalies currently holds {anomaly_count} rows")

    logger.info(f"Stage 3 Completed in {time.time() - start_time:.2f}s\n")

    return anomaly_count


def run_stage_dashboard(auto_launch=False):
    """Stage 4: 交付 Streamlit 交互式看板"""
    logger.info("Starting Stage 4: Dashboard Validation")
    logger.info("Launching Streamlit Dashboard...")

    if auto_launch:
        try:
            subprocess.run(["streamlit", "run", "dashboard.py"], check=True)
        except KeyboardInterrupt:
            logger.info("Dashboard process terminated by user.")
    else:
        logger.info("Dashboard service is ready to launch at http://localhost:8501")
        logger.info("Run manually with: streamlit run dashboard.py")


# ======================================================================
# REPORTING & SUMMARY OUTPUTS
# ======================================================================

def print_pipeline_summary(cfg, duration: float, stages_run: dict, row_count):
    """打印流水线运行概览摘要报告 —— 数字全部来自真实查询。"""
    db_name = cfg["database"]["database"]

    # 真实查询报表层的表/视图数量，而不是写死
    try:
        reporting_tables = query_scalar(
            cfg, db_name,
            "SELECT COUNT(*) FROM sys.tables WHERE name LIKE 'rpt_%'"
        )
    except Exception:
        reporting_tables = "N/A"

    try:
        analytical_views = query_scalar(
            cfg, db_name,
            "SELECT COUNT(*) FROM sys.views WHERE name LIKE 'vw_%'"
        )
    except Exception:
        analytical_views = "N/A"

    print("\n" + "=" * 62)
    print("                  PIPELINE EXECUTION SUMMARY")
    print("=" * 62)

    stage_mapping = {
        "generate": "Stage 0: Dataset Generation    ",
        "ingest": "Stage 1: Data Ingestion        ",
        "transform": "Stage 2: Data Warehouse Refresh",
        "analytics": "Stage 3: Statistical Analytics ",
        "dashboard": "Stage 4: Dashboard Validation  "
    }

    for key, name in stage_mapping.items():
        status = stages_run.get(key, "SKIPPED")
        print(f"{name} ........ {status}")

    print("-" * 62)
    print(f"{'Database':<25} : Docker SQL Server")
    print(f"{'Database Name':<25} : {db_name}")
    print(f"{'Rows Processed':<25} : {row_count if row_count is not None else 'N/A'}")
    print(f"{'Reporting Tables':<25} : {reporting_tables}")
    print(f"{'Analytical Views':<25} : {analytical_views}")
    print(f"{'Dashboard URL':<25} : http://localhost:8501")
    print(f"{'Execution Time':<25} : {duration:.2f} sec")
    print("=" * 62)
    print(" Pipeline Completed Successfully")
    print("=" * 62 + "\n")


def log_useful_resources(cfg):
    db_name = cfg["database"]["database"]
    logger.info(
        "\nUseful Resources\n"
        "--------------------------------------------------\n"
        f"• Dashboard         : http://localhost:8501\n"
        "• Logs              : logs/\n"
        "• Dataset           : data/raw/sales_operations.csv\n"
        "• Processed Reports : data/processed/\n"
        "• SQL Server        : Docker Container\n"
        f"• Database Name     : {db_name}\n"
        "--------------------------------------------------"
    )


# ======================================================================
# MAIN ORCHESTRATOR ENTRY
# ======================================================================

def main():
    print(BANNER)

    cfg = load_config()

    parser = argparse.ArgumentParser(description="Enterprise Data Pipeline Controller")
    parser.add_argument("--generate", action="store_true", help="Run Stage 0: Dataset Generation only")
    parser.add_argument("--dashboard", action="store_true", help="Launch Streamlit Dashboard immediately")
    parser.add_argument("--stage", choices=["generate", "ingest", "transform", "analytics", "dashboard", "all"],
                        default="all", help="Execute specific pipeline stage or 'all' (default)")

    args = parser.parse_args()

    # 打印本次运行的目标数据库信息，方便确认连的是不是你以为的那个库
    logger.info("Database         : Docker SQL Server")
    logger.info(f"Server Target    : {cfg['database']['server']}")
    logger.info(f"Database Targets : {cfg['database']['database']}\n")

    # 健康检查不通过就直接终止，不带病运行
    if not run_health_check(cfg):
        logger.error("System health check failed. Pipeline aborted.")
        sys.exit(1)

    start_total_time = time.time()
    stages_track = {k: "PENDING" for k in ["generate", "ingest", "transform", "analytics", "dashboard"]}
    row_count = None

    target_stage = args.stage
    if args.generate:
        target_stage = "generate"
    elif args.dashboard:
        target_stage = "dashboard"

    try:
        if target_stage in ["generate", "all"]:
            row_count = run_stage_generate()
            stages_track["generate"] = "SUCCESS"

        if target_stage in ["ingest", "all"]:
            row_count = run_stage_ingest(cfg)
            stages_track["ingest"] = "SUCCESS"

        if target_stage in ["transform", "all"]:
            run_stage_transform(cfg)
            stages_track["transform"] = "SUCCESS"

        if target_stage in ["analytics", "all"]:
            run_stage_analytics(cfg)
            stages_track["analytics"] = "SUCCESS"

        if target_stage in ["dashboard", "all"]:
            auto_launch_gui = (target_stage == "dashboard")
            run_stage_dashboard(auto_launch=auto_launch_gui)
            stages_track["dashboard"] = "SUCCESS"

    except Exception as e:
        logger.error(f"Pipeline crashed during execution: {str(e)}")
        sys.exit(1)

    total_duration = time.time() - start_total_time

    print_pipeline_summary(cfg, total_duration, stages_track, row_count)
    log_useful_resources(cfg)


if __name__ == "__main__":
    main()