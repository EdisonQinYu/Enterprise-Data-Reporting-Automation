import streamlit as st
import pandas as pd
import pyodbc
import plotly.express as px
import yaml

# 设置网页标题和布局（wide = 宽屏模式，充分利用屏幕宽度）
st.set_page_config(
    page_title="BI Reporting Dashboard",
    layout="wide"
)


def load_config(path="config/config.yaml"):
    """
    读取数据库连接信息。改成从 config/config.yaml 读取，
    而不是像之前那样把连接字符串写死在这个文件里 ——
    这样以后改密码、改端口，只需要改 config.yaml 一个地方，
    不用同时改 run_pipeline.py 和 dashboard.py 两份。
    """
    with open(path, "r", encoding="utf-8") as f:
        return yaml.safe_load(f)


# ==========================
# 数据加载
# ==========================

# @st.cache_data 装饰器：缓存查询结果，避免每次用户操作（比如切换筛选年份）
# 都重新连接数据库查询一遍，提升 Dashboard 响应速度。
# 注意：如果数据库里的数据更新了（比如重新跑了一遍 run_pipeline.py），
# 缓存不会自动失效，需要点下面的"刷新数据"按钮，或重启 Streamlit。
@st.cache_data
def load_data():

    cfg = load_config()
    db = cfg["database"]

    # 连接 Docker 里的 SQL Server 数据库，参数全部来自 config.yaml
    conn = pyodbc.connect(
        f"DRIVER={{{db['driver']}}};"
        f"SERVER={db['server']};"
        f"DATABASE={db['database']};"
        f"UID={db['username']};"
        f"PWD={db['password']};"
        "TrustServerCertificate=yes;"
    )

    # 读取月度收入报表（来自 reporting 层，由 sp_refresh_reporting 存储过程生成）
    monthly = pd.read_sql(
        "SELECT * FROM rpt_monthly_revenue",
        conn
    )

    # 读取区域销售汇总报表
    regional = pd.read_sql(
        "SELECT * FROM rpt_regional_summary",
        conn
    )

    # 读取产品销售汇总报表
    product = pd.read_sql(
        "SELECT * FROM rpt_product_summary",
        conn
    )

    # 读取异常交易检测结果
    # 注意：这张表目前是空的，因为 Z-score/IQR 的计算逻辑
    # 还没有被真正实现（详见 sql/views/vw_anomaly_detection.sql 里的说明）
    anomalies = pd.read_sql(
        "SELECT * FROM rpt_anomalies",
        conn
    )

    conn.close()

    return monthly, regional, product, anomalies


# 调用上面的函数，一次性把 4 张报表加载进内存
monthly, regional, product, anomalies = load_data()

# 调试用：把每张表的列名打印到终端（不会显示在网页上，只在运行 streamlit 的终端里可见）
# 用于确认数据库返回的字段名是否和代码里用到的字段名一致
print("Monthly columns:")
print(monthly.columns.tolist())

print("Regional columns:")
print(regional.columns.tolist())

print("Product columns:")
print(product.columns.tolist())

print("Anomalies columns:")
print(anomalies.columns.tolist())

# ==========================
# 页面标题 + 刷新按钮
# ==========================

title_col, refresh_col = st.columns([5, 1])

with title_col:
    st.title("📊 Executive BI Reporting Dashboard")

with refresh_col:
    st.write("")  # 占位，让按钮和标题大致垂直居中对齐
    # 点击后清空缓存并重新加载页面，这样重新跑完 run_pipeline.py 之后
    # 不需要手动重启 Streamlit，点一下这个按钮就能看到最新数据
    if st.button("🔄 刷新数据"):
        st.cache_data.clear()
        st.rerun()

# ==========================
# 侧边栏（筛选器）
# ==========================

st.sidebar.header("Filters")

# 从月度数据里提取所有出现过的年份，作为下拉筛选选项
years = sorted(monthly["txn_year"].unique())

# 年份下拉框，默认选中最新的一年（index=len(years)-1 表示列表最后一个）
selected_year = st.sidebar.selectbox(
    "Year",
    years,
    index=len(years)-1
)

# ==========================
# 根据选中年份过滤数据
# ==========================

monthly_filtered = monthly[
    monthly["txn_year"] == selected_year
]

regional_filtered = regional[
    regional["txn_year"] == selected_year
]

product_filtered = product[
    product["txn_year"] == selected_year
]

# 转换日期字符串为真正的日期类型，方便后续提取年份
anomalies["txn_date"] = pd.to_datetime(anomalies["txn_date"])

# 从异常数据的交易日期中提取年份
# （因为 rpt_anomalies 表本身没有单独的 txn_year 列，需要从日期现算）
anomalies["txn_year"] = anomalies["txn_date"].dt.year

# 按选中的年份过滤异常数据
anomalies_filtered = anomalies[
    anomalies["txn_year"] == selected_year
]

# ==========================
# 顶部 KPI 指标卡
# ==========================

# 总收入 = 当年所有月份收入相加
total_revenue = monthly_filtered[
    "total_revenue"
].sum()

# 总毛利 = 当年所有月份毛利相加
gross_profit = monthly_filtered[
    "total_gross_profit"
].sum()

# 总交易笔数
total_transactions = monthly_filtered[
    "transaction_count"
].sum()

# 毛利率 = 毛利 / 收入 × 100%，注意做除零保护（避免收入为0时报错）
margin = (
    gross_profit /
    total_revenue
) * 100 if total_revenue != 0 else 0

# 当前筛选年份下，检测到的异常交易数量
anomaly_count = len(anomalies_filtered)

# 4 个并排的指标卡：收入、毛利、毛利率、异常数量
c1, c2, c3, c4 = st.columns(4)

c1.metric(
    "Revenue",
    f"${total_revenue:,.0f}"
)

c2.metric(
    "Gross Profit",
    f"${gross_profit:,.0f}"
)

c3.metric(
    "Margin",
    f"{margin:.1f}%"
)

c4.metric(
    "Anomalies",
    anomaly_count
)

st.divider()

# ==========================
# 月度收入趋势折线图
# ==========================

fig = px.line(
    monthly_filtered,
    x="month_label",
    y="total_revenue",
    markers=True,
    title="Monthly Revenue Trend"
)

st.plotly_chart(
    fig,
    use_container_width=True
)

# ==========================
# 月度交易笔数柱状图
# ==========================

fig2 = px.bar(
    monthly_filtered,
    x="month_label",
    y="transaction_count",
    title="Monthly Transactions"
)

st.plotly_chart(
    fig2,
    use_container_width=True
)

# ==========================
# 区域收入表现柱状图
# ==========================

fig_region = px.bar(
    regional_filtered,
    x="region",
    y="total_revenue",
    title=f"Regional Revenue ({selected_year})"
)

st.plotly_chart(
    fig_region,
    use_container_width=True
)

# ==========================
# 收入 Top 10 产品
# ==========================

# 按收入从高到低排序，取前 10 名
top_products = (
    product_filtered
    .sort_values(
        "total_revenue",
        ascending=False
    )
    .head(10)
)

# 用不同颜色区分产品类别（product_category）
fig_product = px.bar(
    top_products,
    x="product_name",
    y="total_revenue",
    color="product_category",
    title="Top 10 Products by Revenue"
)

st.plotly_chart(
    fig_product,
    use_container_width=True
)

# ==========================
# 异常交易监控
# ==========================

st.subheader("Anomaly Monitoring")

# 说明性提示：如果异常数量一直是 0，不代表数据完全健康，
# 而是因为项目里真正的异常检测计算逻辑（Z-score/IQR 判定并写入
# rpt_anomalies 表这一步）目前还没有实现。避免误以为"0 = 一切正常"。
if anomaly_count == 0:
    st.caption(
        "ℹ️ 当前异常数量为 0，可能是因为异常检测的计算逻辑尚未接入 "
        "(rpt_anomalies 表暂无数据)，并不代表本年度数据完全没有异常。"
    )

# 再显示一次异常数量指标卡（放在这个板块里方便对照下面的明细表）
st.metric(
    "Detected Anomalies",
    anomaly_count
)

# 展示异常交易明细表，按收入 Z-score 从高到低排序，最多显示 50 条
# revenue_zscore 越大，代表这笔交易的收入偏离正常水平越多
st.dataframe(
    anomalies_filtered
    .sort_values(
        "revenue_zscore",
        ascending=False
    )
    .head(50),
    use_container_width=True
)

# ==========================
# 月度收入明细表
# ==========================

st.subheader("Monthly Revenue Data")

# 展示当前筛选年份下，月度收入报表的完整明细数据
st.dataframe(
    monthly_filtered,
    use_container_width=True
)