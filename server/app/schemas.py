"""Pydantic 请求/响应模型。

v1.10.0 时间规范化 C2：
- 时间点字段（created_at/updated_at/joined_at/expires_at/used_at）统一输出 ISO 8601 UTC Z；
- 日历日期字段（production_date/expire_date/opened_date/purchase_date）保持原样，不参与时区换算；
- 输入模型（ItemIn 等）不动，沿用原有 datetime 解析。
"""
import math
from datetime import date, datetime
from typing import Annotated, Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, PlainSerializer, field_validator

from .money import to_yuan
from .timeutil import to_iso_z

# 时间点：写入阶段不做任何转换，只在 JSON 序列化阶段补 Z（naive UTC 按 UTC 解释）
InstantDT = Annotated[datetime, PlainSerializer(to_iso_z, return_type=str, when_used="json")]
OptionalInstantDT = Annotated[
    Optional[datetime], PlainSerializer(to_iso_z, return_type=Optional[str], when_used="json")
]


class ORMModel(BaseModel):
    model_config = ConfigDict(from_attributes=True)


# ---------- auth ----------

class RegisterIn(BaseModel):
    username: str
    password: str
    email: Optional[str] = None
    nickname: Optional[str] = None


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"


class PasswordChangeIn(BaseModel):
    """v1.13.6：自助改密请求体（v1.13.7：长度早拒，字节上限由 _validate_password 校验）。"""
    old_password: str
    new_password: str = Field(min_length=6)


class AvatarIn(BaseModel):
    """v7：头像引用已上传图片的原图文件名（<uuid>.webp）。"""
    original: str


class NicknameIn(BaseModel):
    """v1.13.13 第 4 项：自助改昵称（去首尾空白后 1~40 字）。"""

    nickname: str


class DeleteAccountIn(BaseModel):
    """v1.13.13 第 4 项：注销账号——登录密码二次确认。"""

    password: str


class UserOut(ORMModel):
    id: str
    username: str
    email: Optional[str] = None
    nickname: Optional[str] = None
    avatar_file: Optional[str] = None  # v7 服务端头像，NULL=回退首字母
    created_at: InstantDT


# ---------- houses ----------

class HouseIn(BaseModel):
    name: str
    is_default: bool = False


class HouseOut(ORMModel):
    id: str
    name: str
    is_default: bool
    created_at: InstantDT
    updated_at: InstantDT
    # v6 家庭共享：角色/成员数/头像堆叠（首字符数组，App 免二次请求）
    my_role: Optional[str] = None
    member_count: int = 0
    member_avatars: list[str] = []
    # v7 头像堆叠：与 member_avatars 同序的 avatar_file 列表（NULL 项为空串，App 回退首字母）
    member_avatar_files: list[str] = []


# ---------- v6 家庭共享 ----------

class AuthStatusOut(BaseModel):
    initialized: bool


class JoinIn(BaseModel):
    """邀请码注册（决策 2）：建号 + 入家庭一步完成，成功即返回 token。"""

    invite_code: str
    username: str
    password: str
    nickname: Optional[str] = None


class JoinHouseIn(BaseModel):
    """已登录用户凭邀请码加入已有家庭（验收 14）。"""

    invite_code: str


class MemberOut(ORMModel):
    user_id: str
    username: str
    nickname: Optional[str] = None
    display_name: Optional[str] = None
    role: str
    avatar_file: Optional[str] = None  # v7 服务端头像
    joined_at: InstantDT


class MemberPatchIn(BaseModel):
    role: Optional[str] = None  # editor / viewer（owner 不可变更目标为 owner 或自己）
    display_name: Optional[str] = None


class TransferOwnerIn(BaseModel):
    """v1.9.1：owner 转移——目标成员 + owner 登录密码二次确认。"""
    user_id: str
    password: str


class InviteIn(BaseModel):
    role: str = "editor"  # editor / viewer
    # v1.15.0 P1-3：留空取服务端默认（TIDY_INVITE_DEFAULT_HOURS，默认 72h）
    expires_hours: Optional[int] = None
    max_uses: int = 1


class InviteOut(ORMModel):
    id: str
    code: str
    role: str
    expires_at: InstantDT
    max_uses: int
    used_count: int
    used_at: OptionalInstantDT = None  # 已加入回执（屋主可见"谁用了码"）
    used_by: Optional[str] = None
    revoked: bool
    created_at: InstantDT


class ActivityDeleteIn(BaseModel):
    """v1.13.6：家庭动态 owner-only 删除请求体（ids 或 all=true 二选一）。"""
    ids: list[int] | None = None
    all: bool = False


class ActivityLogOut(ORMModel):
    id: int
    house_id: str
    user_id: str
    action: str
    target_type: str
    target_id: Optional[str] = None
    target_name: str
    summary: str
    meta: Optional[str] = None
    is_undo: bool
    created_at: InstantDT


# ---------- spaces ----------

# v1.13.12 第 13 项：空间 / 属性 / 通知三类 type 枚举白名单（非法值由 Pydantic 直接 422）。
# 空间白名单含特殊空间（pending/trash/recycle）：路由层仍以 400「不能手动创建特殊空间」
# 拒绝手工创建，业务语义不变（先白名单 422、再业务 400）；models.Space.REGULAR_TYPES 与之对齐。
SpaceType = Literal["room", "container", "sub_container", "pending", "trash", "recycle"]
AttributeType = Literal[
    "text", "number", "date", "select", "multi_select", "duration", "link"
]


class SpaceIn(BaseModel):
    house_id: str
    name: str
    icon: Optional[str] = None
    image_file: Optional[str] = None
    parent_id: Optional[str] = None
    type: SpaceType = "container"
    position: Optional[str] = None
    default_category_id: Optional[str] = None
    # v10 搬家箱：is_box 标记 + box_no 人类可读箱号
    is_box: bool = False
    box_no: Optional[str] = None


class SpaceOut(ORMModel):
    id: str
    house_id: str
    name: str
    icon: Optional[str] = None
    image_file: Optional[str] = None
    parent_id: Optional[str] = None
    type: str
    position: Optional[str] = None
    default_category_id: Optional[str] = None
    short_code: Optional[str] = None  # v5 扫码短码（服务端 bind-code 管理，客户端只读）
    is_box: bool = False  # v10 搬家箱标记
    box_no: Optional[str] = None  # v10 箱号（可空）
    created_at: InstantDT
    updated_at: InstantDT


# ---------- items ----------

class ItemIn(BaseModel):
    # v1.13.8 第 9 项 9.2：入库字段闸——负库存/负价/NaN/Inf/超长名称一律 422，
    # 防止一件坏数据让整户列表加载失败（所有创建/编辑/聊天直存统一过此模型）
    # id 可选：客户端生成 uuid 时传入；不传服务端生成
    id: Optional[str] = None
    house_id: str
    space_id: str
    name: str = Field(min_length=1, max_length=200)
    quantity: int = Field(default=1, ge=0, le=1_000_000)
    unit: str = Field(default="个", max_length=20)
    price: Optional[float] = Field(default=None, ge=0, le=1_000_000_000)
    # v12 M4：币种代码（ISO 4217），未传时创建落 CNY、编辑保持原值
    currency: Optional[str] = Field(default=None, max_length=8)
    production_date: Optional[datetime] = None
    shelf_life: Optional[int] = None
    expire_date: Optional[datetime] = None
    category: Optional[str] = None
    category_id: Optional[str] = None
    subcategory_id: Optional[str] = None
    tags: Optional[str] = None
    image_file: Optional[str] = None
    note: Optional[str] = None
    custom_attributes: Optional[str] = None
    barcode: Optional[str] = None
    brand: Optional[str] = None
    color: Optional[str] = None
    min_stock: Optional[int] = Field(default=None, ge=0, le=1_000_000)
    storage_method: Optional[str] = Field(default=None, max_length=100)
    opened_date: Optional[datetime] = None
    purchase_date: Optional[datetime] = None
    warranty_months: Optional[int] = Field(default=None, ge=0, le=1200)
    tracking_mode: Optional[str] = None  # v8：qty/serial，默认 qty（A6）
    creator_id: Optional[str] = None
    updated_at: Optional[datetime] = None  # last-write-wins 判新


    @field_validator("name")
    @classmethod
    def _strip_name(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("名称不能为空")
        return v

    @field_validator("price")
    @classmethod
    def _finite_price(cls, v: Optional[float]) -> Optional[float]:
        if v is not None and not math.isfinite(v):
            raise ValueError("价格必须是有限数值")
        return v

class ItemOut(ORMModel):
    id: str
    house_id: str
    space_id: str
    # v3 回收站原位置记忆（服务端管理，客户端只读）
    original_space_id: Optional[str] = None
    original_house_id: Optional[str] = None
    name: str
    quantity: int
    unit: str
    price: Optional[float] = None
    currency: Optional[str] = None
    production_date: Optional[datetime] = None
    shelf_life: Optional[int] = None
    expire_date: Optional[datetime] = None
    category: Optional[str] = None
    category_id: Optional[str] = None
    subcategory_id: Optional[str] = None
    tags: Optional[str] = None
    image_file: Optional[str] = None
    note: Optional[str] = None
    custom_attributes: Optional[str] = None
    barcode: Optional[str] = None
    brand: Optional[str] = None
    color: Optional[str] = None
    min_stock: Optional[int] = None
    storage_method: Optional[str] = None
    opened_date: Optional[datetime] = None
    purchase_date: Optional[datetime] = None
    warranty_months: Optional[int] = None
    tracking_mode: str = "qty"  # v8：qty/serial
    short_code: Optional[str] = None  # v5 扫码短码（服务端 bind-code 管理，客户端只读）
    creator_id: str
    modifier_id: Optional[str] = None
    created_at: InstantDT
    updated_at: InstantDT

    @field_validator("price", mode="before")
    @classmethod
    def _cents_to_yuan(cls, v):
        """v12 M4：ORM 存整数分，API 对外仍以元浮点表示（/100 往返保真，§10.1-3）。"""
        return to_yuan(v)


class QuantityIn(BaseModel):
    delta: int
    # v1.13.12 第 11 项：manual/scan/barcode/ai/import/loan，非法值 422
    source: Optional[str] = "manual"


class QuantityLogOut(ORMModel):
    id: str
    item_id: str
    delta: int
    before: int
    after: int
    source: str
    created_at: InstantDT


class ConsumptionDayOut(ORMModel):
    date: str  # YYYY-MM-DD（本地时区）
    consumed: int  # 当日消耗数量（-delta 之和）
    changes: int  # 当日消耗次数


class MoveIn(BaseModel):
    space_id: str
    house_id: Optional[str] = None


# ---------- v1.13.10 第 12 项：分类历史数据批量修复 ----------

class FixCategoryIn(BaseModel):
    item_id: str
    category_id: str


class FixMissingCategoriesOut(BaseModel):
    fixed: int


# ---------- v7 家庭 AI 配置 ----------

class AiConfigIn(BaseModel):
    """家庭 AI 配置写入：结构沿用 App AiProvider/AiModel.toJson（snake_case）。

    providers/models 为完整 list[dict]；api_key 为 "******" 占位时不覆盖原值。
    ai_daily_quota：家庭 AI 每日配额上限（次/客户端本地自然日，缺省 UTC）；None=不改（用环境变量
    AI_DAILY_QUOTA 默认）、0=不限、>0=上限。v1.11.8 D2。
    """
    providers: list[dict]
    models: list[dict]
    default_chat_model_id: str = ""
    default_vision_model_id: str = ""
    ai_daily_quota: Optional[int] = Field(None, ge=0, le=100000)
    # v11（P2-5）：家庭可信配额日界时区。None=不改（保留现值）；0=UTC；正=UTC+（东八区 480）；
    # 落库后为 NULL=跟随客户端请求偏移（B9 旧客户端兼容），屋主写、成员只读（B11）。
    family_tz_offset_minutes: Optional[int] = Field(None, ge=-840, le=840)
    # v1.13.0 C 批（P2-5）：重置旗标——true 时把家庭时区清回 NULL（跟随客户端请求偏移）。
    # 因「None=不改」无法表达「显式清空」，故用独立布尔；旧客户端不传 → False，行为不变（B9）。
    reset_family_tz_offset: bool = False


class AiConfigOut(BaseModel):
    house_id: str
    is_owner: bool
    providers: list[dict]  # 脱敏：api_key 换成 "******"（有值）或 ""（无值）；base_url/headers 仅 owner 可见
    models: list[dict]
    default_chat_model_id: str = ""
    default_vision_model_id: str = ""
    updated_at: OptionalInstantDT = None
    # v1.11.8 D2：配额上限（None=默认环境变量）+ 今日已用（客户端本地自然日，缺省 UTC），供客户端显示剩余
    ai_daily_quota: Optional[int] = None
    ai_daily_used: int = 0
    # v11（P2-5）：家庭可信时区回显（None=跟随客户端请求偏移），供屋主设置器显示、成员只读
    family_tz_offset_minutes: Optional[int] = None
    # v1.15.0 E-12：生效上限（ai_daily_quota 为空时按服务端默认解析）；仅数字，
    # 供客户端展示「今日已用 / 上限」与超预算软提醒。0 = 不限
    ai_daily_effective_quota: int = 0


class AiTestIn(BaseModel):
    provider_id: str
    model_id: str  # 上游模型名（modelId）


class AiTestOut(BaseModel):
    ok: bool
    message: str


class AiProxyIn(BaseModel):
    # v1.13.8 第 9 项 9.3：字段白名单（ignore 未知字段，阻断 stream/tools/n 等绕过配额的透传）
    model_config = ConfigDict(extra="ignore")

    house_id: str
    model: str = Field(max_length=100)  # 上游模型名，按 config.models[].model_id 匹配 provider
    messages: list[dict] = Field(max_length=100)
    temperature: Optional[float] = Field(default=None, ge=0, le=2)
    max_tokens: Optional[int] = Field(default=None, ge=1, le=8192)
    # v1.12.1：客户端本地时区偏移（东八区=480），用于家庭 AI 日配额本地日界；
    # 缺省 0 = UTC 自然日（旧客户端兼容）。转发上游前会显式剔除本字段。
    tz_offset_minutes: int = Field(0, ge=-840, le=840)


class MoveHouseIn(BaseModel):
    house_id: str


class MoveHouseOut(BaseModel):
    spaces: int
    items: int
    reset_short_codes: int = 0  # F1：因与目标家庭冲突被清空的短码数（向后兼容）


class BindCodeIn(BaseModel):
    """v5 扫码短码绑定：code 可空——不传即服务端随机发码（打印空白标签场景）。"""

    code: Optional[str] = None


class BindCodeOut(BaseModel):
    code: str


class BoxNoOut(BaseModel):
    """v1.12.0 D-2：搬家箱号（独立命名空间，软避让、不建唯一索引）。"""
    box_no: str


class ResolveCodeOut(BaseModel):
    type: Optional[str] = None  # 'space' / 'item' / None（未绑定或格式不对）
    id: Optional[str] = None
    house_id: Optional[str] = None


class ItemAttributeIn(BaseModel):
    attribute_id: str
    value: Optional[str] = None


class AttributesReplaceIn(BaseModel):
    attributes: list[ItemAttributeIn]


class ItemAttributeOut(ORMModel):
    item_id: str
    attribute_id: str
    value: Optional[str] = None


# ---------- categories / subcategories / tags / attributes ----------

class CategoryIn(BaseModel):
    name: str
    icon: Optional[str] = None
    description: Optional[str] = None
    sort_order: int = 0


class SubcategoryIn(BaseModel):
    category_id: str
    name: str
    sort_order: int = 0


class TagIn(BaseModel):
    name: str
    sort_order: int = 0


class AttributeIn(BaseModel):
    name: str
    type: AttributeType = "text"
    hint: Optional[str] = None
    options: Optional[str] = None
    required: bool = False
    sort_order: int = 0


class AttributeOut(ORMModel):
    id: str
    name: str
    type: str
    hint: Optional[str] = None
    options: Optional[str] = None
    required: bool
    sort_order: int
    created_at: InstantDT
    updated_at: InstantDT
    # v1.15.0 S4：属性影响数（携带该属性的物品数，服务端权威 count，供删除确认文案）
    used_count: int = 0


class CategoryOut(ORMModel):
    id: str
    name: str
    icon: Optional[str] = None
    description: Optional[str] = None
    sort_order: int
    created_at: InstantDT


class SubcategoryOut(ORMModel):
    id: str
    category_id: str
    name: str
    sort_order: int
    created_at: InstantDT


class TagOut(ORMModel):
    id: str
    name: str
    sort_order: int
    created_at: InstantDT


class BindIn(BaseModel):
    category_id: str
    attribute_ids: list[str]  # 整体替换该分类的属性绑定


# ---------- notifications ----------

# v1.13.12 第 4 项：通知创建入参加长度上限与类型白名单
# （此前 title/body/type 全无约束，可塞任意长度与任意类型文案）
# v1.13.14 第 9 项：保修到期 / 周期维护到期进同一套通知（客户端排程，服务端只管白名单）
NotificationType = Literal[
    "expire", "low_stock", "update", "loan_due", "warranty_due", "maintenance_due"
]


class NotificationIn(BaseModel):
    title: str = Field(..., min_length=1, max_length=120)
    body: str = Field(..., max_length=500)
    type: NotificationType = "expire"
    item_id: Optional[str] = None


class NotificationOut(ORMModel):
    id: str
    title: str
    body: str
    type: str
    item_id: Optional[str] = None
    is_read: bool
    created_at: InstantDT


# ---------- v8 inventory（分工盘点，A 组） ----------
# 时间口径：时间点走 InstantDT（naive UTC → ISO8601 Z）；due_date 为日历日期串 YYYY-MM-DD。

class InventorySessionIn(BaseModel):
    space_id: str
    title: str
    due_date: Optional[str] = None  # YYYY-MM-DD
    assignee_user_ids: list[str]  # 批量分派（>=1）；"自领"= 把自己 id 放进来
    note: Optional[str] = None


class InventorySessionOut(ORMModel):
    id: str
    house_id: str
    space_id: str
    title: str
    status: str
    due_date: Optional[str] = None
    created_by: str
    created_at: InstantDT
    closed_by: Optional[str] = None
    closed_at: OptionalInstantDT
    note: Optional[str] = None


class InventoryAssignmentOut(ORMModel):
    id: str
    session_id: str
    house_id: str
    assignee_user_id: str
    space_id: str
    expected_item_ids: str
    total_count: int
    found_count: int
    missing_count: int
    skipped_count: int
    status: str
    started_at: OptionalInstantDT
    completed_at: OptionalInstantDT


class InventorySessionProgress(BaseModel):
    """任务列表进度汇总：跨该任务全部分派的计数合计。"""

    total: int
    found: int
    missing: int
    skipped: int
    done: int  # 已完成的分派数
    assignees: int


class InventorySessionListItem(InventorySessionOut):
    progress: InventorySessionProgress


class InventoryCheckIn(BaseModel):
    item_id: str  # 客户端先 resolve-code，再带 item_id 进来（§2.2 B7）
    result: str  # present / missing / skipped
    note: Optional[str] = None


class InventoryCheckOut(ORMModel):
    id: str
    assignment_id: str
    session_id: str
    item_id: str
    result: str
    checked_by: str
    checked_at: InstantDT
    note: Optional[str] = None


# 快照清单项（客户端渲染用）：物品名 + 借出中标记（v7 C9）
class InventorySnapshotItemOut(BaseModel):
    item_id: str
    name: str
    quantity: int
    unit: str
    result: Optional[str] = None  # 已检查结果；未检查 None
    on_loan: bool = False  # v7 C9：借出中 → 建议 skipped，不占 found
    borrower_name: Optional[str] = None
    deleted: bool = False  # v7 C7：物理删除后快照保留、标失效行
    checked_note: Optional[str] = None
    checked_by: Optional[str] = None  # v1.13.13 第 8 项：核验人 user_id
    checked_by_name: Optional[str] = None  # v1.13.13 第 8 项：核验人显示名


class InventoryAssignmentDetailOut(BaseModel):
    assignment: InventoryAssignmentOut
    items: list[InventorySnapshotItemOut]


class InventorySessionDiffOut(BaseModel):
    session: InventorySessionOut
    first_inventory: bool
    previous_session: Optional[dict] = None  # {id,title,closed_at} 同空间最近 closed
    rows: list[dict]  # 差异行：item_id/name/result/on_loan/borrower_name/last_seen
    summary: dict  # {found,missing,skipped,total}


# ---------- v8 loans（借出归还，B 组） ----------


def _validate_due_date(value: Optional[str]) -> Optional[str]:
    """v1.13.10 第 11 项（M-12 切片）：due_date 必须是真实存在的日历日期。

    此前只有格式注释（YYYY-MM-DD），`2026-02-31` 能入库并在提醒计算里被静默钳制。
    空串/缺省不校验（旧客户端兼容），非法日历日期由 Pydantic 转 422。
    """
    if not value:
        return value
    try:
        date.fromisoformat(value)
    except ValueError:
        raise ValueError("到期日不存在")
    return value


class LoanCreateIn(BaseModel):
    item_id: str
    borrower_user_id: Optional[str] = None  # 家庭成员；与 borrower_name 二选一（B9）
    borrower_name: Optional[str] = None  # 外部借用人仅填名字
    quantity: int = 1
    due_date: Optional[str] = None  # YYYY-MM-DD（真实日历日期，非法值 422）
    note: Optional[str] = None

    @field_validator("due_date")
    @classmethod
    def _due_date_real(cls, v: Optional[str]) -> Optional[str]:
        return _validate_due_date(v)


class LoanOut(ORMModel):
    id: str
    house_id: str
    item_id: str
    item_name: Optional[str] = None  # 服务端 join 填充
    borrower_user_id: Optional[str] = None
    borrower_name_snapshot: str
    quantity: int
    returned_quantity: int
    loaned_at: InstantDT
    due_date: Optional[str] = None
    returned_at: OptionalInstantDT
    loaned_by: str
    status: str
    note: Optional[str] = None


class LoanLineOut(ORMModel):
    id: str
    loan_id: str
    item_id: str
    quantity: int
    returned_quantity: int
    status: str
    returned_at: OptionalInstantDT
    returned_by: Optional[str] = None
    note: Optional[str] = None


class LoanEventOut(ORMModel):
    id: str
    loan_id: str
    line_id: Optional[str] = None
    event_type: str
    actor_user_id: str
    quantity: int
    note: Optional[str] = None
    created_at: InstantDT


class LoanDetailOut(BaseModel):
    loan: LoanOut
    lines: list[LoanLineOut]
    events: list[LoanEventOut]


class LoanReturnIn(BaseModel):
    line_id: str
    quantity: int
    result: str  # returned / damaged / lost（v7 C8：按结果拆行）
    note: Optional[str] = None


class LoanExtendIn(BaseModel):
    due_date: str  # YYYY-MM-DD（真实日历日期，非法值 422）
    note: Optional[str] = None
    # v1.11.8 B1：客户端本地时区偏移（分钟，-840~840）——服务端据此算「今天」下限，
    # 否则 UTC 日期下限会让东八区用户在当地凌晨把「今天」延到 UTC 日期上被 400。
    # 默认 0：旧客户端不传时行为与 v1.11.7 完全一致（向后兼容）。
    tz_offset_minutes: int = Field(0, ge=-840, le=840)

    @field_validator("due_date")
    @classmethod
    def _due_date_real(cls, v: str) -> str:
        _validate_due_date(v)
        return v


class LoanCancelIn(BaseModel):
    note: Optional[str] = None


# ---------- v10 物品文档附件 ----------

class DocumentRenameIn(BaseModel):
    display_name: Optional[str] = None  # None 或空串 = 清除自定义名，回落 original_name


class DocumentOut(ORMModel):
    id: str
    item_id: str
    original_name: str
    display_name: Optional[str] = None
    mime: str
    size: int
    uploaded_by: str
    created_at: InstantDT


# ---------- v10 家庭公用扫码源 ----------

class BarcodeConfigIn(BaseModel):
    primary: str = "apizero"
    backup: str = "apizero-pro"
    intl_enabled: bool = True
    upc_enabled: bool = False
    keys: dict[str, str] = {}   # 源名 -> Key；值 "******" 表示不覆盖原值，"" 表示清空


class BarcodeConfigOut(BaseModel):
    house_id: str
    is_owner: bool
    primary: str
    backup: str
    intl_enabled: bool
    upc_enabled: bool
    keys: dict[str, str]          # 一律脱敏：有值 "******"，无值 ""
    has_key: dict[str, bool]
    configured: bool
    updated_at: OptionalInstantDT = None


class BarcodeConfigTestIn(BaseModel):
    barcode: str = "6901234567892"   # 自检用条码，缺省用样例码


class BarcodeConfigTestOut(BaseModel):
    ok: bool
    message: str


class BarcodeProxyIn(BaseModel):
    house_id: str
    barcode: str


class BarcodeProxyOut(BaseModel):
    barcode: str
    found: bool
    source: str = "none"
    name: Optional[str] = None
    brand: Optional[str] = None
    manufacturer: Optional[str] = None
    spec: Optional[str] = None
    price: Optional[float] = None
    category: Optional[str] = None
    description: Optional[str] = None
    image_url: Optional[str] = None
