"""pytest 环境配置：每个测试会话用独立的临时数据目录。"""
import os
import tempfile

# 必须在导入 app 之前设置（database.py 在 import 时读环境变量建目录/连库）
_TEST_DATA_DIR = tempfile.mkdtemp(prefix="tidy-test-")
os.environ["TIDY_DATA_DIR"] = _TEST_DATA_DIR
