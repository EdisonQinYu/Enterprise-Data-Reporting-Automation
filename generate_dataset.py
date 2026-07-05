"""
generate_dataset.py
-------------------
生成一份仿真的企业销售运营数据集（synthetic dataset）。
运行这个脚本一次，就会生成 data/raw/sales_operations.csv

用法:
    python generate_dataset.py
"""

import pandas as pd
import numpy as np
from datetime import datetime, timedelta
import random
import os

# 固定随机种子，保证每次运行生成的数据完全一致（方便复现和调试）
random.seed(42)
np.random.seed(42)

# ── 基础配置 ───────────────────────────────────────────────────────────
START_DATE = datetime(2022, 1, 1)   # 数据起始日期
END_DATE   = datetime(2025, 12, 31) # 数据结束日期(已从 2024-12-31 扩展到 2025-12-31)
N_ROWS     = 14_400                  # 总共生成多少条交易记录
                                      # (原为 10,800 条对应 3 年，现扩展到 4 年，
                                      #  按比例放大到 14,400 条，保持每年约 3,600 条的密度不变)

# 产品目录：按类别分组，每个产品是一个元组 (产品名, 基础单价, 基础成本)
PRODUCTS = {
    "Electronics": [
        ("Laptop Pro 15",      1200, 700),
        ("Wireless Headset",    180,  60),
        ("4K Monitor",          450, 210),
        ("Docking Station",     280, 110),
        ("Webcam HD",            90,  35),
    ],
    "Software": [
        ("CRM Suite - Annual",  2400, 300),
        ("Analytics Platform",  3600, 420),
        ("Security Bundle",     1800, 180),
        ("Collaboration Tools",  960, 120),
        ("ERP Module",          6000, 800),
    ],
    "Services": [
        ("Implementation",      8000, 2000),
        ("Training Package",    1500,  300),
        ("Support Contract",    2000,  250),
        ("Consulting Day Rate", 1200,  400),
        ("Data Migration",      4500, 1200),
    ],
    "Hardware": [
        ("Server Rack Unit",    5500, 3200),
        ("Network Switch 48p",  1800,  900),
        ("UPS Battery System",   950,  500),
        ("Firewall Appliance",  3200, 1600),
        ("Storage Array 10TB",  7800, 4200),
    ],
}

# 各区域出现的概率权重（总和为 1）
REGIONS = {
    "North":         0.22,
    "South":         0.18,
    "East":          0.25,
    "West":          0.20,
    "International": 0.15,
}

# 各销售渠道出现的概率权重
CHANNELS = {
    "Direct":  0.45,
    "Partner": 0.35,
    "Online":  0.20,
}

# 各客户类型出现的概率权重
CUSTOMER_SEGMENTS = {
    "Enterprise": 0.40,
    "SMB":        0.35,
    "Consumer":   0.25,
}

# 模拟的销售代表名单，随机分配给每笔交易
SALES_REPS = [
    "Alex Johnson", "Maria Garcia", "David Chen", "Sarah Williams",
    "James Martinez", "Emily Brown", "Michael Davis", "Jessica Wilson",
    "Robert Anderson", "Amanda Taylor", "Christopher Thomas", "Stephanie Jackson",
]


def generate_customer_id():
    """随机生成一个客户编号，格式如 CUST-1234"""
    return f"CUST-{random.randint(1000, 9999)}"


def seasonal_multiplier(date: datetime) -> float:
    """
    季节性系数：模拟典型的 B2B 销售规律——
    第四季度(Q4)业绩最强，第一季度(Q1)相对低迷。
    """
    q = (date.month - 1) // 3 + 1
    return {1: 0.82, 2: 0.95, 3: 1.08, 4: 1.25}[q]


def yoy_growth_factor(date: datetime) -> float:
    """
    同比增长系数：模拟公司逐年增长——
    2022年为基准，2023年增长12%，2024年增长18%，2025年增长25%
    (2025 是新增的一年，延续之前"逐年增长"的业务假设，增幅比 2024 略高，
    如果希望换成别的增长率，直接改这个字典里 2025 对应的数值即可)。
    """
    return {2022: 1.00, 2023: 1.12, 2024: 1.18, 2025: 1.25}[date.year]


def generate_row(i: int) -> dict:
    """生成单条模拟交易记录（对应 CSV 里的一行数据）"""

    # 在起止日期范围内随机选一个交易日期
    days_range = (END_DATE - START_DATE).days
    date = START_DATE + timedelta(days=random.randint(0, days_range))

    # 随机选一个产品类别，再从该类别下随机选一个具体产品
    # weights 表示各类别被选中的概率（Software 权重最高，最常被卖出）
    category = random.choices(list(PRODUCTS.keys()), weights=[0.20, 0.35, 0.30, 0.15])[0]
    product_name, base_price, base_cost = random.choice(PRODUCTS[category])

    # 随机决定这笔交易卖出多少件（大概率是1件，少量是大宗采购）
    units = random.choices([1, 2, 3, 5, 10], weights=[0.50, 0.25, 0.12, 0.08, 0.05])[0]

    # 随机分配客户类型，不同类型客户能拿到的最大折扣不同
    # （企业客户 Enterprise 议价能力最强，折扣上限最高）
    segment = random.choices(list(CUSTOMER_SEGMENTS.keys()),
                             weights=list(CUSTOMER_SEGMENTS.values()))[0]
    max_disc = {"Enterprise": 0.35, "SMB": 0.20, "Consumer": 0.10}[segment]
    discount_pct = round(random.uniform(0.0, max_disc), 4)

    # 结合季节性、同比增长和随机噪声，计算这笔交易的实际收入和成本
    growth = yoy_growth_factor(date)
    season = seasonal_multiplier(date)
    noise  = np.random.normal(1.0, 0.08)  # 加入正态分布噪声，让数据更真实、不那么规整

    raw_revenue = base_price * units * growth * season * noise
    revenue     = round(raw_revenue * (1 - discount_pct), 2)  # 扣除折扣后的最终收入
    cost        = round(base_cost * units * np.random.normal(1.0, 0.05), 2)

    # 故意注入约 2% 的异常交易，用于后续演示"异常检测"功能
    # （收入被放大3.5-4.2倍，模拟异常偏高；或缩小到0.1倍，模拟异常偏低）
    if random.random() < 0.02:
        revenue *= random.choice([3.5, 0.1, 4.2])
        revenue = round(revenue, 2)

    region  = random.choices(list(REGIONS.keys()),  weights=list(REGIONS.values()))[0]
    channel = random.choices(list(CHANNELS.keys()), weights=list(CHANNELS.values()))[0]
    rep     = random.choice(SALES_REPS)

    # 返回这一行数据的字典，字段名要和后续导入 SQL Server 时的表字段对应
    return {
        "transaction_id":   f"TXN-{i+1:06d}",
        "date":             date.strftime("%Y-%m-%d"),
        "product_name":     product_name,
        "product_category": category,
        "region":           region,
        "sales_rep":        rep,
        "customer_id":      generate_customer_id(),
        "customer_segment": segment,
        "channel":          channel,
        "units_sold":       units,
        "unit_price":       base_price,
        "revenue":          revenue,
        "cost":             cost,
        "discount_pct":     round(discount_pct * 100, 2),  # 存成百分比数值，比如 25.5 代表 25.5%
    }


def main():
    print(f"Generating {N_ROWS:,} rows of sales data...")

    # 循环生成所有行，组装成一个 DataFrame
    rows = [generate_row(i) for i in range(N_ROWS)]
    df   = pd.DataFrame(rows)

    # 按日期从早到晚排序，让 CSV 里的数据看起来更符合时间顺序
    df["date"] = pd.to_datetime(df["date"])
    df = df.sort_values("date").reset_index(drop=True)
    df["date"] = df["date"].dt.strftime("%Y-%m-%d")  # 排序完再转回字符串格式，方便写入CSV

    # 确保输出目录存在，然后写入 CSV 文件
    os.makedirs("data/raw", exist_ok=True)
    out = "data/raw/sales_operations.csv"
    df.to_csv(out, index=False)

    # 打印一份简单的数据概览，方便运行完后快速确认数据是否符合预期
    print(f"OK Saved {len(df):,} rows - {out}")
    print(f"\nColumn summary:")
    print(df.dtypes.to_string())
    print(f"\nRevenue range: ${df['revenue'].min():,.2f} - ${df['revenue'].max():,.2f}")
    print(f"Date range:    {df['date'].min()} - {df['date'].max()}")
    print(f"Regions:       {sorted(df['region'].unique())}")
    print(f"Categories:    {sorted(df['product_category'].unique())}")


if __name__ == "__main__":
    main()