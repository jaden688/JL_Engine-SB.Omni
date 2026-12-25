"""SparkByte MCP server for engine data, runtime turns, and optional hardware tools."""

import sqlite3
import json
import os
import sys
from pathlib import Path
from mcp.server.fastmcp import FastMCP

# ── Paths ──────────────────────────────────────────────────────────────────────
ROOT = Path(__file__).parent.parent

# Resolve sparkbyte_memory.db path based on environment or directory existence
state_dir = os.environ.get("SPARKBYTE_STATE_DIR", "").strip() or None
STATE_DIR = Path(state_dir) if state_dir else ROOT / "data"
if state_dir:
    SB_DB = Path(state_dir) / "sparkbyte_memory.db"
else:
    data_db = ROOT / "data" / "sparkbyte_memory.db"
    if data_db.exists():
        SB_DB = data_db
    else:
        SB_DB = ROOT / "sparkbyte_memory.db"

# Same monorepo layout as SparkByte: Julian quarry lives next to engine unless overridden.
_EMBEDDED_QUARRY = ROOT / "JulianMetaMorph" / "JulianMetaMorph" / "data" / "quarry.db"
JUL_DB = Path(os.environ.get("JULIAN_DB", str(_EMBEDDED_QUARRY)))
SKILL_MD = Path(os.environ.get("JULIAN_SKILL", str(Path.home() / ".claude" / "skills" / "julian" / "SKILL.md")))

mcp = FastMCP("sparkbyte")

# ── DB helpers (read-only) ─────────────────────────────────────────────────────
def _sb(query: str, params: tuple = ()) -> list[dict]:
    if not SB_DB.exists():
        return [{"error": f"sparkbyte_memory.db not found at {SB_DB} — is SparkByte running?"}]
    con = sqlite3.connect(SB_DB)
    con.row_factory = sqlite3.Row
    try:
        rows = con.execute(query, params).fetchall()
        return [dict(r) for r in rows]
    except Exception as e:
        return [{"error": str(e)}]
    finally:
        con.close()

def _jul(query: str, params: tuple = ()) -> list[dict]:
    if not JUL_DB.exists():
        return [{"error": f"quarry.db not found at {JUL_DB} — is Julian running?"}]
    con = sqlite3.connect(JUL_DB)
    con.row_factory = sqlite3.Row
    try:
        rows = con.execute(query, params).fetchall()
        return [dict(r) for r in rows]
    except Exception as e:
        return [{"error": str(e)}]
    finally:
        con.close()

# ── Resources ──────────────────────────────────────────────────────────────────
@mcp.resource("sparkbyte://skill")
def skill_context() -> str:
    """Full SparkByte/Julian project context — architecture, tools, commands, bridge."""
    if SKILL_MD.exists():
        return SKILL_MD.read_text(encoding="utf-8")
    # fallback: inline summary
    return f"""
# SparkByte / JLEngine
Julia-native AI agent engine with behavioral control layer (gait/rhythm/aperture/drift).
Root: {ROOT}
Entry: julia sparkbyte.jl | UI: http://127.0.0.1:8081

# JulianMetaMorph (joined in monorepo)
quarry: {JUL_DB}
Entry: python -m julian_metamorph.cli | UI: http://127.0.0.1:8765
""".strip()

@mcp.resource("sparkbyte://agents")
def agents() -> str:
    """All indexed agents with their tone and boot prompt summary."""
    rows = _sb("SELECT name, tone, description, substr(boot_prompt,1,300) as boot_prompt FROM agents ORDER BY name")
    return json.dumps(rows, indent=2)

# ── Tools ──────────────────────────────────────────────────────────────────────
@mcp.tool()
def get_engine_state() -> str:
    """
    Latest SparkByte engine snapshot — gait, rhythm, aperture, behavior state,
    drift pressure, stability score, model, agent.
    """
    rows = _sb("""
        SELECT timestamp, agent, model, gait, rhythm_mode, aperture_mode,
               aperture_temp, behavior_state, behavior_expressiveness,
               drift_pressure, advisory_bias, advisory_emotional_drift, advisory_msg
        FROM turn_snapshots ORDER BY id DESC LIMIT 1
    """)
    if not rows:
        return "No turn snapshots yet — SparkByte hasn't had a conversation."
    return json.dumps(rows[0], indent=2)

@mcp.tool()
def get_thoughts(limit: int = 10, thought_type: str = "diary") -> str:
    """
    Recent SparkByte thoughts/diary entries.
    thought_type: 'diary' | 'reasoning' | 'all'
    limit: number of entries (max 50)
    """
    limit = min(limit, 50)
    if thought_type == "all":
        rows = _sb("SELECT timestamp, agent, type, mood, thought FROM thoughts ORDER BY id DESC LIMIT ?", (limit,))
    else:
        rows = _sb("SELECT timestamp, agent, type, mood, thought FROM thoughts WHERE type=? ORDER BY id DESC LIMIT ?", (thought_type, limit))
    return json.dumps(rows, indent=2)

@mcp.tool()
def list_forged_tools() -> str:
    """
    All tools SparkByte has forged at runtime — name, description, call count, last used.
    Includes both built-in and dynamically forged tools.
    """
    rows = _sb("SELECT name, description, call_count, last_used, is_dynamic, forged_at FROM tools ORDER BY call_count DESC")
    return json.dumps(rows, indent=2)

@mcp.tool()
def list_agents() -> str:
    """List agents indexed in SparkByte's persistent agent registry."""
    rows = _sb("SELECT name, tone, description, substr(boot_prompt,1,500) as boot_prompt FROM agents ORDER BY name")
    return json.dumps(rows, indent=2)

@mcp.tool()
def list_forged_tools_registry() -> str:
    """Read the on-disk dynamic tool registry when available."""
    registry_path = STATE_DIR / "dynamic_tools_registry.json"
    if not registry_path.exists() and not state_dir:
        legacy_registry_path = ROOT / "dynamic_tools_registry.json"
        if legacy_registry_path.exists():
            registry_path = legacy_registry_path
    if not registry_path.exists():
        return json.dumps({"error": f"dynamic_tools_registry.json not found at {registry_path}"})
    try:
        return json.dumps(json.loads(registry_path.read_text(encoding="utf-8")), indent=2)
    except Exception as e:
        return json.dumps({"error": str(e)})

@mcp.tool()
def query_memory(tag: str = "", key: str = "", limit: int = 20) -> str:
    """
    Query SparkByte's persistent memory store.
    tag: filter by tag (e.g. 'self_src', 'self_tree', 'user_note')
    key: filter by key (partial match)
    """
    limit = min(limit, 100)
    if tag and key:
        rows = _sb("SELECT timestamp, tag, key, substr(content,1,500) as content FROM memory WHERE tag=? AND key LIKE ? ORDER BY id DESC LIMIT ?", (tag, f"%{key}%", limit))
    elif tag:
        rows = _sb("SELECT timestamp, tag, key, substr(content,1,500) as content FROM memory WHERE tag=? ORDER BY id DESC LIMIT ?", (tag, limit))
    elif key:
        rows = _sb("SELECT timestamp, tag, key, substr(content,1,500) as content FROM memory WHERE key LIKE ? ORDER BY id DESC LIMIT ?", (f"%{key}%", limit))
    else:
        rows = _sb("SELECT timestamp, tag, key, substr(content,1,200) as content FROM memory ORDER BY id DESC LIMIT ?", (limit,))
    return json.dumps(rows, indent=2)

@mcp.tool()
def get_telemetry(limit: int = 20) -> str:
    """Recent SparkByte telemetry events — what the engine has been doing."""
    limit = min(limit, 100)
    rows = _sb("SELECT timestamp, event, agent, model, turn_number FROM telemetry ORDER BY id DESC LIMIT ?", (limit,))
    return json.dumps(rows, indent=2)

@mcp.tool()
def get_recent_telemetry(limit: int = 20) -> str:
    """Compatibility alias for clients that expect the older telemetry tool name."""
    return get_telemetry(limit)

@mcp.tool()
def search_julian_quarry(query: str, limit: int = 10) -> str:
    """
    Full-text search Julian's code quarry for patterns/implementations.
    Returns file hits with repo, path, language, license, score, and why.
    """
    limit = min(limit, 30)
    rows = _jul("""
        SELECT f.repo_full_name, f.file_path, f.language, f.license_spdx,
               h.score, h.category, h.why, substr(h.symbols_json,1,200) as symbols
        FROM hits h
        JOIN files f ON h.file_id = f.id
        WHERE h.why LIKE ? OR f.file_path LIKE ?
        ORDER BY h.score DESC LIMIT ?
    """, (f"%{query}%", f"%{query}%", limit))
    if not rows:
        # fallback: FTS on content
        rows = _jul("""
            SELECT f.repo_full_name, f.file_path, f.language, f.license_spdx,
                   substr(f.content,1,300) as preview
            FROM files f
            WHERE f.content LIKE ?
            ORDER BY f.id DESC LIMIT ?
        """, (f"%{query}%", limit))
    return json.dumps(rows, indent=2)

@mcp.tool()
def get_knowledge(domain: str = "", limit: int = 20) -> str:
    """
    Query SparkByte's knowledge base.
    domain: 'engine_capabilities' | 'tool_schema' | 'engine_framework' | '' for all
    """
    limit = min(limit, 50)
    if domain:
        rows = _sb("SELECT domain, topic, substr(content,1,400) as content, source FROM knowledge WHERE domain=? LIMIT ?", (domain, limit))
    else:
        rows = _sb("SELECT domain, topic, substr(content,1,200) as content, source FROM knowledge ORDER BY id DESC LIMIT ?", (limit,))
    return json.dumps(rows, indent=2)

@mcp.tool()
def run_turn(message: str) -> str:
    """
    Send a message to the running JL Engine (via A2A JSON-RPC) to execute a turn.
    Returns the engine's text response and updates the state.
    """
    import urllib.request
    import urllib.error

    url = "http://127.0.0.1:8082"
    payload = {
        "jsonrpc": "2.0",
        "id": "mcp_turn",
        "method": "tasks/send",
        "params": {
            "message": {
                "role": "user",
                "parts": [{"text": message}]
            }
        }
    }
    req_data = json.dumps(payload).encode("utf-8")
    headers = {"Content-Type": "application/json"}
    api_key = os.environ.get("A2A_API_KEY", "").strip()
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    req = urllib.request.Request(
        url,
        data=req_data,
        headers=headers,
    )
    try:
        # 120 second timeout for deep reasoning / tools execution models
        with urllib.request.urlopen(req, timeout=120) as response:
            res_data = json.loads(response.read().decode("utf-8"))
            if "error" in res_data:
                err_info = res_data["error"]
                if isinstance(err_info, dict):
                    return f"Error from engine (code {err_info.get('code')}): {err_info.get('message')}"
                return f"Error from engine: {err_info}"
            task = res_data.get("result", {})
            history = task.get("history", [])
            agent_replies = [h for h in history if h.get("role") == "ROLE_AGENT"]
            if agent_replies:
                parts = agent_replies[-1].get("parts", [])
                texts = [p.get("text", "") for p in parts if "text" in p]
                return "\n".join(texts)
            return "Turn executed, but no reply was found in history."
    except urllib.error.URLError as e:
        return f"Error connecting to JLEngine A2A server on port 8082: {e.reason}\nIs SparkByte/JLEngine running? Start it via 'julia sparkbyte.jl' to enable execution."
    except Exception as e:
        return f"Error: {e}"

# ── Ruida laser tools ──────────────────────────────────────────────────────────
def _ruida_swizzle(data: bytes, magic: int) -> bytes:
    out = bytearray(len(data))
    for i, b in enumerate(data):
        b ^= (b >> 7) & 0xFF
        b ^= (b << 7) & 0xFF
        b ^= (b >> 7) & 0xFF
        b ^= magic
        b  = (b + 1) & 0xFF
        out[i] = b
    return bytes(out)

def _ruida_unswizzle(data: bytes, magic: int) -> bytes:
    out = bytearray(len(data))
    for i, b in enumerate(data):
        b  = (b - 1) & 0xFF
        b ^= magic
        b ^= (b >> 7) & 0xFF
        b ^= (b << 7) & 0xFF
        b ^= (b >> 7) & 0xFF
        out[i] = b
    return bytes(out)

def _enc_coord(mm: float) -> bytes:
    v = int(abs(mm) * 1000)
    return bytes([(v >> s) & 0x7F for s in (28, 21, 14, 7, 0)])

def _enc_speed(mm_s: float) -> bytes:
    v = int(mm_s * 1000)
    return bytes([(v >> s) & 0x7F for s in (28, 21, 14, 7, 0)])

def _enc_power(pct: float) -> bytes:
    v = min(int(pct * 163.84), 0x3FFF)
    return bytes([(v >> 7) & 0x7F, v & 0x7F])

def _decode_response(resp: bytes, rcv_magic: int = 0x88) -> list[dict]:
    dec = _ruida_unswizzle(resp, rcv_magic)
    results = []
    i = 0
    while i + 6 < len(dec):
        code = dec[i]
        axis = dec[i + 1]
        v = 0
        for b in dec[i + 2:i + 7]:
            v = (v << 7) | b
        results.append({
            "code": f"0x{code:02X}",
            "axis": {0: "X", 1: "Y", 2: "Z", 3: "U"}.get(axis, str(axis)),
            "value_um": v,
            "value_mm": round(v / 1000, 3),
        })
        i += 7
    return results

@mcp.tool()
def ruida_status(port: str = "COM3") -> str:
    """
    Check Ruida laser controller connection status over serial.
    Returns port state (CTS/DSR) and any data the machine sends back.
    The machine responds with position data after receiving a job.
    Use ruida_send_job() to send a job and read positions back.
    port: COM port (default COM3)
    """
    try:
        import serial, time
    except ImportError:
        return json.dumps({"error": "pyserial not installed — run: pip install pyserial"})

    try:
        s = serial.Serial(port, 115200, timeout=2)
        s.rts = True; s.dtr = True
        time.sleep(0.2)
        cts = s.cts; dsr = s.dsr
        # Read any pending data
        pending = s.read(64)
        s.close()
        return json.dumps({
            "port": port,
            "connected": cts or dsr,
            "cts": cts,
            "dsr": dsr,
            "pending_bytes": pending.hex() if pending else "",
            "note": "CTS+DSR=True means machine is powered and connected. Use ruida_send_job() to send a job.",
        }, indent=2)
    except Exception as e:
        return json.dumps({"error": str(e), "port": port})

@mcp.tool()
def ruida_send_job(
    port: str = "COM3",
    filename: str = "MYJOB",
    origin_x_mm: float = 10.0,
    origin_y_mm: float = 10.0,
    width_mm: float = 100.0,
    height_mm: float = 50.0,
    speed_mm_s: float = 18.0,
    power_pct: float = 58.0,
    shape: str = "rect",
    auto_start: bool = False,
) -> str:
    """
    Send a laser job to the Ruida controller over serial.
    By default, the job is uploaded but not started. Set auto_start=true to also
    send START_PROCESS (0xD8 0x00) and begin cutting immediately.

    port: COM port (default COM3)
    filename: name shown on Ruida display (max 9 chars)
    origin_x_mm / origin_y_mm: job top-left corner on the bed (mm)
    width_mm / height_mm: job bounding box (mm)
    speed_mm_s: cut speed (mm/s, typical 15-20 for 6mm MDF)
    power_pct: laser power 0-100% — HARD LIMIT 60% on this machine
    shape: 'rect' = rectangle border | 'circle' = circle | 'cross' = crosshair test
    auto_start: if True, sends START_PROCESS after upload so the machine begins cutting immediately
    """
    import math

    numeric_args = {
        "origin_x_mm": origin_x_mm,
        "origin_y_mm": origin_y_mm,
        "width_mm": width_mm,
        "height_mm": height_mm,
        "speed_mm_s": speed_mm_s,
        "power_pct": power_pct,
    }
    if not all(
        isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)
        for value in numeric_args.values()
    ):
        return json.dumps({"error": "All dimensions, speed, and power must be finite numbers."})
    if origin_x_mm < 0 or origin_y_mm < 0:
        return json.dumps({"error": "Job origin coordinates must be non-negative."})
    if width_mm <= 0 or height_mm <= 0:
        return json.dumps({"error": "Job width and height must be greater than zero."})
    if not 0 < speed_mm_s <= 200:
        return json.dumps({"error": "Speed must be greater than 0 and at most 200mm/s."})
    if not 0 <= power_pct <= 60:
        return json.dumps({"error": "Power must be between 0 and the hard limit of 60%."})
    if not isinstance(auto_start, bool):
        return json.dumps({"error": "auto_start must be a boolean; set true only to start the job immediately."})
    if not isinstance(filename, str) or not filename or any(ord(char) < 0x20 or ord(char) > 0x7E for char in filename):
        return json.dumps({"error": "Filename must contain printable ASCII characters."})
    if shape not in ("rect", "circle", "cross"):
        return json.dumps({"error": f"Unknown shape '{shape}'. Use: rect | circle | cross"})

    try:
        import serial, time
    except ImportError:
        return json.dumps({"error": "pyserial not installed"})

    SND_MAGIC = 0x11
    RCV_MAGIC = 0x88
    ox, oy = origin_x_mm, origin_y_mm
    w, h   = width_mm, height_mm
    fname  = filename[:9]

    buf = bytearray()
    buf += b"\xD8\x12"                                           # RD file start
    buf += b"\xE7\x01" + fname.encode() + b"\x00"              # SET_FILENAME
    buf += b"\xE7\x50" + _enc_coord(ox)     + _enc_coord(oy)   # DOC_MIN
    buf += b"\xE7\x51" + _enc_coord(ox + w) + _enc_coord(oy + h) # DOC_MAX
    buf += b"\xC9\x02" + _enc_speed(speed_mm_s)               # speed
    buf += b"\xC6\x01" + _enc_power(max(power_pct - 3, 0))    # min power
    buf += b"\xC6\x02" + _enc_power(power_pct)                # max power
    buf += b"\xCA\x06\x00"                                     # cut mode

    def move(x, y): return bytes(b"\x88") + _enc_coord(x) + _enc_coord(y)
    def cut(x, y):  return bytes(b"\xA8") + _enc_coord(x) + _enc_coord(y)

    if shape == "rect":
        CR = min(8.0, w / 4, h / 4)
        buf += move(ox + CR, oy)
        buf += cut(ox + w - CR, oy)
        buf += cut(ox + w, oy + CR)
        buf += cut(ox + w, oy + h - CR)
        buf += cut(ox + w - CR, oy + h)
        buf += cut(ox + CR, oy + h)
        buf += cut(ox, oy + h - CR)
        buf += cut(ox, oy + CR)
        buf += cut(ox + CR, oy)
    elif shape == "circle":
        r = min(w, h) / 2
        cx, cy = ox + w / 2, oy + h / 2
        segs = 64
        for i in range(segs + 1):
            a = 2 * math.pi * i / segs
            px, py = cx + r * math.cos(a), cy + r * math.sin(a)
            buf += (move if i == 0 else cut)(px, py)
    elif shape == "cross":
        cx, cy = ox + w / 2, oy + h / 2
        buf += move(ox, cy);     buf += cut(ox + w, cy)
        buf += move(cx, oy);     buf += cut(cx, oy + h)
    else:
        return json.dumps({"error": f"Unknown shape '{shape}'. Use: rect | circle | cross"})

    buf += move(0, 0)
    buf += b"\xD7"   # END_OF_FILE

    payload = _ruida_swizzle(bytes(buf), SND_MAGIC)

    try:
        s = serial.Serial(port, 115200, timeout=5)
        s.rts = True; s.dtr = True
        time.sleep(0.2)
        for i in range(0, len(payload), 1000):
            s.write(payload[i:i + 1000])
            time.sleep(0.01)
        time.sleep(1.0)
        resp = s.read(256)

        start_resp = b""
        if auto_start:
            # Send START_PROCESS (0xD8 0x00) — the programmatic equivalent of pressing Start on the panel
            start_cmd = _ruida_swizzle(bytes([0xD8, 0x00]), SND_MAGIC)
            s.write(start_cmd)
            time.sleep(0.5)
            start_resp = s.read(64)

        s.close()
    except Exception as e:
        return json.dumps({"error": str(e)})

    positions = _decode_response(resp, RCV_MAGIC) if resp else []
    result = {
        "sent_bytes": len(payload),
        "filename": fname,
        "shape": shape,
        "speed_mm_s": speed_mm_s,
        "power_pct": power_pct,
        "origin_mm": [ox, oy],
        "size_mm": [w, h],
        "response_bytes": len(resp),
        "positions_after": positions,
        "auto_started": auto_start,
        "start_response_bytes": len(start_resp),
        "start_response_hex": start_resp.hex() if start_resp else "",
        "status": "started" if (auto_start and start_resp) else ("job_sent" if resp else "no_response"),
    }
    return json.dumps(result, indent=2)

# ── Ruida: arbitrary vector jobs (SVG or polylines) ────────────────────────────
import math
import re

# Bed limits. Defaults match an LC1390-class bed (1300 x 900 mm); override per machine.
_RUIDA_BED_X_MM = float(os.environ.get("RUIDA_BED_X_MM", "1300"))
_RUIDA_BED_Y_MM = float(os.environ.get("RUIDA_BED_Y_MM", "900"))
_RUIDA_MAX_POINTS = 200_000
_RUIDA_OPTIMIZE_MAX_PATHS = 2000   # nearest-neighbour ordering is O(n^2); skip above this

_SVG_NUM = re.compile(r"[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?")
_SVG_TOKEN = re.compile(r"[MmLlHhVvCcSsQqTtZzAa]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?")


def _flatten_svg_path(d: str, steps: int = 16) -> list:
    """Flatten an SVG path 'd' string into polylines. Arcs (A) are rejected."""
    tokens = _SVG_TOKEN.findall(d)
    subpaths: list = []
    cur: list = []
    i = 0
    cmd = None
    x = y = sx = sy = 0.0
    lcx = lcy = None
    lkind = ""

    def num() -> float:
        nonlocal i
        if i >= len(tokens) or tokens[i].isalpha():
            raise ValueError("malformed SVG path data: missing number")
        v = float(tokens[i])
        i += 1
        return v

    while i < len(tokens):
        t = tokens[i]
        if t.isalpha():
            cmd = t
            i += 1
            if cmd in "Zz":
                if cur:
                    cur.append((sx, sy))
                if len(cur) > 1:
                    subpaths.append(cur)
                cur = []
                x, y = sx, sy
                lkind = ""
                continue
        elif cmd is None:
            raise ValueError("malformed SVG path data: must start with a command")
        rel = cmd.islower()
        c = cmd.upper()
        if c == "A":
            raise ValueError("SVG arc (A) commands are not supported; convert the artwork to plain paths first")
        if c == "M":
            nx, ny = num(), num()
            if rel:
                nx += x
                ny += y
            if len(cur) > 1:
                subpaths.append(cur)
            x, y = nx, ny
            sx, sy = x, y
            cur = [(x, y)]
            cmd = "l" if rel else "L"   # extra coordinate pairs after M are implicit lineto
            lkind = ""
            continue
        if not cur:
            cur = [(x, y)]
        if c == "L":
            nx, ny = num(), num()
            if rel:
                nx += x
                ny += y
            cur.append((nx, ny))
            x, y = nx, ny
            lkind = ""
        elif c == "H":
            nx = num()
            nx = nx + x if rel else nx
            cur.append((nx, y))
            x = nx
            lkind = ""
        elif c == "V":
            ny = num()
            ny = ny + y if rel else ny
            cur.append((x, ny))
            y = ny
            lkind = ""
        elif c in ("C", "S"):
            if c == "C":
                x1, y1 = num(), num()
                if rel:
                    x1 += x
                    y1 += y
            else:
                x1, y1 = (2 * x - lcx, 2 * y - lcy) if lkind == "C" else (x, y)
            x2, y2, nx, ny = num(), num(), num(), num()
            if rel:
                x2 += x
                y2 += y
                nx += x
                ny += y
            for k in range(1, steps + 1):
                tt = k / steps
                u = 1 - tt
                cur.append((
                    u ** 3 * x + 3 * u * u * tt * x1 + 3 * u * tt * tt * x2 + tt ** 3 * nx,
                    u ** 3 * y + 3 * u * u * tt * y1 + 3 * u * tt * tt * y2 + tt ** 3 * ny,
                ))
            lcx, lcy, lkind = x2, y2, "C"
            x, y = nx, ny
        elif c in ("Q", "T"):
            if c == "Q":
                x1, y1 = num(), num()
                if rel:
                    x1 += x
                    y1 += y
            else:
                x1, y1 = (2 * x - lcx, 2 * y - lcy) if lkind == "Q" else (x, y)
            nx, ny = num(), num()
            if rel:
                nx += x
                ny += y
            for k in range(1, steps + 1):
                tt = k / steps
                u = 1 - tt
                cur.append((
                    u * u * x + 2 * u * tt * x1 + tt * tt * nx,
                    u * u * y + 2 * u * tt * y1 + tt * tt * ny,
                ))
            lcx, lcy, lkind = x1, y1, "Q"
            x, y = nx, ny
        else:
            raise ValueError(f"unsupported SVG path command '{cmd}'")
    if len(cur) > 1:
        subpaths.append(cur)
    return subpaths


def _svg_to_polylines(svg: str, steps: int = 16):
    """Parse SVG text into polylines. Returns (polylines, ignored_tag_names)."""
    import xml.etree.ElementTree as ET

    upper = svg.upper()
    if "<!DOCTYPE" in upper or "<!ENTITY" in upper:
        raise ValueError("SVG with DOCTYPE/ENTITY declarations is not accepted")
    root = ET.fromstring(svg)

    def attr(a: dict, key: str, default: float = 0.0) -> float:
        m = _SVG_NUM.search(a.get(key, ""))
        return float(m.group()) if m else default

    polys: list = []
    ignored: set = set()
    for el in root.iter():
        tag = el.tag.rsplit("}", 1)[-1]
        a = el.attrib
        if "transform" in a:
            raise ValueError(
                "SVG transforms are not supported (geometry would be silently wrong). "
                "Flatten them first, e.g. `vpype read in.svg write out.svg`."
            )
        if tag == "path":
            polys.extend(_flatten_svg_path(a.get("d", ""), steps))
        elif tag == "line":
            polys.append([(attr(a, "x1"), attr(a, "y1")), (attr(a, "x2"), attr(a, "y2"))])
        elif tag in ("polyline", "polygon"):
            nums = [float(n) for n in _SVG_NUM.findall(a.get("points", ""))]
            pts = list(zip(nums[0::2], nums[1::2]))
            if tag == "polygon" and pts:
                pts.append(pts[0])
            if len(pts) > 1:
                polys.append(pts)
        elif tag == "rect":
            rx, ry, rw, rh = attr(a, "x"), attr(a, "y"), attr(a, "width"), attr(a, "height")
            if rw > 0 and rh > 0:
                polys.append([(rx, ry), (rx + rw, ry), (rx + rw, ry + rh), (rx, ry + rh), (rx, ry)])
        elif tag in ("circle", "ellipse"):
            cx, cy = attr(a, "cx"), attr(a, "cy")
            erx = attr(a, "r") if tag == "circle" else attr(a, "rx")
            ery = erx if tag == "circle" else attr(a, "ry")
            if erx > 0 and ery > 0:
                polys.append([
                    (cx + erx * math.cos(2 * math.pi * k / 64), cy + ery * math.sin(2 * math.pi * k / 64))
                    for k in range(65)
                ])
        elif tag in ("text", "image", "use", "foreignObject"):
            ignored.add(tag)
    return polys, sorted(ignored)


def _order_paths(polys: list) -> list:
    """Greedy nearest-neighbour ordering (reversing paths when cheaper) to cut travel time."""
    if len(polys) < 2 or len(polys) > _RUIDA_OPTIMIZE_MAX_PATHS:
        return polys
    remaining = list(range(len(polys)))
    ordered = []
    px, py = 0.0, 0.0
    while remaining:
        best, best_d = None, float("inf")
        for idx in remaining:
            pl = polys[idx]
            d0 = (pl[0][0] - px) ** 2 + (pl[0][1] - py) ** 2
            d1 = (pl[-1][0] - px) ** 2 + (pl[-1][1] - py) ** 2
            if d0 < best_d:
                best, best_d = (idx, False), d0
            if d1 < best_d:
                best, best_d = (idx, True), d1
        idx, rev = best
        remaining.remove(idx)
        pl = polys[idx][::-1] if rev else polys[idx]
        ordered.append(pl)
        px, py = pl[-1]
    return ordered


def _path_lengths(polys: list) -> tuple:
    """(cut_length_mm, travel_length_mm) for polylines in the given order, travel starting at (0, 0)."""
    cut = travel = 0.0
    px, py = 0.0, 0.0
    for pl in polys:
        travel += math.hypot(pl[0][0] - px, pl[0][1] - py)
        for a, b in zip(pl, pl[1:]):
            cut += math.hypot(b[0] - a[0], b[1] - a[1])
        px, py = pl[-1]
    return cut, travel


@mcp.tool()
def ruida_send_paths(
    svg: str = "",
    paths: list[list[list[float]]] | None = None,
    port: str = "COM3",
    filename: str = "MYJOB",
    origin_x_mm: float = 10.0,
    origin_y_mm: float = 10.0,
    width_mm: float = 100.0,
    height_mm: float = 100.0,
    speed_mm_s: float = 40.0,
    power_pct: float = 25.0,
    optimize: bool = True,
    curve_steps: int = 16,
    dry_run: bool = False,
    auto_start: bool = False,
) -> str:
    """
    Send arbitrary vector artwork to the Ruida laser controller.

    Provide EITHER svg (SVG text) OR paths (a list of polylines, each a list of [x, y] points).
    Artwork is scaled uniformly to fit inside the width_mm x height_mm box (centred) whose top-left
    corner is at origin_x_mm / origin_y_mm, then uploaded as vector line work (cut/score).
    Uploads but does NOT start the job unless auto_start=true. dry_run=true validates and reports
    stats (path count, lengths, bounding box) without touching the serial port.

    Supported SVG: path (M L H V C S Q T Z, absolute/relative), line, polyline, polygon, rect,
    circle, ellipse. NOT supported: arcs (A), transforms, text, images. Raster fills/engraving are
    not supported; this sends vector lines only.

    speed_mm_s / power_pct default to conservative scoring values; raise for cutting.
    power_pct: HARD LIMIT 60% on this machine. The job must fit the machine bed
    (RUIDA_BED_X_MM / RUIDA_BED_Y_MM, default 1300 x 900).
    """
    numeric = {
        "origin_x_mm": origin_x_mm, "origin_y_mm": origin_y_mm,
        "width_mm": width_mm, "height_mm": height_mm,
        "speed_mm_s": speed_mm_s, "power_pct": power_pct,
    }
    if not all(isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) for v in numeric.values()):
        return json.dumps({"error": "All dimensions, speed, and power must be finite numbers."})
    if origin_x_mm < 0 or origin_y_mm < 0:
        return json.dumps({"error": "Job origin coordinates must be non-negative."})
    if width_mm <= 0 or height_mm <= 0:
        return json.dumps({"error": "Job width and height must be greater than zero."})
    if origin_x_mm + width_mm > _RUIDA_BED_X_MM or origin_y_mm + height_mm > _RUIDA_BED_Y_MM:
        return json.dumps({"error": f"Job does not fit the bed ({_RUIDA_BED_X_MM:g} x {_RUIDA_BED_Y_MM:g} mm)."})
    if not 0 < speed_mm_s <= 200:
        return json.dumps({"error": "Speed must be greater than 0 and at most 200mm/s."})
    if not 0 <= power_pct <= 60:
        return json.dumps({"error": "Power must be between 0 and the hard limit of 60%."})
    if not isinstance(auto_start, bool) or not isinstance(dry_run, bool) or not isinstance(optimize, bool):
        return json.dumps({"error": "auto_start, dry_run, and optimize must be booleans."})
    if isinstance(curve_steps, bool) or not isinstance(curve_steps, int) or not 2 <= curve_steps <= 64:
        return json.dumps({"error": "curve_steps must be an integer between 2 and 64."})
    if not isinstance(filename, str) or not filename or any(ord(ch) < 0x20 or ord(ch) > 0x7E for ch in filename):
        return json.dumps({"error": "Filename must contain printable ASCII characters."})
    if bool(svg) == bool(paths):
        return json.dumps({"error": "Provide exactly one of svg or paths."})

    ignored: list = []
    try:
        if svg:
            polys, ignored = _svg_to_polylines(svg, curve_steps)
        else:
            polys = []
            for pl in paths:
                pts = [(float(p[0]), float(p[1])) for p in pl]
                if len(pts) > 1:
                    polys.append(pts)
    except Exception as e:
        return json.dumps({"error": f"Could not read artwork: {e}"})

    # Drop non-finite points and consecutive duplicates (zero-length moves).
    clean: list = []
    for pl in polys:
        out: list = []
        for p in pl:
            if not (math.isfinite(p[0]) and math.isfinite(p[1])):
                return json.dumps({"error": "Artwork contains non-finite coordinates."})
            if not out or p != out[-1]:
                out.append(p)
        if len(out) > 1:
            clean.append(out)
    polys = clean
    if not polys:
        return json.dumps({"error": "No drawable paths found in the artwork."})
    total_points = sum(len(pl) for pl in polys)
    if total_points > _RUIDA_MAX_POINTS:
        return json.dumps({"error": f"Artwork has {total_points} points; limit is {_RUIDA_MAX_POINTS}. Simplify it first."})

    xs = [p[0] for pl in polys for p in pl]
    ys = [p[1] for pl in polys for p in pl]
    minx, maxx, miny, maxy = min(xs), max(xs), min(ys), max(ys)
    bw, bh = maxx - minx, maxy - miny
    if bw <= 0 and bh <= 0:
        return json.dumps({"error": "Artwork has zero size."})
    scale = min(width_mm / bw if bw > 0 else float("inf"), height_mm / bh if bh > 0 else float("inf"))
    off_x = origin_x_mm + (width_mm - bw * scale) / 2
    off_y = origin_y_mm + (height_mm - bh * scale) / 2
    placed = [[(off_x + (px - minx) * scale, off_y + (py - miny) * scale) for px, py in pl] for pl in polys]

    naive_cut, naive_travel = _path_lengths(placed)
    if optimize:
        placed = _order_paths(placed)
    cut_len, travel_len = _path_lengths(placed)

    pxs = [p[0] for pl in placed for p in pl]
    pys = [p[1] for pl in placed for p in pl]
    bx0, bx1, by0, by1 = min(pxs), max(pxs), min(pys), max(pys)
    if bx0 < 0 or by0 < 0 or bx1 > _RUIDA_BED_X_MM or by1 > _RUIDA_BED_Y_MM:
        return json.dumps({"error": "Placed artwork falls outside the machine bed."})

    stats = {
        "filename": filename[:9],
        "paths": len(placed),
        "points": total_points,
        "scale": round(scale, 6),
        "bbox_mm": [round(bx0, 3), round(by0, 3), round(bx1, 3), round(by1, 3)],
        "cut_length_mm": round(cut_len, 1),
        "est_cut_seconds": round(cut_len / speed_mm_s, 1),
        "travel_mm": round(travel_len, 1),
        "travel_mm_unoptimized": round(naive_travel, 1),
        "speed_mm_s": speed_mm_s,
        "power_pct": power_pct,
        "ignored_elements": ignored,
    }
    if dry_run:
        stats["status"] = "dry_run"
        stats["auto_started"] = False
        return json.dumps(stats, indent=2)

    SND_MAGIC = 0x11
    RCV_MAGIC = 0x88
    buf = bytearray()
    buf += b"\xD8\x12"
    buf += b"\xE7\x01" + filename[:9].encode() + b"\x00"
    buf += b"\xE7\x50" + _enc_coord(bx0) + _enc_coord(by0)
    buf += b"\xE7\x51" + _enc_coord(bx1) + _enc_coord(by1)
    buf += b"\xC9\x02" + _enc_speed(speed_mm_s)
    buf += b"\xC6\x01" + _enc_power(max(power_pct - 3, 0))
    buf += b"\xC6\x02" + _enc_power(power_pct)
    buf += b"\xCA\x06\x00"
    for pl in placed:
        buf += b"\x88" + _enc_coord(pl[0][0]) + _enc_coord(pl[0][1])
        for px, py in pl[1:]:
            buf += b"\xA8" + _enc_coord(px) + _enc_coord(py)
    buf += b"\x88" + _enc_coord(0) + _enc_coord(0)
    buf += b"\xD7"
    payload = _ruida_swizzle(bytes(buf), SND_MAGIC)

    try:
        import serial, time
    except ImportError:
        return json.dumps({"error": "pyserial not installed"})
    try:
        s = serial.Serial(port, 115200, timeout=5)
        s.rts = True
        s.dtr = True
        time.sleep(0.2)
        for i in range(0, len(payload), 1000):
            s.write(payload[i:i + 1000])
            time.sleep(0.01)
        time.sleep(1.0)
        resp = s.read(256)
        start_resp = b""
        if auto_start:
            s.write(_ruida_swizzle(bytes([0xD8, 0x00]), SND_MAGIC))
            time.sleep(0.5)
            start_resp = s.read(64)
        s.close()
    except Exception as e:
        return json.dumps({"error": str(e)})

    stats.update({
        "sent_bytes": len(payload),
        "response_bytes": len(resp),
        "positions_after": _decode_response(resp, RCV_MAGIC) if resp else [],
        "auto_started": auto_start,
        "start_response_bytes": len(start_resp),
        "status": "started" if (auto_start and start_resp) else ("job_sent" if resp else "no_response"),
    })
    return json.dumps(stats, indent=2)

# ── Entry ──────────────────────────────────────────────────────────────────────
if __name__ == "__main__":
    mcp.run(transport="stdio")
