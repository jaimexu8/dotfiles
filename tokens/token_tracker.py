#!/usr/bin/env python3
"""Cross-machine token usage ledger hosted on diddy.

Collects local Claude Code and Antigravity/Omnigent logs, imports Cursor
dashboard CSV exports, and syncs/queries a central SQLite ledger on diddy
over SSH (via Tailscale from any network) or HTTPS (`tokens connect`), or
directly when running on diddy itself.
"""

import argparse
import csv
import glob
import hashlib
import hmac
import json
import os
import re
import secrets
import socket
import sqlite3
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from zoneinfo import ZoneInfo

DEFAULT_SERVER_HOST = os.environ.get("TOKEN_TRACKER_HOST", "diddy")
DEFAULT_SERVER_PORT = int(os.environ.get("TOKEN_TRACKER_PORT", "8787"))
SERVER_HOSTNAMES = {"diddy"}
DATA_DIR = Path(
    os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")
) / "token-tracker"
CACHE_DIR = Path(
    os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")
) / "token-tracker"
CONFIG_DIR = Path(
    os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")
) / "token-tracker"
DB_PATH = Path(os.environ.get("TOKEN_TRACKER_DB", DATA_DIR / "usage.db"))
FILE_STATE_PATH = CACHE_DIR / "file_state.json"
CLIENT_CONFIG_PATH = CONFIG_DIR / "client.json"
SERVER_TOKEN_PATH = CONFIG_DIR / "server_token"
REMOTE_SCRIPT = "~/.local/bin/token-tracker"

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS usage_events (
  provider TEXT NOT NULL,
  event_id TEXT NOT NULL,
  ts_utc TEXT NOT NULL,
  machine TEXT NOT NULL,
  session_id TEXT,
  model TEXT NOT NULL,
  source TEXT NOT NULL,
  input_tokens INTEGER NOT NULL DEFAULT 0,
  cache_read_tokens INTEGER NOT NULL DEFAULT 0,
  cache_write_tokens INTEGER NOT NULL DEFAULT 0,
  output_tokens INTEGER NOT NULL DEFAULT 0,
  thinking_tokens INTEGER NOT NULL DEFAULT 0,
  cost_usd REAL,
  PRIMARY KEY (provider, event_id)
);
CREATE INDEX IF NOT EXISTS idx_usage_ts ON usage_events(ts_utc);
CREATE INDEX IF NOT EXISTS idx_usage_provider_ts ON usage_events(provider, ts_utc);
CREATE INDEX IF NOT EXISTS idx_usage_machine_ts ON usage_events(machine, ts_utc);

CREATE TABLE IF NOT EXISTS sync_state (
  machine TEXT PRIMARY KEY,
  last_sync_utc TEXT NOT NULL,
  events_ingested INTEGER NOT NULL DEFAULT 0
);
"""


def local_tz_name() -> str:
    tz_env = os.environ.get("TOKEN_TRACKER_TZ") or os.environ.get("TZ")
    if tz_env:
        tz_env = tz_env.lstrip(":")
        try:
            ZoneInfo(tz_env)
            return tz_env
        except Exception:
            pass
    try:
        target = os.path.realpath("/etc/localtime")
        if "zoneinfo/" in target:
            cand = target.split("zoneinfo/", 1)[1]
            ZoneInfo(cand)
            return cand
    except Exception:
        pass
    if os.path.isfile("/etc/timezone"):
        try:
            cand = Path("/etc/timezone").read_text(encoding="utf-8").strip()
            ZoneInfo(cand)
            return cand
        except Exception:
            pass
    return "UTC"


def resolve_tz(tz_name: str | None = None):
    if tz_name:
        try:
            return ZoneInfo(tz_name)
        except Exception:
            pass
    try:
        return ZoneInfo(local_tz_name())
    except Exception:
        return datetime.now().astimezone().tzinfo or timezone.utc


def local_tz():
    return resolve_tz()


def raw_hostname() -> str:
    return socket.gethostname().split(".")[0]


def is_server_host() -> bool:
    if os.environ.get("TOKEN_TRACKER_LOCAL") == "1":
        return True
    role_file = CONFIG_DIR / "role"
    if role_file.is_file() and role_file.read_text(encoding="utf-8").strip() == "server":
        return True
    return raw_hostname().lower() in SERVER_HOSTNAMES


def machine_name() -> str:
    if os.environ.get("TOKEN_TRACKER_MACHINE"):
        return os.environ["TOKEN_TRACKER_MACHINE"].strip()
    name_file = CONFIG_DIR / "machine"
    if name_file.is_file():
        val = name_file.read_text(encoding="utf-8").strip()
        if val:
            return val
    h = raw_hostname().lower()
    if h == "zserver":
        return "moth"
    return h


def load_client_config() -> tuple[str | None, str | None]:
    url = os.environ.get("TOKEN_TRACKER_URL")
    token = os.environ.get("TOKEN_TRACKER_TOKEN")
    if CLIENT_CONFIG_PATH.is_file():
        try:
            data = json.loads(CLIENT_CONFIG_PATH.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                url = url or data.get("url")
                token = token or data.get("token")
        except Exception:
            pass
    if url:
        url = url.strip().rstrip("/")
    if token:
        token = token.strip()
    return url or None, token or None


def save_client_config(url: str, token: str) -> None:
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    tmp = CLIENT_CONFIG_PATH.with_suffix(".tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(
                {"url": url.strip().rstrip("/"), "token": token.strip()},
                fh,
                indent=2,
            )
            fh.write("\n")
        os.replace(tmp, CLIENT_CONFIG_PATH)
    except BaseException:
        if tmp.exists():
            tmp.unlink()
        raise


def ensure_server_token() -> str:
    env_tok = os.environ.get("TOKEN_TRACKER_SERVER_TOKEN")
    if env_tok and env_tok.strip():
        return env_tok.strip()
    if SERVER_TOKEN_PATH.is_file():
        val = SERVER_TOKEN_PATH.read_text(encoding="utf-8").strip()
        if val:
            return val
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    token = secrets.token_urlsafe(32)
    fd = os.open(str(SERVER_TOKEN_PATH), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(token + "\n")
    return token


def is_grok_bot_model(model: str | None) -> bool:
    return bool(model) and model.strip().lower().startswith("grok-bot")


def cursor_csv_provider_machine(model: str) -> tuple[str, str]:
    if is_grok_bot_model(model):
        return "grok-bot", "grok-bot"
    return "cursor", "cursor-cloud"


def reclassify_grok_bot_events(con: sqlite3.Connection) -> int:
    """Move grok-bot-* rows out of provider/machine cursor into grok-bot."""
    with con:
        con.execute(
            """
            DELETE FROM usage_events
            WHERE provider = 'cursor'
              AND lower(model) LIKE 'grok-bot%'
              AND EXISTS (
                SELECT 1 FROM usage_events AS u2
                WHERE u2.provider = 'grok-bot'
                  AND u2.event_id = usage_events.event_id
              )
            """
        )
        cur = con.execute(
            """
            UPDATE usage_events
            SET provider = 'grok-bot', machine = 'grok-bot'
            WHERE provider = 'cursor'
              AND lower(model) LIKE 'grok-bot%'
            """
        )
        return int(cur.rowcount or 0)


def open_db(path: Path = DB_PATH) -> sqlite3.Connection:
    path.parent.mkdir(parents=True, exist_ok=True)
    con = sqlite3.connect(str(path), timeout=15.0)
    con.execute("PRAGMA journal_mode=WAL")
    con.execute("PRAGMA busy_timeout=10000")
    con.executescript(SCHEMA_SQL)
    reclassify_grok_bot_events(con)
    return con


def normalize_ts_utc(raw: str | None) -> str | None:
    if not raw:
        return None
    s = raw.strip()
    if not s:
        return None
    s = s.replace("Z", "+00:00")
    try:
        dt = datetime.fromisoformat(s)
    except ValueError:
        for fmt in (
            "%Y-%m-%d %H:%M:%S",
            "%Y-%m-%d %H:%M",
            "%Y-%m-%d",
            "%m/%d/%Y %H:%M:%S",
            "%m/%d/%Y",
        ):
            try:
                dt = datetime.strptime(s, fmt)
                break
            except ValueError:
                continue
        else:
            return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    else:
        dt = dt.astimezone(timezone.utc)
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def file_sig(path: str) -> list[int]:
    st = os.stat(path)
    return [st.st_mtime_ns, st.st_size]


def load_file_state() -> dict[str, list[int]]:
    if not FILE_STATE_PATH.is_file():
        return {}
    try:
        data = json.loads(FILE_STATE_PATH.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def save_file_state(state: dict[str, list[int]]) -> None:
    FILE_STATE_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = FILE_STATE_PATH.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, indent=2) + "\n", encoding="utf-8")
    os.replace(tmp, FILE_STATE_PATH)


def discover_local_files() -> list[tuple[str, str]]:
    home = os.path.expanduser("~")
    found: list[tuple[str, str]] = []

    claude_root = os.path.join(home, ".claude", "projects")
    if os.path.isdir(claude_root):
        for root, _, files in os.walk(claude_root):
            for fn in files:
                if fn.endswith(".jsonl"):
                    found.append(("claude-code", os.path.join(root, fn)))

    agy_patterns = [
        (
            "omnigent-agy",
            os.path.join(
                home,
                ".omnigent",
                "antigravity-native",
                "*",
                "agy-home",
                ".gemini",
                "antigravity-cli",
                "brain",
                "*",
                ".system_generated",
                "logs",
                "transcript.jsonl",
            ),
        ),
        (
            "agy-cli",
            os.path.join(
                home,
                ".gemini",
                "antigravity-cli",
                "brain",
                "*",
                ".system_generated",
                "logs",
                "transcript.jsonl",
            ),
        ),
        (
            "agy-ide",
            os.path.join(
                home,
                ".gemini",
                "antigravity-ide",
                "brain",
                "*",
                ".system_generated",
                "logs",
                "transcript.jsonl",
            ),
        ),
        (
            "agy",
            os.path.join(
                home,
                ".gemini",
                "antigravity",
                "brain",
                "*",
                ".system_generated",
                "logs",
                "transcript.jsonl",
            ),
        ),
    ]
    for source, pat in agy_patterns:
        for p in glob.glob(pat):
            found.append((source, p))

    return found


def parse_claude_file(path: str, mname: str) -> list[dict]:
    dedup: dict[str, dict] = {}
    fallback_session = Path(path).stem
    try:
        fh = open(path, encoding="utf-8", errors="replace")
    except OSError:
        return []
    with fh:
        for idx, line in enumerate(fh):
            if '"usage"' not in line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            msg = obj.get("message")
            if not isinstance(msg, dict):
                continue
            usage = msg.get("usage")
            if not isinstance(usage, dict):
                continue
            model = str(msg.get("model") or "unknown")
            if model == "<synthetic>":
                continue

            in_tok = int(usage.get("input_tokens") or 0)
            cache_read = int(usage.get("cache_read_input_tokens") or 0)
            cache_write = int(usage.get("cache_creation_input_tokens") or 0)
            out_tok = int(usage.get("output_tokens") or 0)
            out_details = usage.get("output_tokens_details")
            thinking = (
                int(out_details.get("thinking_tokens") or 0)
                if isinstance(out_details, dict)
                else 0
            )
            if in_tok + cache_read + cache_write + out_tok == 0:
                continue

            ts = normalize_ts_utc(obj.get("timestamp"))
            if not ts:
                ts = datetime.fromtimestamp(
                    os.path.getmtime(path), tz=timezone.utc
                ).strftime("%Y-%m-%dT%H:%M:%SZ")

            session_id = str(obj.get("sessionId") or fallback_session)
            event_id = (
                msg.get("id")
                or obj.get("requestId")
                or obj.get("uuid")
                or f"{session_id}:{idx}"
            )
            event_id = str(event_id)

            rec = {
                "provider": "claude",
                "event_id": event_id,
                "ts_utc": ts,
                "machine": mname,
                "session_id": session_id,
                "model": model,
                "source": "claude-code",
                "input_tokens": in_tok,
                "cache_read_tokens": cache_read,
                "cache_write_tokens": cache_write,
                "output_tokens": out_tok,
                "thinking_tokens": thinking,
                "cost_usd": None,
            }

            prev = dedup.get(event_id)
            if prev is None or (
                rec["output_tokens"],
                rec["cache_read_tokens"],
                rec["cache_write_tokens"],
                rec["input_tokens"],
            ) >= (
                prev["output_tokens"],
                prev["cache_read_tokens"],
                prev["cache_write_tokens"],
                prev["input_tokens"],
            ):
                dedup[event_id] = rec

    return list(dedup.values())


def extract_brain_conv_id(path: str) -> str:
    parts = Path(path).parts
    try:
        idx = parts.index("brain")
        return parts[idx + 1]
    except (ValueError, IndexError):
        return hashlib.sha256(path.encode("utf-8")).hexdigest()[:16]


def parse_agy_file(path: str, source: str, mname: str) -> list[dict]:
    conv_id = extract_brain_conv_id(path)
    events: list[dict] = []
    try:
        fh = open(path, encoding="utf-8", errors="replace")
    except OSError:
        return []
    with fh:
        for idx, line in enumerate(fh):
            if "input_tokens" not in line and "output_tokens" not in line:
                continue
            try:
                obj = json.loads(line)
            except Exception:
                continue
            in_tok = int(obj.get("input_tokens") or 0)
            cache_read = int(obj.get("cache_read_tokens") or 0)
            cache_write = int(obj.get("cache_write_tokens") or 0)
            out_tok = int(obj.get("output_tokens") or 0)
            if in_tok + cache_read + cache_write + out_tok == 0:
                continue

            step = obj.get("step_index")
            step_key = str(step) if step is not None else f"line-{idx}"
            ts = normalize_ts_utc(obj.get("created_at"))
            if not ts:
                ts = datetime.fromtimestamp(
                    os.path.getmtime(path), tz=timezone.utc
                ).strftime("%Y-%m-%dT%H:%M:%SZ")

            model = str(obj.get("model") or "unknown")
            events.append(
                {
                    "provider": "antigravity",
                    "event_id": f"{conv_id}:{step_key}",
                    "ts_utc": ts,
                    "machine": mname,
                    "session_id": conv_id,
                    "model": model,
                    "source": source,
                    "input_tokens": in_tok,
                    "cache_read_tokens": cache_read,
                    "cache_write_tokens": cache_write,
                    "output_tokens": out_tok,
                    "thinking_tokens": 0,
                    "cost_usd": None,
                }
            )
    return events


def parse_int(val: str | None) -> int:
    if not val:
        return 0
    cleaned = re.sub(r"[^0-9.-]", "", str(val))
    if not cleaned:
        return 0
    try:
        return int(round(float(cleaned)))
    except ValueError:
        return 0


def parse_float(val: str | None) -> float | None:
    if val is None:
        return None
    cleaned = re.sub(r"[^0-9.-]", "", str(val))
    if not cleaned:
        return None
    try:
        return float(cleaned)
    except ValueError:
        return None


def parse_cursor_csv(path: str) -> list[dict]:
    events: list[dict] = []
    seen_row_sigs: dict[str, int] = defaultdict(int)
    with open(path, encoding="utf-8-sig", newline="") as fh:
        reader = csv.DictReader(fh)
        if not reader.fieldnames:
            return []
        norm_map = {
            re.sub(r"[^a-z0-9]+", " ", col.strip().lower()).strip(): col
            for col in reader.fieldnames
        }

        def pick(row: dict, *candidates: str) -> str:
            for cand in candidates:
                if cand in norm_map:
                    return (row.get(norm_map[cand]) or "").strip()
            for cand in candidates:
                for k, orig in norm_map.items():
                    if cand in k:
                        return (row.get(orig) or "").strip()
            return ""

        for row in reader:
            raw_date = pick(row, "date", "timestamp", "time", "created at")
            ts = normalize_ts_utc(raw_date)
            if not ts:
                continue
            model = pick(row, "model") or "unknown"
            kind = pick(row, "kind", "type") or ""
            in_w_cache = parse_int(
                pick(row, "input w cache write", "cache write", "cache creation")
            )
            in_wo_cache = parse_int(
                pick(
                    row,
                    "input w o cache write",
                    "input without cache write",
                    "input tokens",
                    "input",
                )
            )
            cache_read = parse_int(pick(row, "cache read", "cache read tokens"))
            out_tok = parse_int(pick(row, "output tokens", "output"))
            total_tok = parse_int(pick(row, "total tokens", "total"))

            if in_wo_cache == 0 and in_w_cache == 0 and cache_read == 0 and out_tok == 0:
                if total_tok == 0:
                    continue
                in_wo_cache = total_tok

            cost = parse_float(pick(row, "cost", "cost usd", "total cost"))
            provider, machine = cursor_csv_provider_machine(model)
            sig_base = "|".join(
                [
                    ts,
                    model,
                    kind,
                    str(in_wo_cache),
                    str(in_w_cache),
                    str(cache_read),
                    str(out_tok),
                    "" if cost is None else f"{cost:.6f}",
                ]
            )
            seen_row_sigs[sig_base] += 1
            event_id = hashlib.sha256(
                f"{sig_base}#{seen_row_sigs[sig_base]}".encode("utf-8")
            ).hexdigest()[:32]

            events.append(
                {
                    "provider": provider,
                    "event_id": event_id,
                    "ts_utc": ts,
                    "machine": machine,
                    "session_id": kind or None,
                    "model": model,
                    "source": "cursor-csv",
                    "input_tokens": in_wo_cache,
                    "cache_read_tokens": cache_read,
                    "cache_write_tokens": in_w_cache,
                    "output_tokens": out_tok,
                    "thinking_tokens": 0,
                    "cost_usd": cost,
                }
            )
    return events


def collect_local_events(
    full: bool = False, mname: str | None = None
) -> tuple[list[dict], dict[str, list[int]], int]:
    mname = mname or machine_name()
    prev_state = {} if full else load_file_state()
    new_state: dict[str, list[int]] = {}
    events: list[dict] = []
    parsed_files = 0

    for source, path in discover_local_files():
        try:
            sig = file_sig(path)
        except OSError:
            continue
        new_state[path] = sig
        if not full and prev_state.get(path) == sig:
            continue
        parsed_files += 1
        if source == "claude-code":
            events.extend(parse_claude_file(path, mname))
        else:
            events.extend(parse_agy_file(path, source, mname))

    return events, new_state, parsed_files


def ingest_events(
    con: sqlite3.Connection, events: list[dict], sync_machine: str | None = None
) -> int:
    sql = """
    INSERT INTO usage_events (
      provider, event_id, ts_utc, machine, session_id, model, source,
      input_tokens, cache_read_tokens, cache_write_tokens, output_tokens,
      thinking_tokens, cost_usd
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(provider, event_id) DO UPDATE SET
      ts_utc = excluded.ts_utc,
      machine = excluded.machine,
      session_id = COALESCE(excluded.session_id, usage_events.session_id),
      model = CASE WHEN excluded.model != 'unknown' THEN excluded.model ELSE usage_events.model END,
      input_tokens = MAX(usage_events.input_tokens, excluded.input_tokens),
      cache_read_tokens = MAX(usage_events.cache_read_tokens, excluded.cache_read_tokens),
      cache_write_tokens = MAX(usage_events.cache_write_tokens, excluded.cache_write_tokens),
      output_tokens = MAX(usage_events.output_tokens, excluded.output_tokens),
      thinking_tokens = MAX(usage_events.thinking_tokens, excluded.thinking_tokens),
      cost_usd = COALESCE(excluded.cost_usd, usage_events.cost_usd)
    """
    rows = [
        (
            e["provider"],
            e["event_id"],
            e["ts_utc"],
            e["machine"],
            e.get("session_id"),
            e.get("model") or "unknown",
            e.get("source") or "unknown",
            int(e.get("input_tokens") or 0),
            int(e.get("cache_read_tokens") or 0),
            int(e.get("cache_write_tokens") or 0),
            int(e.get("output_tokens") or 0),
            int(e.get("thinking_tokens") or 0),
            e.get("cost_usd"),
        )
        for e in events
    ]
    now_utc = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    with con:
        if rows:
            con.executemany(sql, rows)
        if sync_machine:
            con.execute(
                """
                INSERT INTO sync_state (machine, last_sync_utc, events_ingested)
                VALUES (?, ?, ?)
                ON CONFLICT(machine) DO UPDATE SET
                  last_sync_utc = excluded.last_sync_utc,
                  events_ingested = excluded.events_ingested
                """,
                (sync_machine, now_utc, len(rows)),
            )
    return len(rows)


def http_request(
    method: str,
    url: str,
    token: str,
    body: bytes | None = None,
    timeout: int = 10,
) -> tuple[bool, dict | None, str]:
    headers = {
        "Authorization": f"Bearer {token}",
        "User-Agent": "token-tracker/1.0",
    }
    if body is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=body, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8")
            return True, (json.loads(raw) if raw.strip() else {}), ""
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace").strip()
        return False, None, f"HTTP {exc.code}: {detail or exc.reason}"
    except urllib.error.URLError as exc:
        return False, None, str(exc.reason)
    except OSError as exc:
        return False, None, str(exc)


def ssh_run(
    remote_args: list[str], stdin_bytes: bytes | None = None, timeout: int = 20
) -> subprocess.CompletedProcess:
    cmd = [
        "ssh",
        "-o",
        "BatchMode=yes",
        "-o",
        "ConnectTimeout=4",
        DEFAULT_SERVER_HOST,
        "python3",
        REMOTE_SCRIPT,
        *remote_args,
    ]
    return subprocess.run(
        cmd,
        input=stdin_bytes,
        capture_output=True,
        timeout=timeout,
    )


def send_events_to_server(
    events: list[dict], mname: str, force_local: bool = False
) -> tuple[bool, str]:
    if force_local or is_server_host():
        con = open_db()
        try:
            n = ingest_events(con, events, sync_machine=mname)
        finally:
            con.close()
        return True, f"ingested {n} events locally on {machine_name()}"

    errors: list[str] = []
    url, token = load_client_config()
    if url and token:
        body = json.dumps(
            {"machine": mname, "events": events}, separators=(",", ":")
        ).encode("utf-8")
        ok, data, err = http_request(
            "POST", f"{url}/api/ingest", token, body=body, timeout=30
        )
        if ok:
            n = (data or {}).get("ingested", len(events))
            host = (data or {}).get("host", url)
            return True, f"ingested {n} events via {host}"
        errors.append(f"http: {err}")

    payload = (
        "\n".join(json.dumps(e, separators=(",", ":")) for e in events) + "\n"
        if events
        else ""
    ).encode("utf-8")
    try:
        proc = ssh_run(
            ["ingest", "--machine", mname], stdin_bytes=payload, timeout=30
        )
        if proc.returncode == 0:
            out = proc.stdout.decode("utf-8", errors="replace").strip()
            return True, out or f"synced {len(events)} events to {DEFAULT_SERVER_HOST}"
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        errors.append(f"ssh: {err or f'exit {proc.returncode}'}")
    except subprocess.TimeoutExpired:
        errors.append(f"ssh: timed out connecting to {DEFAULT_SERVER_HOST}")
    except OSError as exc:
        errors.append(f"ssh: {exc}")

    return False, "; ".join(errors)


def do_sync(full: bool = False, quiet: bool = False) -> bool:
    mname = machine_name()
    events, new_state, parsed_files = collect_local_events(full=full, mname=mname)
    if not full and parsed_files == 0:
        if not quiet:
            print(f"{mname}: up to date (0 changed files)")
        return True

    ok, msg = send_events_to_server(events, mname=mname)
    if ok:
        save_file_state(new_state)
        if not quiet:
            print(f"{mname}: {parsed_files} files, {len(events)} events -> {msg}")
        return True
    if not quiet:
        print(f"{mname}: sync failed ({msg})", file=sys.stderr)
    return False


def compute_report_from_rows(
    rows: list[dict],
    sync_rows: list[dict],
    tz_name: str | None,
    period: str,
    days: int | None,
    since_day: str | None,
    until_day: str | None,
    provider_filter: str | None,
    machine_filter: str | None,
) -> dict:
    tz = resolve_tz(tz_name)
    now_local = datetime.now(tz)
    today_str = now_local.strftime("%Y-%m-%d")
    d7_str = (now_local - timedelta(days=6)).strftime("%Y-%m-%d")
    d30_str = (now_local - timedelta(days=29)).strftime("%Y-%m-%d")

    eff_since = since_day
    eff_until = until_day
    if not eff_since and not eff_until:
        if days is not None:
            eff_since = (now_local - timedelta(days=max(days - 1, 0))).strftime("%Y-%m-%d")
        elif period == "today":
            eff_since = today_str
        elif period == "week":
            eff_since = d7_str
        elif period == "month":
            eff_since = d30_str

    def empty_bucket() -> dict:
        return {
            "steps": 0,
            "input": 0,
            "cache_read": 0,
            "cache_write": 0,
            "output": 0,
            "thinking": 0,
            "total": 0,
            "cost_usd": 0.0,
        }

    def add_to(bucket: dict, r: dict) -> None:
        in_t = int(r["input_tokens"])
        cr_t = int(r["cache_read_tokens"])
        cw_t = int(r["cache_write_tokens"])
        out_t = int(r["output_tokens"])
        th_t = int(r["thinking_tokens"])
        bucket["steps"] += 1
        bucket["input"] += in_t
        bucket["cache_read"] += cr_t
        bucket["cache_write"] += cw_t
        bucket["output"] += out_t
        bucket["thinking"] += th_t
        bucket["total"] += in_t + cr_t + cw_t + out_t
        if r.get("cost_usd") is not None:
            bucket["cost_usd"] += float(r["cost_usd"])

    windows = {
        "today": empty_bucket(),
        "7d": empty_bucket(),
        "30d": empty_bucket(),
        "all": empty_bucket(),
    }
    selected_total = empty_bucket()
    by_provider: dict[str, dict] = {}
    by_machine: dict[str, dict] = {}
    by_model: dict[str, dict] = {}
    by_day: dict[str, dict] = {}

    for r in rows:
        if provider_filter and r["provider"].lower() != provider_filter.lower():
            continue
        if machine_filter and r["machine"].lower() != machine_filter.lower():
            continue

        dt_utc = datetime.fromisoformat(r["ts_utc"].replace("Z", "+00:00"))
        day_local = dt_utc.astimezone(tz).strftime("%Y-%m-%d")

        add_to(windows["all"], r)
        if day_local >= d30_str:
            add_to(windows["30d"], r)
        if day_local >= d7_str:
            add_to(windows["7d"], r)
        if day_local == today_str:
            add_to(windows["today"], r)

        if eff_since and day_local < eff_since:
            continue
        if eff_until and day_local > eff_until:
            continue

        add_to(selected_total, r)
        p = r["provider"]
        if p not in by_provider:
            by_provider[p] = empty_bucket()
        add_to(by_provider[p], r)

        m = r["machine"]
        if m not in by_machine:
            by_machine[m] = empty_bucket()
        add_to(by_machine[m], r)

        mk = f"{p}/{r['model']}"
        if mk not in by_model:
            by_model[mk] = {
                "provider": p,
                "model": r["model"],
                **empty_bucket(),
            }
        add_to(by_model[mk], r)

        if day_local not in by_day:
            by_day[day_local] = empty_bucket()
        add_to(by_day[day_local], r)

    return {
        "generated_at": now_local.isoformat(timespec="seconds"),
        "tz": str(tz),
        "period": period,
        "since": eff_since,
        "until": eff_until,
        "provider_filter": provider_filter,
        "machine_filter": machine_filter,
        "windows": windows,
        "selected": selected_total,
        "by_provider": by_provider,
        "by_machine": by_machine,
        "by_model": sorted(
            by_model.values(), key=lambda x: x["total"], reverse=True
        ),
        "by_day": dict(sorted(by_day.items())),
        "sync_state": sync_rows,
    }


def query_db_report(
    tz_name: str | None,
    period: str,
    days: int | None,
    since_day: str | None,
    until_day: str | None,
    provider_filter: str | None,
    machine_filter: str | None,
) -> dict:
    con = open_db()
    con.row_factory = sqlite3.Row
    try:
        rows = [
            dict(r)
            for r in con.execute(
                """
                SELECT provider, ts_utc, machine, model,
                       input_tokens, cache_read_tokens, cache_write_tokens,
                       output_tokens, thinking_tokens, cost_usd
                FROM usage_events
                """
            ).fetchall()
        ]
        sync_rows = [
            dict(r)
            for r in con.execute(
                "SELECT machine, last_sync_utc, events_ingested FROM sync_state ORDER BY machine"
            ).fetchall()
        ]
    finally:
        con.close()
    return compute_report_from_rows(
        rows=rows,
        sync_rows=sync_rows,
        tz_name=tz_name,
        period=period,
        days=days,
        since_day=since_day,
        until_day=until_day,
        provider_filter=provider_filter,
        machine_filter=machine_filter,
    )


def query_db_status() -> dict:
    con = open_db()
    con.row_factory = sqlite3.Row
    try:
        total_events = con.execute("SELECT COUNT(*) FROM usage_events").fetchone()[0]
        by_prov = {
            r["provider"]: r["cnt"]
            for r in con.execute(
                "SELECT provider, COUNT(*) AS cnt FROM usage_events GROUP BY provider"
            ).fetchall()
        }
        sync_rows = [
            dict(r)
            for r in con.execute(
                "SELECT machine, last_sync_utc, events_ingested FROM sync_state ORDER BY machine"
            ).fetchall()
        ]
    finally:
        con.close()
    return {
        "host": machine_name(),
        "db_path": str(DB_PATH),
        "total_events": total_events,
        "by_provider": by_prov,
        "sync_state": sync_rows,
    }


def fmt_num(n: int) -> str:
    if n >= 1_000_000_000:
        return f"{n / 1_000_000_000:.2f}B"
    if n >= 1_000_000:
        return f"{n / 1_000_000:.2f}M"
    if n >= 1_000:
        return f"{n / 1_000:.1f}K"
    return str(n)


def pretty_model(name: str) -> str:
    known = {
        "gemini-4-neon-high": "Gemini 4 Neon (High)",
        "gemini-4-hydrogen-high": "Gemini 4 Hydrogen (High)",
        "gemini-3.8-flash-medium": "Gemini 3.8 Flash (Medium)",
    }
    return known.get(name, name)


def pretty_provider(p: str) -> str:
    return {
        "claude": "Claude",
        "antigravity": "Antigravity",
        "cursor": "Cursor",
        "grok-bot": "Grok Bot",
    }.get(p, p)


def ansi_palette() -> dict[str, str]:
    use_color = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
    if not use_color:
        return defaultdict(str)
    return {
        "reset": "\033[0m",
        "bold": "\033[1m",
        "dim": "\033[2m",
        "claude": "\033[38;5;215m",
        "antigravity": "\033[38;5;81m",
        "cursor": "\033[38;5;183m",
        "grok-bot": "\033[38;5;220m",
        "accent": "\033[38;5;147m",
        "cyan": "\033[38;5;116m",
        "yellow": "\033[33m",
    }


def render_table(
    headers: list[str], rows: list[list[str]], align_right: set[int], c: dict
) -> None:
    widths = [len(h) for h in headers]
    for row in rows:
        for i, cell in enumerate(row):
            widths[i] = max(widths[i], len(cell))

    def fmt_row(vals: list[str], is_header: bool = False) -> str:
        parts = []
        for i, v in enumerate(vals):
            cell = v.rjust(widths[i]) if i in align_right else v.ljust(widths[i])
            if is_header:
                cell = f"{c['dim']}{cell}{c['reset']}"
            parts.append(cell)
        return "  " + "  ".join(parts)

    print(fmt_row(headers, is_header=True))
    print(f"  {c['dim']}{'─' * (sum(widths) + 2 * (len(widths) - 1))}{c['reset']}")
    for row in rows:
        print(fmt_row(row))


def print_report(
    report: dict,
    show_daily: bool,
    show_models: bool,
    show_machines: bool,
    daily_limit: int,
    offline_note: str | None = None,
) -> None:
    c = ansi_palette()
    if offline_note:
        print(f" {c['yellow']}{offline_note}{c['reset']}")
        print()

    title_parts = ["Tokens"]
    if report["since"] or report["until"]:
        s = report["since"] or "..."
        u = report["until"] or "today"
        title_parts.append(f"({s} to {u})")
    elif report["period"] == "all":
        title_parts.append("(all time)")
    if report["provider_filter"]:
        title_parts.append(f"[{pretty_provider(report['provider_filter'])}]")
    if report["machine_filter"]:
        title_parts.append(f"@{report['machine_filter']}")

    print(f" {c['bold']}{c['accent']}{' '.join(title_parts)}{c['reset']}")

    show_summary_sections = not (show_models or show_machines) and (
        not show_daily or report["period"] in ("week", "month")
    )

    if not report["since"] and not report["until"] and not (show_daily or show_models or show_machines):
        w = report["windows"]
        win_rows = [
            [
                label,
                fmt_num(b["total"]),
                fmt_num(b["input"]),
                fmt_num(b["cache_read"]),
                fmt_num(b["cache_write"]),
                fmt_num(b["output"]),
                f"{b['steps']:,}",
            ]
            for label, b in [
                ("Today", w["today"]),
                ("Last 7 days", w["7d"]),
                ("Last 30 days", w["30d"]),
                ("All time", w["all"]),
            ]
        ]
        render_table(
            ["Window", "Total", "Input", "Cache Rd", "Cache Wr", "Output", "Steps"],
            win_rows,
            {1, 2, 3, 4, 5, 6},
            c,
        )
        print()

    if show_summary_sections:
        prov_rows = []
        for p, b in sorted(
            report["by_provider"].items(), key=lambda kv: kv[1]["total"], reverse=True
        ):
            prov_rows.append(
                [
                    pretty_provider(p),
                    fmt_num(b["total"]),
                    fmt_num(b["input"]),
                    fmt_num(b["cache_read"]),
                    fmt_num(b["cache_write"]),
                    fmt_num(b["output"]),
                    f"{b['steps']:,}",
                ]
            )
        if prov_rows:
            print(f" {c['bold']}{c['cyan']}By Provider{c['reset']}")
            render_table(
                ["Provider", "Total", "Input", "Cache Rd", "Cache Wr", "Output", "Steps"],
                prov_rows,
                {1, 2, 3, 4, 5, 6},
                c,
            )
            print()

        mach_rows = []
        for m, b in sorted(
            report["by_machine"].items(), key=lambda kv: kv[1]["total"], reverse=True
        ):
            mach_rows.append(
                [
                    m,
                    fmt_num(b["total"]),
                    fmt_num(b["input"]),
                    fmt_num(b["cache_read"]),
                    fmt_num(b["output"]),
                    f"{b['steps']:,}",
                ]
            )
        if mach_rows:
            print(f" {c['bold']}{c['cyan']}By Machine{c['reset']}")
            render_table(
                ["Machine", "Total", "Input", "Cache Rd", "Output", "Steps"],
                mach_rows,
                {1, 2, 3, 4, 5},
                c,
            )
            if show_daily:
                print()

    if show_daily:
        if show_summary_sections:
            print(f" {c['bold']}{c['cyan']}Daily{c['reset']}")
        days_items = list(report["by_day"].items())
        if daily_limit > 0 and len(days_items) > daily_limit:
            days_items = days_items[-daily_limit:]
        d_rows = [
            [
                day,
                fmt_num(b["total"]),
                fmt_num(b["input"]),
                fmt_num(b["cache_read"]),
                fmt_num(b["cache_write"]),
                fmt_num(b["output"]),
                f"{b['steps']:,}",
            ]
            for day, b in days_items
        ]
        if d_rows:
            s = report["selected"]
            d_rows.append(
                [
                    "Total",
                    fmt_num(s["total"]),
                    fmt_num(s["input"]),
                    fmt_num(s["cache_read"]),
                    fmt_num(s["cache_write"]),
                    fmt_num(s["output"]),
                    f"{s['steps']:,}",
                ]
            )
            render_table(
                ["Date", "Total", "Input", "Cache Rd", "Cache Wr", "Output", "Steps"],
                d_rows,
                {1, 2, 3, 4, 5, 6},
                c,
            )
        else:
            print("  (no usage in selected range)")

    if show_models:
        m_rows = [
            [
                pretty_provider(item["provider"]),
                pretty_model(item["model"]),
                fmt_num(item["total"]),
                fmt_num(item["input"]),
                fmt_num(item["cache_read"]),
                fmt_num(item["output"]),
                f"{item['steps']:,}",
            ]
            for item in report["by_model"]
        ]
        if m_rows:
            render_table(
                ["Provider", "Model", "Total", "Input", "Cache Rd", "Output", "Steps"],
                m_rows,
                {2, 3, 4, 5, 6},
                c,
            )
        else:
            print("  (no usage in selected range)")

    if show_machines:
        sync_map = {s["machine"]: s["last_sync_utc"] for s in report.get("sync_state", [])}
        tz = resolve_tz(report.get("tz"))
        mach_rows = []
        for m, b in sorted(
            report["by_machine"].items(), key=lambda kv: kv[1]["total"], reverse=True
        ):
            last_s = sync_map.get(m, "")
            if last_s:
                try:
                    dt = datetime.fromisoformat(last_s.replace("Z", "+00:00")).astimezone(tz)
                    last_s = dt.strftime("%Y-%m-%d %H:%M")
                except ValueError:
                    pass
            mach_rows.append(
                [
                    m,
                    fmt_num(b["total"]),
                    fmt_num(b["input"]),
                    fmt_num(b["cache_read"]),
                    fmt_num(b["output"]),
                    f"{b['steps']:,}",
                    last_s or "-",
                ]
            )
        if mach_rows:
            render_table(
                ["Machine", "Total", "Input", "Cache Rd", "Output", "Steps", "Last Sync"],
                mach_rows,
                {1, 2, 3, 4, 5},
                c,
            )
        else:
            print("  (no usage in selected range)")


def fetch_report(args) -> tuple[dict, str | None]:
    tz_name = local_tz_name()
    if is_server_host() or args.local_only:
        if is_server_host():
            return (
                query_db_report(
                    tz_name=tz_name,
                    period=args.period,
                    days=args.days,
                    since_day=args.since,
                    until_day=args.until,
                    provider_filter=args.provider,
                    machine_filter=args.machine,
                ),
                None,
            )
        events, _, _ = collect_local_events(full=True)
        return (
            compute_report_from_rows(
                rows=events,
                sync_rows=[],
                tz_name=tz_name,
                period=args.period,
                days=args.days,
                since_day=args.since,
                until_day=args.until,
                provider_filter=args.provider,
                machine_filter=args.machine,
            ),
            f"Local only ({machine_name()})",
        )

    errors: list[str] = []
    url, token = load_client_config()
    if url and token:
        params: dict[str, str] = {"tz": tz_name, "period": args.period}
        if args.days is not None:
            params["days"] = str(args.days)
        if args.since:
            params["since"] = args.since
        if args.until:
            params["until"] = args.until
        if args.provider:
            params["provider"] = args.provider
        if args.machine:
            params["machine"] = args.machine
        qs = urllib.parse.urlencode(params)
        ok, data, err = http_request("GET", f"{url}/api/report?{qs}", token, timeout=10)
        if ok and isinstance(data, dict):
            return data, None
        errors.append(f"http: {err}")

    remote_args = ["query-json", "--tz", tz_name, "--period", args.period]
    if args.days is not None:
        remote_args += ["--days", str(args.days)]
    if args.since:
        remote_args += ["--since", args.since]
    if args.until:
        remote_args += ["--until", args.until]
    if args.provider:
        remote_args += ["--provider", args.provider]
    if args.machine:
        remote_args += ["--machine", args.machine]

    try:
        proc = ssh_run(remote_args, timeout=15)
        if proc.returncode == 0 and proc.stdout.strip():
            return json.loads(proc.stdout.decode("utf-8")), None
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        errors.append(f"ssh: {err or f'exit {proc.returncode}'}")
    except subprocess.TimeoutExpired:
        errors.append("ssh: connection timed out")
    except OSError as exc:
        errors.append(f"ssh: {exc}")

    events, _, _ = collect_local_events(full=True)
    return (
        compute_report_from_rows(
            rows=events,
            sync_rows=[],
            tz_name=tz_name,
            period=args.period,
            days=args.days,
            since_day=args.since,
            until_day=args.until,
            provider_filter=args.provider,
            machine_filter=args.machine,
        ),
        f"Offline: {DEFAULT_SERVER_HOST} unreachable ({'; '.join(errors)}); showing {machine_name()} only",
    )


def run_http_server(bind: str, port: int) -> int:
    token = ensure_server_token()
    open_db().close()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            return

        def send_json(self, code: int, payload: dict) -> None:
            raw = json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def check_auth(self) -> bool:
            auth = self.headers.get("Authorization") or ""
            if not auth.startswith("Bearer "):
                self.send_json(401, {"error": "unauthorized"})
                return False
            supplied = auth[7:].strip()
            if not hmac.compare_digest(supplied, token):
                self.send_json(401, {"error": "unauthorized"})
                return False
            return True

        def do_GET(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            if parsed.path == "/health":
                self.send_json(200, {"ok": True, "host": machine_name()})
                return
            if not self.check_auth():
                return
            if parsed.path == "/api/status":
                self.send_json(200, query_db_status())
                return
            if parsed.path == "/api/report":
                qs = urllib.parse.parse_qs(parsed.query)

                def q1(key: str, default: str | None = None) -> str | None:
                    vals = qs.get(key)
                    return vals[0] if vals else default

                days_raw = q1("days")
                days = int(days_raw) if days_raw and days_raw.isdigit() else None
                report = query_db_report(
                    tz_name=q1("tz"),
                    period=q1("period", "all") or "all",
                    days=days,
                    since_day=q1("since"),
                    until_day=q1("until"),
                    provider_filter=q1("provider"),
                    machine_filter=q1("machine"),
                )
                self.send_json(200, report)
                return
            self.send_json(404, {"error": "not found"})

        def do_POST(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            if not self.check_auth():
                return
            if parsed.path != "/api/ingest":
                self.send_json(404, {"error": "not found"})
                return
            try:
                length = int(self.headers.get("Content-Length") or "0")
            except ValueError:
                self.send_json(400, {"error": "invalid content-length"})
                return
            if length > 64 * 1024 * 1024:
                self.send_json(413, {"error": "payload too large"})
                return
            body = self.rfile.read(length).decode("utf-8", errors="replace")
            try:
                payload = json.loads(body) if body.strip() else {}
            except json.JSONDecodeError:
                self.send_json(400, {"error": "invalid json"})
                return
            if not isinstance(payload, dict) or not isinstance(payload.get("events"), list):
                self.send_json(400, {"error": "expected {machine, events}"})
                return
            sync_machine = payload.get("machine")
            con = open_db()
            try:
                n = ingest_events(con, payload["events"], sync_machine=sync_machine)
            finally:
                con.close()
            self.send_json(200, {"ok": True, "ingested": n, "host": machine_name()})

    httpd = ThreadingHTTPServer((bind, port), Handler)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
    return 0


def cmd_ingest(args) -> int:
    events: list[dict] = []
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        events.append(json.loads(line))
    con = open_db()
    try:
        n = ingest_events(con, events, sync_machine=args.machine)
    finally:
        con.close()
    print(f"ingested {n} events on {machine_name()}")
    return 0


def cmd_query_json(args) -> int:
    report = query_db_report(
        tz_name=args.tz,
        period=args.period,
        days=args.days,
        since_day=args.since,
        until_day=args.until,
        provider_filter=args.provider,
        machine_filter=args.machine,
    )
    print(json.dumps(report))
    return 0


def cmd_status_json() -> int:
    print(json.dumps(query_db_status()))
    return 0


def cmd_import_cursor(args) -> int:
    csv_path = os.path.expanduser(args.csv_file)
    if not os.path.isfile(csv_path):
        print(f"tokens: file not found: {csv_path}", file=sys.stderr)
        return 1
    events = parse_cursor_csv(csv_path)
    if not events:
        print(f"tokens: no usage rows parsed from {csv_path}", file=sys.stderr)
        return 1
    by_provider: dict[str, int] = defaultdict(int)
    for e in events:
        by_provider[e["provider"]] += 1
    ok, msg = send_events_to_server(events, mname="cursor-cloud")
    if not ok:
        print(f"tokens: failed to import Cursor CSV ({msg})", file=sys.stderr)
        return 1
    split = ", ".join(
        f"{pretty_provider(p)}={n}" for p, n in sorted(by_provider.items())
    )
    print(f"cursor csv: {len(events)} rows ({split}) -> {msg}")
    return 0


def cmd_connect(args) -> int:
    url = args.url.strip().rstrip("/")
    token = args.token
    if not token:
        proc = ssh_run(["show-token"], timeout=10)
        if proc.returncode != 0 or not proc.stdout.strip():
            print(
                "tokens: pass the bearer token (run `tokens show-token` on diddy to view it)",
                file=sys.stderr,
            )
            return 1
        token = proc.stdout.decode("utf-8").strip()

    save_client_config(url, token)
    print(f"saved   {CLIENT_CONFIG_PATH} ({url})")
    ok, data, err = http_request("GET", f"{url}/api/status", token, timeout=10)
    if ok and isinstance(data, dict):
        print(
            f"ok      connected to {data.get('host', url)} ({data.get('total_events', 0):,} events)"
        )
        if not args.no_sync:
            do_sync(full=True, quiet=False)
        return 0
    print(f"warn    saved config, but {url} is not reachable yet ({err})", file=sys.stderr)
    return 0


def cmd_status(args) -> int:
    transport = "local"
    data = None
    if is_server_host():
        data = query_db_status()
    else:
        url, token = load_client_config()
        errors: list[str] = []
        if url and token:
            ok, resp, err = http_request("GET", f"{url}/api/status", token, timeout=10)
            if ok and isinstance(resp, dict):
                data = resp
                transport = url
            else:
                errors.append(f"http: {err}")
        if data is None:
            try:
                proc = ssh_run(["status-json"], timeout=10)
                if proc.returncode == 0 and proc.stdout.strip():
                    data = json.loads(proc.stdout.decode("utf-8"))
                    transport = f"ssh:{DEFAULT_SERVER_HOST}"
                else:
                    err = proc.stderr.decode("utf-8", errors="replace").strip()
                    errors.append(f"ssh: {err or f'exit {proc.returncode}'}")
            except (subprocess.TimeoutExpired, OSError) as exc:
                errors.append(f"ssh: {exc}")
        if data is None:
            print(
                f"tokens: could not reach {DEFAULT_SERVER_HOST} ({'; '.join(errors)})",
                file=sys.stderr,
            )
            return 1

    data["transport"] = transport
    if args.json:
        print(json.dumps(data, indent=2))
        return 0

    c = ansi_palette()
    print(f" {c['bold']}{c['accent']}Token Ledger Status{c['reset']}")
    print(f"  Host:      {data['host']} ({data['db_path']})")
    print(f"  Transport: {transport}")
    prov_summary = ", ".join(
        f"{pretty_provider(k)}: {v:,}" for k, v in sorted(data["by_provider"].items())
    )
    print(f"  Events:    {data['total_events']:,} ({prov_summary or 'empty'})")
    if data["sync_state"]:
        print()
        tz = local_tz()
        rows = []
        for s in data["sync_state"]:
            ts = s["last_sync_utc"]
            try:
                ts = (
                    datetime.fromisoformat(ts.replace("Z", "+00:00"))
                    .astimezone(tz)
                    .strftime("%Y-%m-%d %H:%M:%S")
                )
            except ValueError:
                pass
            rows.append([s["machine"], ts, f"{s['events_ingested']:,}"])
        render_table(["Machine", "Last Sync", "Last Batch"], rows, {2}, c)
    return 0


def build_parser() -> argparse.ArgumentParser:
    epilog = """examples:
  tokens                          Summary (today / 7d / 30d / all time)
  tokens today | week | month     Focused window breakdown
  tokens --daily                  Daily breakdown (last 14 days)
  tokens --models                 Breakdown by provider and model
  tokens --machines               Breakdown by machine with last sync time
  tokens -p antigravity --daily   Filter to one provider
  tokens -p grok-bot              Grok Bot rows from a Cursor CSV
  tokens --since 2026-11-24 --until 2026-12-01
  tokens sync [--full]            Push local logs to diddy
  tokens import-cursor file.csv   Import Cursor dashboard usage CSV
  tokens connect URL [TOKEN]      Configure HTTPS endpoint for off-LAN machines
  tokens status                   Show diddy ledger status and sync times"""
    p = argparse.ArgumentParser(
        prog="tokens",
        description="Track and query cross-machine AI token usage hosted on diddy.",
        epilog=epilog,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    sub = p.add_subparsers(dest="cmd")

    p_sync = sub.add_parser("sync", help="Sync this machine's logs to diddy")
    p_sync.add_argument("--full", action="store_true", help="Rescan all local files")
    p_sync.add_argument("--quiet", action="store_true", help="Suppress normal output")

    p_imp = sub.add_parser("import-cursor", help="Import Cursor dashboard usage CSV")
    p_imp.add_argument("csv_file", help="Path to exported Cursor usage CSV")

    p_conn = sub.add_parser(
        "connect", help="Configure remote HTTPS endpoint (for off-LAN / any machine)"
    )
    p_conn.add_argument("url", help="Base URL, e.g. https://tokens.trapaholics.net")
    p_conn.add_argument(
        "token",
        nargs="?",
        default=None,
        help="Bearer token from `tokens show-token` on diddy (auto-fetched over SSH if omitted)",
    )
    p_conn.add_argument("--no-sync", action="store_true", help="Skip initial sync")

    p_stat = sub.add_parser("status", help="Show ledger status and last sync per machine")
    p_stat.add_argument("--json", action="store_true")

    p_srv = sub.add_parser("serve", help="Run the HTTP API server (on diddy)")
    p_srv.add_argument("--bind", default="127.0.0.1", help="Bind address (default 127.0.0.1)")
    p_srv.add_argument(
        "--port", type=int, default=DEFAULT_SERVER_PORT, help="Port (default 8787)"
    )

    sub.add_parser("show-token", help="Print the server bearer token (run on diddy)")

    p_ing = sub.add_parser("ingest", help=argparse.SUPPRESS)
    p_ing.add_argument("--machine", required=True)

    p_qj = sub.add_parser("query-json", help=argparse.SUPPRESS)
    p_qj.add_argument("--tz", default=None)
    p_qj.add_argument("--period", default="all")
    p_qj.add_argument("--days", type=int, default=None)
    p_qj.add_argument("--since", default=None)
    p_qj.add_argument("--until", default=None)
    p_qj.add_argument("--provider", default=None)
    p_qj.add_argument("--machine", default=None)

    sub.add_parser("status-json", help=argparse.SUPPRESS)

    p_rep = sub.add_parser("report", help="Show token usage report (default)")
    p_rep.add_argument(
        "period",
        nargs="?",
        default="all",
        choices=["today", "week", "month", "all"],
    )
    p_rep.add_argument("--days", type=int, default=None, help="Last N days")
    p_rep.add_argument("--since", default=None, help="Start date YYYY-MM-DD (local)")
    p_rep.add_argument("--until", default=None, help="End date YYYY-MM-DD (local)")
    p_rep.add_argument(
        "-p",
        "--provider",
        choices=["claude", "antigravity", "cursor", "grok-bot"],
    )
    p_rep.add_argument("-m", "--machine", default=None, help="Filter by machine name")
    p_rep.add_argument("--daily", action="store_true", help="Show daily breakdown")
    p_rep.add_argument("--models", action="store_true", help="Show breakdown by model")
    p_rep.add_argument("--machines", action="store_true", help="Show breakdown by machine")
    p_rep.add_argument("--json", action="store_true", help="Emit JSON report")
    p_rep.add_argument("--no-sync", action="store_true", help="Skip pre-query sync")
    p_rep.add_argument("--local", dest="local_only", action="store_true", help="Local machine only")

    return p


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    known_cmds = {
        "sync",
        "import-cursor",
        "connect",
        "status",
        "serve",
        "show-token",
        "ingest",
        "query-json",
        "status-json",
        "report",
    }
    if not argv or (argv[0] not in known_cmds and argv[0] not in ("-h", "--help")):
        argv = ["report", *argv]

    parser = build_parser()
    args = parser.parse_args(argv)

    if args.cmd == "sync":
        return 0 if do_sync(full=args.full, quiet=args.quiet) else 1
    if args.cmd == "import-cursor":
        return cmd_import_cursor(args)
    if args.cmd == "connect":
        return cmd_connect(args)
    if args.cmd == "status":
        return cmd_status(args)
    if args.cmd == "serve":
        return run_http_server(args.bind, args.port)
    if args.cmd == "show-token":
        print(ensure_server_token())
        return 0
    if args.cmd == "ingest":
        return cmd_ingest(args)
    if args.cmd == "query-json":
        return cmd_query_json(args)
    if args.cmd == "status-json":
        return cmd_status_json()
    if args.cmd == "report":
        if not args.no_sync and not args.local_only:
            do_sync(full=False, quiet=True)
        report, offline_note = fetch_report(args)
        if args.json:
            print(json.dumps(report, indent=2))
            return 0
        show_daily = args.daily or (
            args.period in ("week", "month") and not args.models and not args.machines
        )
        daily_limit = (
            0
            if (args.since or args.until or args.days or args.period in ("week", "month"))
            else 14
        )
        print_report(
            report,
            show_daily=show_daily,
            show_models=args.models,
            show_machines=args.machines,
            daily_limit=daily_limit,
            offline_note=offline_note,
        )
        return 0
    parser.print_help()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
