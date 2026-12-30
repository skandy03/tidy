"""v1.15.1 E-8：结构化日志、请求 ID 与安全事件留痕。

- JSON 行日志：ts / level / logger / request_id / user_id / message + 结构化 extra
- 上下文变量由 HTTP 中间件设置，异步任务之间自动携带同一 request_id
- audit_event() 只记事件名与非敏感上下文，禁止把密码/token/API Key 写进日志
"""
import contextvars
import json
import logging
import os
import sys
from datetime import datetime, timezone

REQUEST_ID_HEADER = "X-Request-ID"
_LOG_FORMAT_FLAG = "_tidy_json_formatter"

_SENSITIVE_KEYS = frozenset({
    "password", "old_password", "new_password", "password_hash", "hashed_password",
    "token", "access_token", "refresh_token", "authorization", "secret", "secret_key",
    "api_key", "built_in_api_key", "jwt", "cookie", "set_cookie",
})
_RESERVED_RECORD_KEYS = frozenset({
    "name", "msg", "args", "levelname", "levelno", "pathname", "filename", "module",
    "exc_info", "exc_text", "stack_info", "lineno", "funcName", "created", "msecs",
    "relativeCreated", "thread", "threadName", "processName", "process", "taskName",
    "message", "asctime",
})

request_id_var = contextvars.ContextVar("tidy_request_id", default="-")
user_id_var = contextvars.ContextVar("tidy_user_id", default="-")


def valid_request_id(raw: str) -> bool:
    """只接受 1~64 位安全字符的调用方请求 ID，其余一律新生成。"""
    if not isinstance(raw, str) or not raw or len(raw) > 64:
        return False
    return all(c.isalnum() or c in "-_" for c in raw)


def sanitize(value, key: str = ""):
    """递归脱敏：敏感键直接替换为 ***，长文本截断，防日志膨胀与凭证泄露。"""
    if isinstance(key, str) and key.casefold() in _SENSITIVE_KEYS:
        return "***"
    if isinstance(value, dict):
        return {str(k): sanitize(v, str(k)) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [sanitize(v, key) for v in value]
    if isinstance(value, str):
        return value[:512] + "...[truncated]" if len(value) > 512 else value
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return str(value)[:512]


class JsonLogFormatter(logging.Formatter):
    """输出单行 JSON 日志；自动带入 request_id / user_id 与结构化 extra。"""

    def format(self, record: logging.LogRecord) -> str:
        data = {
            "ts": datetime.fromtimestamp(record.created, timezone.utc)
            .isoformat(timespec="milliseconds")
            .replace("+00:00", "Z"),
            "level": record.levelname,
            "logger": record.name,
            "request_id": getattr(record, "request_id", request_id_var.get()),
            "user_id": getattr(record, "user_id", user_id_var.get()),
            "message": record.getMessage(),
        }
        for key, value in vars(record).items():
            if (
                key in _RESERVED_RECORD_KEYS
                or key.startswith("_")
                or key in ("request_id", "user_id")
            ):
                continue
            data[key] = sanitize(value, key)
        if record.exc_info:
            data["exception"] = self.formatException(record.exc_info)
        return json.dumps(data, ensure_ascii=False, separators=(",", ":"), default=str)


def configure_logging() -> None:
    """幂等安装 JSON 日志格式；TIDY_LOG_FORMAT=text 可退回纯文本。"""
    root = logging.getLogger()
    fmt = (os.environ.get("TIDY_LOG_FORMAT") or "json").strip().lower()
    if fmt in ("text", "plain", "0", "false"):
        return
    if getattr(root, _LOG_FORMAT_FLAG, False):
        return
    formatter = JsonLogFormatter()
    has_stream = False
    for handler in root.handlers:
        if isinstance(handler, logging.StreamHandler) and not isinstance(handler, logging.FileHandler):
            handler.setFormatter(formatter)
            has_stream = True
    if not has_stream:
        handler = logging.StreamHandler(sys.stdout)
        handler.setFormatter(formatter)
        root.addHandler(handler)
    root.setLevel(logging.INFO)
    setattr(root, _LOG_FORMAT_FLAG, True)


def set_context(request_id: str, user_id: str = "-"):
    return (request_id_var.set(request_id), user_id_var.set(user_id))


def reset_context(tokens) -> None:
    for tok, var in zip(tokens, (request_id_var, user_id_var)):
        var.reset(tok)


def audit_event(event: str, **fields) -> None:
    """安全事件留痕（登录失败/改密/角色变更/Key 变更等），只输出脱敏字段。"""
    logging.getLogger("tidy.audit").info(
        event,
        extra={"event": event, **sanitize(fields)},
    )
