"""启动时自动迁移：create_all + 版本化迁移骨架。

- 新库：建全部表，user_version=SCHEMA_VERSION
- 旧库且 user_version < SCHEMA_VERSION：先自动备份 tidy.db.pre-vN-<时间>.bak（保留最近 3 份），再执行迁移步骤
- docker logs 里 grep migrate 可见迁移记录
"""
import os
import sqlite3
from datetime import datetime, timezone
from uuid import uuid4

from .database import DB_PATH, Base, engine
from . import models  # noqa: F401  确保模型已注册到 Base.metadata

SCHEMA_VERSION = 12
_BACKUP_KEEP = 3


def _backup(db_path: str, target_version: int) -> str | None:
    """迁移前备份：WAL 模式下 shutil.copy2 单文件拷贝可能漏已提交数据，
    改用 sqlite backup API 做一致性快照（v6 起）。"""
    if not os.path.exists(db_path):
        return None
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    bak = f"{db_path}.pre-v{target_version}-{stamp}.bak"
    src = sqlite3.connect(db_path)
    try:
        dst = sqlite3.connect(bak)
        try:
            src.backup(dst)
        finally:
            dst.close()
    finally:
        src.close()
    # 只保留最近 _BACKUP_KEEP 份
    # v1.13.8 §7.2-3：按 mtime 排序，避免字典序下 pre-v9 > pre-v11 删错
    baks = sorted(
        (f for f in os.listdir(os.path.dirname(db_path)) if f.startswith("tidy.db.pre-")),
        key=lambda f: os.path.getmtime(os.path.join(os.path.dirname(db_path), f)),
        reverse=True,
    )
    for old in baks[_BACKUP_KEEP:]:
        try:
            os.remove(os.path.join(os.path.dirname(db_path), old))
        except OSError:
            pass
    return bak


def _migrations():
    """版本号 -> 迁移函数列表。V1 只有建表，后续版本在此追加。"""
    return {
        2: [_v2_category_description],
        3: [_v3_item_original_location],
        4: [_v4_quantity_logs],
        5: [_v5_short_codes],
        6: [_v6_house_sharing],
        7: [_v7_user_avatar, _v7_house_ai_config],
        8: [_v8_items_tracking_mode, _v8_house_collaboration],
        9: [_v9_ai_daily_quota],
        10: [_v10_item_documents, _v10_spaces_box, _v10_house_barcode_config],
        11: [_v11_ai_family_tz],
        12: [_m12_deleted_at, _m12_actor_id, _m12_is_default, _m12_price_cents],
    }


def _v2_category_description(conn) -> None:
    """v2: categories 增加 description（涵盖内容说明）列。"""
    cols = {row[1] for row in conn.execute("PRAGMA table_info(categories)").fetchall()}
    if "description" not in cols:
        conn.execute("ALTER TABLE categories ADD COLUMN description TEXT")


def _v3_item_original_location(conn) -> None:
    """v3: items 增加 original_space_id / original_house_id（回收站恢复原位置）。"""
    cols = {row[1] for row in conn.execute("PRAGMA table_info(items)").fetchall()}
    if "original_space_id" not in cols:
        conn.execute("ALTER TABLE items ADD COLUMN original_space_id TEXT")
    if "original_house_id" not in cols:
        conn.execute("ALTER TABLE items ADD COLUMN original_house_id TEXT")


def _v4_quantity_logs(conn) -> None:
    """v4: 新增 quantity_logs 数量变更流水表（create_all 通常已建，此处兜底）。"""
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS quantity_logs (
            id VARCHAR(36) PRIMARY KEY,
            item_id VARCHAR(36) NOT NULL,
            house_id VARCHAR(36) NOT NULL,
            delta INTEGER NOT NULL,
            "before" INTEGER NOT NULL,
            "after" INTEGER NOT NULL,
            source VARCHAR(20) NOT NULL DEFAULT 'manual',
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_qty_logs_item ON quantity_logs (item_id)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_qty_logs_created ON quantity_logs (created_at)"
    )


def _v5_short_codes(conn) -> None:
    """v5: spaces/items 增加 short_code 列 + (house_id, short_code) 联合唯一索引。"""
    for table in ("spaces", "items"):
        cols = {row[1] for row in conn.execute(f"PRAGMA table_info({table})").fetchall()}
        if "short_code" not in cols:
            conn.execute(f"ALTER TABLE {table} ADD COLUMN short_code VARCHAR(8)")
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_spaces_house_short_code "
        "ON spaces (house_id, short_code)"
    )
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_items_house_short_code "
        "ON items (house_id, short_code)"
    )


def _v6_house_sharing(conn) -> None:
    """v6: 家庭共享协作——token_version 列 + 三张新表兜底 + owner membership 幂等回填。

    create_all 通常已建新表（新装库）；旧库升级时此处兜底 IF NOT EXISTS。
    回填后断言每个 house 至少一条 owner membership，否则抛错中止升级（防裸奔）。
    """
    # 1) users.token_version（决策 4-A：token 撤销）
    cols = {row[1] for row in conn.execute("PRAGMA table_info(users)").fetchall()}
    if "token_version" not in cols:
        conn.execute("ALTER TABLE users ADD COLUMN token_version INTEGER NOT NULL DEFAULT 0")

    # 2) 三张新表兜底（幂等）
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS house_memberships (
            id VARCHAR(36) PRIMARY KEY,
            house_id VARCHAR(36) NOT NULL REFERENCES houses (id) ON DELETE CASCADE,
            user_id VARCHAR(36) NOT NULL REFERENCES users (id) ON DELETE CASCADE,
            role VARCHAR(20) NOT NULL,
            display_name VARCHAR(50),
            joined_at DATETIME NOT NULL
        )
        """
    )
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_membership ON house_memberships (house_id, user_id)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS house_invites (
            id VARCHAR(36) PRIMARY KEY,
            code VARCHAR(4) NOT NULL,
            house_id VARCHAR(36) NOT NULL REFERENCES houses (id) ON DELETE CASCADE,
            role VARCHAR(20) NOT NULL,
            expires_at DATETIME NOT NULL,
            max_uses INTEGER NOT NULL DEFAULT 1,
            used_count INTEGER NOT NULL DEFAULT 0,
            used_at DATETIME,
            used_by VARCHAR(36),
            created_by VARCHAR(36) NOT NULL,
            revoked BOOLEAN NOT NULL DEFAULT 0,
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS uq_house_invites_code ON house_invites (code)")
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS house_activity_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            house_id VARCHAR(36) NOT NULL REFERENCES houses (id) ON DELETE CASCADE,
            user_id VARCHAR(36) NOT NULL,
            action VARCHAR(30) NOT NULL,
            target_type VARCHAR(20) NOT NULL,
            target_id VARCHAR(36),
            target_name VARCHAR(200) NOT NULL,
            summary TEXT NOT NULL,
            meta TEXT,
            is_undo BOOLEAN NOT NULL DEFAULT 0,
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_activity_house_time "
        "ON house_activity_logs (house_id, created_at)"
    )

    # 3) owner membership 幂等回填：owner_id 优先，否则取唯一用户
    houses = conn.execute("SELECT id, owner_id FROM houses").fetchall()
    user_ids = [row[0] for row in conn.execute("SELECT id FROM users").fetchall()]
    fallback_user = user_ids[0] if len(user_ids) == 1 else None
    for house_id, owner_id in houses:
        user_id = owner_id or fallback_user
        if not user_id:
            continue
        conn.execute(
            "INSERT OR IGNORE INTO house_memberships (id, house_id, user_id, role, joined_at) "
            "VALUES (?, ?, ?, 'owner', ?)",
            (
                str(uuid4()),
                house_id,
                user_id,
                datetime.now(timezone.utc).replace(tzinfo=None).isoformat(sep=" "),
            ),
        )

    # 4) 断言：每个 house 至少一条 owner membership，否则中止升级
    orphan = conn.execute(
        """
        SELECT h.id FROM houses h WHERE NOT EXISTS (
            SELECT 1 FROM house_memberships m
            WHERE m.house_id = h.id AND m.role = 'owner'
        )
        """
    ).fetchall()
    if orphan:
        raise RuntimeError(
            f"[migrate] v6 回填失败：{len(orphan)} 个家庭无 owner membership，中止升级 "
            f"(house_ids={[r[0] for r in orphan]})——请从备份恢复后排查用户数据"
        )


def _v7_user_avatar(conn) -> None:
    """v7: users 增加 avatar_file（服务端头像文件名，指向 images 三档）。

    幂等 ALTER；新增字段、旧字段保留，半升级期旧 App 不受影响。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(users)").fetchall()}
    if "avatar_file" not in cols:
        conn.execute("ALTER TABLE users ADD COLUMN avatar_file VARCHAR(200)")


def _v7_house_ai_config(conn) -> None:
    """v7: 家庭 AI 配置单表 JSON blob（Key 只落此表，不进 export 包）。

    config_json 存 providers(含 api_key)/models/默认模型；house_id 主键天然一户一行。
    IF NOT EXISTS 幂等：新装库 create_all 已建（B 组模型），此处兜底旧库升级。
    """
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS house_ai_config (
            house_id VARCHAR(36) PRIMARY KEY REFERENCES houses (id) ON DELETE CASCADE,
            config_json TEXT NOT NULL DEFAULT '{}',
            updated_at DATETIME NOT NULL,
            updated_by VARCHAR(36)
        )
        """
    )


def _v8_items_tracking_mode(conn) -> None:
    """v8: items 增加 tracking_mode（qty / serial，默认 qty）。

    幂等 ALTER + NOT NULL DEFAULT 'qty'：SQLite 对既有行自动回填 'qty'，
    无行为变化（v1.11.0 §3.1「migration v8 对所有既有行回填 qty」）。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(items)").fetchall()}
    if "tracking_mode" not in cols:
        conn.execute(
            "ALTER TABLE items ADD COLUMN tracking_mode VARCHAR(20) NOT NULL DEFAULT 'qty'"
        )


def _v8_house_collaboration(conn) -> None:
    """v8: 家庭协作增强——分工盘点（A 组）+ 借出归还（B 组）共 6 张新表。

    列类型与 models.py 保持一致：时间点 DATETIME(naive UTC)、日历日期 due_date
    为 VARCHAR(10) YYYY-MM-DD（不做时区换算）。
    幂等 IF NOT EXISTS：新装库 create_all 已建（模型注册），此处兜底旧库升级。
    删除语义：item_id / space_id 不带 FK（删除不销毁历史，业务规则见 S2）。
    """
    # A 组 · 分工盘点：inventory_sessions / inventory_assignments / inventory_checks
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS inventory_sessions (
            id VARCHAR(36) PRIMARY KEY,
            house_id VARCHAR(36) NOT NULL REFERENCES houses (id) ON DELETE CASCADE,
            space_id VARCHAR(36) NOT NULL,
            title VARCHAR(200) NOT NULL,
            status VARCHAR(20) NOT NULL DEFAULT 'active',
            due_date VARCHAR(10),
            created_by VARCHAR(36) NOT NULL,
            created_at DATETIME NOT NULL,
            closed_by VARCHAR(36),
            closed_at DATETIME,
            note TEXT
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_inv_sessions_house_status "
        "ON inventory_sessions (house_id, status)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_inv_sessions_house_space_status "
        "ON inventory_sessions (house_id, space_id, status)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS inventory_assignments (
            id VARCHAR(36) PRIMARY KEY,
            session_id VARCHAR(36) NOT NULL REFERENCES inventory_sessions (id) ON DELETE CASCADE,
            house_id VARCHAR(36) NOT NULL,
            assignee_user_id VARCHAR(36) NOT NULL,
            space_id VARCHAR(36) NOT NULL,
            expected_item_ids TEXT NOT NULL,
            total_count INTEGER NOT NULL DEFAULT 0,
            found_count INTEGER NOT NULL DEFAULT 0,
            missing_count INTEGER NOT NULL DEFAULT 0,
            skipped_count INTEGER NOT NULL DEFAULT 0,
            status VARCHAR(20) NOT NULL DEFAULT 'pending',
            started_at DATETIME,
            completed_at DATETIME
        )
        """
    )
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_inv_assignment "
        "ON inventory_assignments (session_id, assignee_user_id, space_id)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_inv_assignment_session "
        "ON inventory_assignments (session_id)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS inventory_checks (
            id VARCHAR(36) PRIMARY KEY,
            assignment_id VARCHAR(36) NOT NULL REFERENCES inventory_assignments (id) ON DELETE CASCADE,
            session_id VARCHAR(36) NOT NULL,
            item_id VARCHAR(36) NOT NULL,
            result VARCHAR(20) NOT NULL,
            checked_by VARCHAR(36) NOT NULL,
            checked_at DATETIME NOT NULL,
            note TEXT
        )
        """
    )
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_inv_check "
        "ON inventory_checks (assignment_id, item_id)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_inv_check_assignment "
        "ON inventory_checks (assignment_id)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_inv_check_item "
        "ON inventory_checks (item_id)"
    )

    # B 组 · 借出归还：item_loans / loan_lines / loan_events
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS item_loans (
            id VARCHAR(36) PRIMARY KEY,
            house_id VARCHAR(36) NOT NULL,
            item_id VARCHAR(36) NOT NULL,
            borrower_user_id VARCHAR(36),
            borrower_name_snapshot VARCHAR(100) NOT NULL,
            quantity INTEGER NOT NULL,
            returned_quantity INTEGER NOT NULL DEFAULT 0,
            loaned_at DATETIME NOT NULL,
            due_date VARCHAR(10),
            returned_at DATETIME,
            loaned_by VARCHAR(36) NOT NULL,
            status VARCHAR(20) NOT NULL DEFAULT 'active',
            note TEXT
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_loans_house_status_due "
        "ON item_loans (house_id, status, due_date)"
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_loans_borrower_status "
        "ON item_loans (borrower_user_id, status)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS loan_lines (
            id VARCHAR(36) PRIMARY KEY,
            loan_id VARCHAR(36) NOT NULL REFERENCES item_loans (id) ON DELETE CASCADE,
            item_id VARCHAR(36) NOT NULL,
            quantity INTEGER NOT NULL,
            returned_quantity INTEGER NOT NULL DEFAULT 0,
            status VARCHAR(20) NOT NULL DEFAULT 'active',
            returned_at DATETIME,
            returned_by VARCHAR(36),
            note TEXT
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_loan_lines_loan "
        "ON loan_lines (loan_id)"
    )
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS loan_events (
            id VARCHAR(36) PRIMARY KEY,
            loan_id VARCHAR(36) NOT NULL REFERENCES item_loans (id) ON DELETE CASCADE,
            line_id VARCHAR(36),
            event_type VARCHAR(20) NOT NULL,
            actor_user_id VARCHAR(36) NOT NULL,
            quantity INTEGER NOT NULL DEFAULT 0,
            note TEXT,
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute(
        "CREATE INDEX IF NOT EXISTS idx_loan_events_loan "
        "ON loan_events (loan_id)"
    )


def _v9_ai_daily_quota(conn) -> None:
    """v9: 家庭 AI 每日配额（v1.11.8 D2）——ai_daily_usage 用量表 + house_ai_config.ai_daily_quota 列。

    幂等：新装库 create_all 已建（模型注册），此处兜底旧库升级。
    列类型与 models.py 一致：day VARCHAR(10) YYYY-MM-DD（客户端本地自然日，缺省 UTC）。
    配额语义：NULL=环境变量 AI_DAILY_QUOTA 默认；0=不限；>0=上限。
    """
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS ai_daily_usage (
            id VARCHAR(36) PRIMARY KEY,
            house_id VARCHAR(36) NOT NULL REFERENCES houses (id) ON DELETE CASCADE,
            day VARCHAR(10) NOT NULL,
            used INTEGER NOT NULL DEFAULT 0
        )
        """
    )
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_ai_usage_house_day "
        "ON ai_daily_usage (house_id, day)"
    )
    cols = {row[1] for row in conn.execute("PRAGMA table_info(house_ai_config)").fetchall()}
    if "ai_daily_quota" not in cols:
        conn.execute("ALTER TABLE house_ai_config ADD COLUMN ai_daily_quota INTEGER")


def _v10_item_documents(conn) -> None:
    """v10: 物品文档附件表（原样直存的元数据；文件落 DATA_DIR/documents）。

    幂等：新装库 create_all 已建（模型注册），此处兜底旧库升级。
    item_id 不建 FK（同 quantity_logs）：软删/删空间保留附件，仅永久删除时手动清。
    """
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS item_documents (
            id VARCHAR(36) PRIMARY KEY,
            item_id VARCHAR(36) NOT NULL,
            house_id VARCHAR(36) NOT NULL,
            filename VARCHAR(200) NOT NULL,
            original_name VARCHAR(255) NOT NULL,
            display_name VARCHAR(100),
            mime VARCHAR(100) NOT NULL,
            size INTEGER NOT NULL,
            uploaded_by VARCHAR(36) NOT NULL,
            created_at DATETIME NOT NULL
        )
        """
    )
    conn.execute("CREATE INDEX IF NOT EXISTS idx_item_docs_item ON item_documents (item_id)")
    conn.execute("CREATE INDEX IF NOT EXISTS idx_item_docs_house ON item_documents (house_id)")


def _v10_spaces_box(conn) -> None:
    """v10: spaces 加搬家箱双字段（is_box 回填 0，box_no 可空）。

    箱号是人类可读标签（如 BX-7K2M），冲突容忍、不建唯一约束——与短码的
    (house_id, short_code) 唯一索引语义不同（短码冲突走 reset_short_codes 清空）。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(spaces)").fetchall()}
    if "is_box" not in cols:
        conn.execute("ALTER TABLE spaces ADD COLUMN is_box INTEGER NOT NULL DEFAULT 0")
    if "box_no" not in cols:
        conn.execute("ALTER TABLE spaces ADD COLUMN box_no VARCHAR(16)")


def _v10_house_barcode_config(conn) -> None:
    """v10: 家庭公用扫码源配置表（Key 只落此表，不进 export）。"""
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS house_barcode_config (
            house_id VARCHAR(36) PRIMARY KEY REFERENCES houses (id) ON DELETE CASCADE,
            config_json TEXT NOT NULL DEFAULT '{}',
            updated_at DATETIME NOT NULL,
            updated_by VARCHAR(36)
        )
        """
    )


def _v11_ai_family_tz(conn) -> None:
    """v11: 家庭 AI 配额可信日界时区（P2-5，v1.13.0）。

    house_ai_config.tz_offset_minutes INTEGER NULL——NULL=跟随客户端请求偏移（B9 旧客户端兼容）；
    正值=UTC+（东八区 480），范围 -840..840；屋主写、成员只读（B11）。
    挂本表（Key 只落此表的家庭 AI 配置表），不进 config_json blob、不进 export 导出包。
    幂等：新装库 create_all 已建（模型注册），此处兜底旧库升级。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(house_ai_config)").fetchall()}
    if "tz_offset_minutes" not in cols:
        conn.execute("ALTER TABLE house_ai_config ADD COLUMN tz_offset_minutes INTEGER")


def _m12_deleted_at(conn) -> None:
    """v12 M1: items.deleted_at 列（软删时间，NULL=未删）。

    与 updated_at 解耦：软删/恢复仅写 deleted_at、不动 updated_at（§10.1-4 CAS 安全）。
    幂等：新装库 create_all 已建（模型注册），此处兜底旧库升级。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(items)").fetchall()}
    if "deleted_at" not in cols:
        conn.execute("ALTER TABLE items ADD COLUMN deleted_at DATETIME")


def _m12_actor_id(conn) -> None:
    """v12 M2: quantity_logs.actor_id 列（流水实际操作者，历史行为 NULL 兼容）。

    幂等：新装库 create_all 已建（模型注册），此处兜底旧库升级。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(quantity_logs)").fetchall()}
    if "actor_id" not in cols:
        conn.execute("ALTER TABLE quantity_logs ADD COLUMN actor_id VARCHAR(36)")


def _m12_is_default(conn) -> None:
    """v12 M3: house_memberships.is_default 列 + 从 houses.is_default 回填。

    原 houses.is_default 是家庭级标记，多账号共属一家庭时共享歧义；迁到 membership
    成用户-家庭级。双读兼容一版：读 membership.is_default 优先、回退 houses.is_default。
    回填（幂等）：houses.is_default=1 的 house 的 owner membership 置 is_default=1。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(house_memberships)").fetchall()}
    if "is_default" not in cols:
        conn.execute(
            "ALTER TABLE house_memberships ADD COLUMN is_default INTEGER NOT NULL DEFAULT 0"
        )
    conn.execute(
        """
        UPDATE house_memberships
        SET is_default = 1
        WHERE role = 'owner'
          AND house_id IN (SELECT id FROM houses WHERE is_default = 1)
          AND is_default = 0
        """
    )


def _m12_price_cents(conn) -> None:
    """v12 M4: items.price 浮点(元) → 整数(分) 回填 + currency 列。

    SQLite 无法 ALTER 列类型，故不重建表——保留列值、把旧浮点「元」值 ×100
    四舍五入转整数「分」（SQLite 动态类型，SQLAlchemy Integer 读值时 int 转换）。
    新装库 create_all 已按新模型建 Integer 列（无数据，回填零行）。
    幂等：typeof(price) 仅匹配 real/text（旧元浮点）；已转整数的行（integer）不再乘。
    """
    cols = {row[1] for row in conn.execute("PRAGMA table_info(items)").fetchall()}
    if "currency" not in cols:
        conn.execute("ALTER TABLE items ADD COLUMN currency VARCHAR(8)")
    conn.execute(
        "UPDATE items SET price = CAST(ROUND(price * 100) AS INTEGER) "
        "WHERE price IS NOT NULL AND typeof(price) IN ('real', 'text')"
    )


def run_migrations() -> list[str]:
    logs: list[str] = []
    # P2-9（v1.13.0 C 批）：备份必须在 create_all 之前（B7 强化）。
    # create_all 只按最新模型补缺失表，不改旧表已有列；但若先 create_all 再备份，
    # 新建表（如 v10/v11 表）可能已在备份前建出，备份不再代表「迁移前」的 v10 状态。
    # 故先读 current → 需要迁移且已有数据则备份 → 再 create_all → 应用步骤。
    conn = sqlite3.connect(DB_PATH)
    try:
        current = conn.execute("PRAGMA user_version").fetchone()[0]
        if current > SCHEMA_VERSION:
            raise RuntimeError(
                f"数据库版本 v{current} 高于服务端支持的 v{SCHEMA_VERSION}，请升级服务端后再启动"
            )
        tables = {
            r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()
        }
        # v1.13.8 第 4 项：版本过高拒绝启动；user_version=0 但已有表也先备份
        if (0 < current < SCHEMA_VERSION) or (current == 0 and tables):
            bak = _backup(DB_PATH, SCHEMA_VERSION)
            if bak:
                logs.append(f"[migrate] backup -> {bak}")
    finally:
        conn.close()

    Base.metadata.create_all(bind=engine)

    # T404：版本步骤 + PRAGMA user_version 置于单个 BEGIN IMMEDIATE 事务，失败整体回滚
    conn = sqlite3.connect(DB_PATH, isolation_level=None)
    try:
        current = conn.execute("PRAGMA user_version").fetchone()[0]
        if current > SCHEMA_VERSION:
            raise RuntimeError(
                f"数据库版本 v{current} 高于服务端支持的 v{SCHEMA_VERSION}，请升级服务端后再启动"
            )
        if current < SCHEMA_VERSION:
            steps = _migrations()
            conn.execute("BEGIN IMMEDIATE")
            try:
                for version in sorted(steps):
                    if current < version <= SCHEMA_VERSION:
                        for fn in steps[version]:
                            fn(conn)
                            logs.append(f"[migrate] applied v{version}: {fn.__name__}")
                conn.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
                conn.commit()
                logs.append(f"[migrate] schema_version -> {SCHEMA_VERSION}")
            except Exception:
                conn.rollback()
                raise
        else:
            logs.append(f"[migrate] up to date (v{current})")
    finally:
        conn.close()
    for line in logs:
        print(line, flush=True)
    return logs
