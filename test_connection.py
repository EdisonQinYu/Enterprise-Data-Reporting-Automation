import pyodbc

# 最小化数据库连接测试脚本
# 作用：只做一件事——确认能否连上 Docker 里的 SQL Server，
# 不涉及任何报表数据查询。适合在环境刚搭好、或者怀疑数据库连不上时，
# 快速验证一下，比打开整个 Streamlit Dashboard 排查要快得多。

conn = pyodbc.connect(
    "DRIVER={ODBC Driver 18 for SQL Server};"  # 使用的 ODBC 驱动版本
    "SERVER=localhost,1433;"                   # Docker 容器映射到本机的地址和端口
    "DATABASE=bi_reporting_db;"                # 目标数据库名
    "UID=sa;"                                  # 登录账号（sa = SQL Server 默认管理员账号）
    "PWD=BI_Project@2026;"                     # 登录密码，和 config/config.yaml 里保持一致
    "TrustServerCertificate=yes;"              # 跳过证书校验（本地开发环境用，生产环境不建议这样做）
)

# 如果上面这行代码没有报错，能执行到这里，说明连接已经成功建立
print("Connected successfully!")

cursor = conn.cursor()

# 查询 SQL Server 的版本信息，进一步确认连接不仅"通了"，
# 而且真的能正常执行 SQL 语句、拿到返回结果
cursor.execute("SELECT @@VERSION")

# fetchone() 取查询结果的第一行（这里只有一行一列，就是版本字符串）
print(cursor.fetchone())