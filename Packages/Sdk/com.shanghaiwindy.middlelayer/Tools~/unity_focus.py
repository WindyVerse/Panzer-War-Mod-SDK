#!/usr/bin/env python3
"""Bring the Unity editor to the foreground from outside, and drive a compile through it.

Unity only imports changed files (and recompiles scripts) when its window regains focus, and
while it sits in the background the editor loop is throttled to ~4 ticks/s. An agent editing
code from a terminal therefore never gets a compile unless something focuses Unity. This
script does that with Win32 only - no Unity API, no debug server required - and optionally
waits for the compile that the focus kicks off, restoring the previously focused window so
the person at the machine is not thrown out of what they were doing.

  python Tools/unity_focus.py                 focus Unity, print what got focused
  python Tools/unity_focus.py --compile       focus, wait for refresh + compile + reload, report errors
  python Tools/unity_focus.py --wait-only     do not touch focus, just wait for a compile in flight
  python Tools/unity_focus.py --status        where is focus, is the debug server up, what is uncompiled

Exit codes: 0 ok / nothing to compile, 1 compile errors, 2 Unity not found or timed out.
"""

import argparse
import ctypes
import json
import ctypes.wintypes as wt
import os
import re
import subprocess
import sys
import threading
import time
import urllib.request

user32 = ctypes.windll.user32
kernel32 = ctypes.windll.kernel32

SW_RESTORE = 9
SW_MINIMIZE = 6
VK_MENU = 0x12
KEYEVENTF_KEYUP = 0x0002
PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
WNDENUMPROC = ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)

DEFAULT_PORT = 19840
PORT_ATTEMPTS = 10  # GameDebugServer.PortAttempts: 19840, then the next free one
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACKAGES_DIR = os.path.join(REPO_ROOT, "Packages")
PORT_CACHE = os.path.join(os.environ.get("LOCALAPPDATA", os.path.expanduser("~")), "Temp", "unity_focus_ports.json")
EDITOR_LOG = os.path.join(os.environ.get("LOCALAPPDATA", ""), "Unity", "Editor", "Editor.log")

# Editor.log markers. The "Total:" line for a RefreshV2 is written last, after the domain reload.
RE_REFRESH_START = re.compile(r"Asset Pipeline Refresh|Refresh completed|Start importing|Finished compiling graph|Reloading assemblies|error CS\d+|Compilation failed|Shader error in")
RE_REFRESH_DONE = re.compile(r"Asset Pipeline Refresh \(id=[0-9a-f]+\): Total: ([0-9.]+) seconds - Initiated by RefreshV2")
RE_RELOAD = re.compile(r"Reloading assemblies")
RE_RELOADED = re.compile(r"Mono: successfully reloaded assembly|Domain Reload Profiling")
RE_ERROR = re.compile(r"error CS\d+|Shader error in|Compilation failed")


def log(msg):
    print(f"[unity_focus] {msg}", flush=True)


# ---------------------------------------------------------------- window lookup

def window_title(hwnd):
    n = user32.GetWindowTextLengthW(hwnd)
    if n == 0:
        return ""
    buf = ctypes.create_unicode_buffer(n + 1)
    user32.GetWindowTextW(hwnd, buf, n + 1)
    return buf.value


def window_pid(hwnd):
    pid = wt.DWORD()
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    return pid.value


def process_exe(pid):
    handle = kernel32.OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, False, pid)
    if not handle:
        return ""
    try:
        buf = ctypes.create_unicode_buffer(1024)
        size = wt.DWORD(1024)
        if kernel32.QueryFullProcessImageNameW(handle, 0, buf, ctypes.byref(size)):
            return buf.value
        return ""
    finally:
        kernel32.CloseHandle(handle)


def find_unity_windows():
    found = []

    def cb(hwnd, _):
        if not user32.IsWindowVisible(hwnd):
            return True
        title = window_title(hwnd)
        if not title:
            return True
        pid = window_pid(hwnd)
        if os.path.basename(process_exe(pid)).lower() != "unity.exe":
            return True
        # The main window says "<project> - <scene> - <platform> - Unity <version>"; the busy
        # "Hold on" popup and the splash do not.
        if " - Unity " not in title and "Unity 20" not in title and "Unity 6" not in title:
            return True
        found.append((hwnd, pid, title))
        return True

    user32.EnumWindows(WNDENUMPROC(cb), 0)
    return found


def pick_unity(project, project_path):
    """Choose the editor window to drive. Returns ((hwnd, pid, title, project_path), []) or
    (None, candidates). With several editors open and nothing explicit, the one whose project
    references this repository wins; ambiguity is an error, never a silent first-in-list."""
    windows = find_unity_windows()
    if project:
        windows = [w for w in windows if project.lower() in w[2].lower()]
    if not windows:
        return None, []
    windows.sort(key=lambda w: w[2])
    if len(windows) == 1 and not project_path:
        hwnd, pid, title = windows[0]
        return (hwnd, pid, title, project_path_of(pid, title)), []
    described = [(w, project_path_of(w[1], w[2])) for w in windows]
    if project_path:
        chosen = [d for d in described if norm(d[1]) == norm(project_path)]
    else:
        chosen = [d for d in described if project_owns_repo(d[1])]
    if len(chosen) == 1:
        (hwnd, pid, title), path = chosen[0]
        return (hwnd, pid, title, path), []
    return None, described


def norm(p):
    return os.path.normcase(os.path.normpath(p)) if p else ""


def project_owns_repo(project_path):
    # The Unity project whose manifest has file: packages in this repository's Packages/ is
    # the one these sources compile into.
    manifest = os.path.join(project_path or "", "Packages", "manifest.json")
    try:
        with open(manifest, encoding="utf-8") as f:
            deps = json.load(f).get("dependencies", {})
    except Exception:
        return False
    for ref in deps.values():
        if isinstance(ref, str) and ref.startswith("file:"):
            pkg = os.path.normpath(os.path.join(project_path, "Packages", ref[5:]))
            if norm(os.path.dirname(pkg)) == norm(PACKAGES_DIR):
                return True
    return False

def project_path_of(pid, title):
    # Unity Hub launches the editor with -projectPath; that is the truth. Fall back to the
    # title's first segment: one of this repo's shells, or a checkout next to this one.
    try:
        out = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             f"(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').CommandLine"],
            capture_output=True, text=True, timeout=15).stdout
        m = re.search(r'-projectPath\s+"?([^"]+?)"?(?:\s+-|\s*$)', out.strip())
        if m and os.path.isdir(m.group(1)):
            return os.path.normpath(m.group(1))
    except Exception:
        pass
    name = title.split(" - ")[0].strip()
    for guess in (os.path.join(REPO_ROOT, "Projects", name), os.path.join(os.path.dirname(REPO_ROOT), name)):
        if name and os.path.isdir(os.path.join(guess, "Assets")):
            return guess
    return None


# ---------------------------------------------------------------- focus

def _try_set_foreground(hwnd, attach):
    if user32.IsIconic(hwnd):
        user32.ShowWindow(hwnd, SW_RESTORE)
    fg = user32.GetForegroundWindow()
    if fg == hwnd:
        return True
    cur = kernel32.GetCurrentThreadId()
    fg_thread = user32.GetWindowThreadProcessId(fg, None) if fg else 0
    attached = False
    if attach and fg_thread and fg_thread != cur:
        attached = bool(user32.AttachThreadInput(cur, fg_thread, True))
    try:
        # A synthesized Alt tap counts as "this process received the last input", which is
        # one of the conditions Windows accepts for stealing the foreground.
        user32.keybd_event(VK_MENU, 0, 0, 0)
        user32.keybd_event(VK_MENU, 0, KEYEVENTF_KEYUP, 0)
        user32.AllowSetForegroundWindow(-1)
        user32.BringWindowToTop(hwnd)
        user32.SetForegroundWindow(hwnd)
    finally:
        if attached:
            user32.AttachThreadInput(cur, fg_thread, False)
    time.sleep(0.15)
    return user32.GetForegroundWindow() == hwnd


def force_foreground(hwnd, attempts=4):
    # Runs on a worker so a Win32 call against a hung foreground thread cannot wedge us.
    result = {"ok": False}

    def work():
        for i in range(attempts):
            if _try_set_foreground(hwnd, attach=(i % 2 == 1)):
                result["ok"] = True
                return
            if i == attempts - 1:
                user32.SwitchToThisWindow(hwnd, True)
                time.sleep(0.2)
                result["ok"] = user32.GetForegroundWindow() == hwnd
            time.sleep(0.25)

    t = threading.Thread(target=work, daemon=True)
    t.start()
    t.join(6)
    return result["ok"]


def reactivate(hwnd):
    # Unity already had focus, so no activation event will come. Bounce through the shell
    # tray so Windows sends WM_ACTIVATEAPP again; minimizing is the visible last resort.
    tray = user32.FindWindowW("Shell_TrayWnd", None)
    if tray and force_foreground(tray, attempts=2):
        time.sleep(0.2)
        return force_foreground(hwnd)
    user32.ShowWindow(hwnd, SW_MINIMIZE)
    time.sleep(0.3)
    user32.ShowWindow(hwnd, SW_RESTORE)
    return force_foreground(hwnd)


# ---------------------------------------------------------------- debug server / log probes

def http(port, path, timeout):
    try:
        with urllib.request.urlopen(f"http://localhost:{port}/{path}", timeout=timeout) as r:
            return r.read().decode("utf-8", "replace")
    except Exception:
        return None


def server_alive(port):
    return http(port, "help", 1.5) is not None


def editor_status(port, timeout=3):
    # /editor_status is the editor's own account of compile/play state; it is authoritative
    # where Editor.log is not (two editors share one log file).
    text = http(port, "editor_status", timeout)
    if not text:
        return None
    try:
        data = json.loads(text)
    except ValueError:
        return None
    return data if isinstance(data, dict) and "compiling" in data else None


def status_line(st):
    last = st.get("lastCompile") or {}
    errors = last.get("errors") or []
    return (f"playing={st.get('playing')} paused={st.get('paused')} compiling={st.get('compiling')} "
            f"updating={st.get('updating')} failed={st.get('scriptCompilationFailed')} scene={st.get('scene')} "
            f"lastCompileErrors={len(errors)}")


def server_status(port):
    st = editor_status(port, 10)
    return status_line(st) if st is not None else None


def _read_port_cache():
    try:
        with open(PORT_CACHE, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def _write_port_cache(project_path, port):
    cache = _read_port_cache()
    cache[norm(project_path)] = port
    try:
        with open(PORT_CACHE, "w", encoding="utf-8") as f:
            json.dump(cache, f)
    except Exception:
        pass


def find_port(project_path, explicit):
    """Which port is this project's debug server on. Probe 19840-19849 in parallel and match
    editor_status.projectPath; while the server is down (compiling) fall back to the port it
    used last time, then to the default."""
    if explicit:
        return explicit, "given"
    answers = {}

    def probe(p):
        st = editor_status(p, 1.5)
        if st is not None:
            answers[p] = st

    threads = [threading.Thread(target=probe, args=(p,), daemon=True)
               for p in range(DEFAULT_PORT, DEFAULT_PORT + PORT_ATTEMPTS)]
    for t in threads:
        t.start()
    for t in threads:
        t.join(3)
    for p in sorted(answers):
        if norm(answers[p].get("projectPath")) == norm(project_path):
            _write_port_cache(project_path, p)
            return p, "editor_status.projectPath"
    if len(answers) == 1 and not next(iter(answers.values())).get("projectPath"):
        return next(iter(answers)), "only server up (no projectPath)"
    cached = _read_port_cache().get(norm(project_path))
    if cached:
        return cached, "last known (server not answering)"
    return DEFAULT_PORT, "default (no server reports this project)"


def log_size():
    try:
        return os.path.getsize(EDITOR_LOG)
    except OSError:
        return -1


def log_since(mark):
    if mark < 0:
        return ""
    try:
        with open(EDITOR_LOG, "rb") as f:
            f.seek(mark)
            return f.read().decode("utf-8", "replace")
    except OSError:
        return ""


def newest_dll(project_path):
    folder = os.path.join(project_path or "", "Library", "ScriptAssemblies")
    if not project_path or not os.path.isdir(folder):
        return 0.0
    newest = 0.0
    for name in os.listdir(folder):
        if name.endswith(".dll"):
            newest = max(newest, os.path.getmtime(os.path.join(folder, name)))
    return newest


def uncompiled_sources(roots, since):
    hits = []
    for root in roots:
        if not root or not os.path.isdir(root):
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = [d for d in dirnames if d not in ("node_modules", ".git", "Library", "Temp", "obj", "bin")]
            for fn in filenames:
                if fn.endswith(".cs"):
                    p = os.path.join(dirpath, fn)
                    try:
                        if os.path.getmtime(p) > since:
                            hits.append(p)
                    except OSError:
                        pass
    return hits


def extract_errors(segment):
    seen = []
    for line in segment.splitlines():
        if RE_ERROR.search(line):
            line = line.strip()
            if line not in seen:
                seen.append(line)
    return seen


# ---------------------------------------------------------------- compile wait

def wait_compile(args, project_path, log_mark, dll_mark, server_was_alive, restore_cb):
    """Watch Editor.log / ScriptAssemblies / the debug server until the refresh started by a
    focus (or by someone else) has finished. Returns (exit_code, summary)."""
    t0 = time.time()
    started = False
    started_via = None
    server_down = False
    reload_seen = False
    restored = False

    st_started_at = None
    while time.time() - t0 < args.timeout:
        seg = log_since(log_mark)
        dll_now = newest_dll(project_path)
        alive = server_alive(args.port) if server_was_alive else False
        if server_was_alive and not alive:
            # The server may come back from the reload on another port.
            args.port, _ = find_port(project_path, None)
            alive = server_alive(args.port)
        st = editor_status(args.port) if alive else None

        if not started:
            if st is not None and (st.get("compiling") or st.get("updating")):
                started, started_via = True, "editor_status"
            elif RE_REFRESH_START.search(seg):
                started, started_via = True, "editor.log"
            elif server_was_alive and not alive:
                started, started_via = True, "debug server went down"
            elif dll_now > dll_mark:
                started, started_via = True, "ScriptAssemblies changed"
            if started:
                st_started_at = time.time()
                log(f"refresh started ({started_via}) after {time.time() - t0:.1f}s")
            elif time.time() - t0 > args.start_timeout:
                return None
            else:
                time.sleep(0.4)
                continue

        if server_was_alive and not alive:
            server_down = True
        if RE_RELOAD.search(seg) or dll_now > dll_mark:
            reload_seen = True

        if args.restore == "start" and not restored:
            restore_cb()
            restored = True

        # Done when the RefreshV2 total line is in, no reload is still pending, and the debug
        # server (if it was up) has come back after the reload.
        done_match = None
        for m in RE_REFRESH_DONE.finditer(seg):
            done_match = m
        log_done = done_match is not None and (
            not RE_RELOAD.search(seg[done_match.end():]) and
            (not RE_RELOAD.search(seg[:done_match.start()]) or RE_RELOADED.search(seg[:done_match.start()])))
        dll_done = dll_now > dll_mark and time.time() - dll_now > 3
        server_back = (not server_was_alive) or alive
        # The editor's own word: not compiling, not importing, and it has been so for a moment
        # after the refresh began (a reload restarts the server with compiling=False at once).
        st_done = (st is not None and not st.get("compiling") and not st.get("updating")
                   and st_started_at is not None and time.time() - st_started_at > 2.0
                   and (server_down or dll_now > dll_mark or reload_seen or st.get("scriptCompilationFailed")))
        if (log_done or (not seg and dll_done) or st_done) and server_back:
            errors = extract_errors(seg)
            if st is not None and st.get("scriptCompilationFailed"):
                for line in (st.get("lastCompile") or {}).get("errors") or []:
                    if line not in errors:
                        errors.append(line)
            if args.restore == "done" and not restored:
                restore_cb()
                restored = True
            status = server_status(args.port) if server_was_alive else None
            return errors, reload_seen, time.time() - t0, status, started_via
        time.sleep(0.5)

    return "timeout"


# ---------------------------------------------------------------- main

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--project", default="", help="substring of the Unity window title (project name)")
    ap.add_argument("--project-path", default="", help="Unity project folder (default: from the editor's -projectPath)")
    ap.add_argument("--port", type=int, default=int(os.environ.get("UNITY_DEBUG_PORT", 0)) or None,
                    help="debug server port (default: probe 19840-19849 for the editor of this project)")
    ap.add_argument("--compile", action="store_true", help="after focusing, wait for the refresh/compile/reload to finish")
    ap.add_argument("--wait-only", action="store_true", help="do not touch focus; wait for a compile already in flight")
    ap.add_argument("--status", action="store_true", help="report focus, server, and uncompiled sources; change nothing")
    ap.add_argument("--restore", choices=["start", "done", "never"], default="start",
                    help="give focus back to the previous window when the refresh starts (default), when it is done, or never")
    ap.add_argument("--timeout", type=float, default=300, help="seconds to wait for the compile (default 300)")
    ap.add_argument("--start-timeout", type=float, default=12, help="seconds to wait for the refresh to begin (default 12)")
    ap.add_argument("--src", action="append", default=[], help="source roots for --status uncompiled check (repeatable)")
    ap.add_argument("--no-mcp-fallback", action="store_true", help="never call the debug server's Refresh when focus did not trigger one")
    args = ap.parse_args()
    # Compared against the absolute -projectPath of each editor.
    args.project_path = os.path.abspath(args.project_path) if args.project_path else ""

    unity, candidates = pick_unity(args.project, args.project_path)
    if not unity:
        if candidates:
            log("several Unity editors are open and none of them is this repo's project"
                + (f" ({args.project_path})" if args.project_path else "") + ":")
            for (_, pid_, title_), path_ in candidates:
                log(f"  pid={pid_} project={path_ or '?'} title='{title_}'")
            log("pass --project <title substring> or --project-path <folder>")
        else:
            log("no Unity editor window found" + (f" matching '{args.project}'" if args.project else ""))
        return 2
    hwnd, pid, title, project_path = unity
    args.port, port_via = find_port(project_path, args.port)
    prev = user32.GetForegroundWindow()
    prev_title = window_title(prev)

    if args.status:
        fg = "Unity" if prev == hwnd else f"'{prev_title}'"
        alive = server_alive(args.port)
        log(f"unity: pid={pid} minimized={bool(user32.IsIconic(hwnd))} title='{title}'")
        log(f"foreground: {fg}")
        log(f"project: {project_path or '?'}")
        log(f"debug server :{args.port} ({port_via}): {'up' if alive else 'down'}" + (f" — {server_status(args.port)}" if alive else ""))
        if project_path and not project_owns_repo(project_path):
            log(f"note: {project_path} does not use packages in {PACKAGES_DIR}")
        st = editor_status(args.port) if alive else None
        if st is not None and st.get("scriptCompilationFailed"):
            for line in (st.get("lastCompile") or {}).get("errors") or []:
                log(f"  compile error: {line}")
        dll = newest_dll(project_path)
        roots = args.src or [PACKAGES_DIR, os.path.join(project_path, "Assets") if project_path else ""]
        stale = uncompiled_sources(roots, dll)
        log(f"ScriptAssemblies newest: {time.strftime('%H:%M:%S', time.localtime(dll)) if dll else '?'}; "
            f"{len(stale)} .cs newer than that" + (":" if stale else ""))
        for p in stale[:15]:
            log(f"  {p}")
        return 0

    log_mark = log_size()
    dll_mark = newest_dll(project_path)
    server_was_alive = server_alive(args.port)
    log(f"project: {project_path or '?'}; debug server :{args.port} ({port_via}) {'up' if server_was_alive else 'down'}")

    def restore():
        if args.restore == "never" or not prev or prev == hwnd:
            return
        if force_foreground(prev, attempts=3):
            log(f"focus restored to '{prev_title}'")
        else:
            log(f"could not restore focus to '{prev_title}'")

    if not args.wait_only:
        if prev == hwnd:
            log("Unity already has focus; re-activating to trigger its refresh")
            ok = reactivate(hwnd)
        else:
            ok = force_foreground(hwnd)
        if not ok:
            log(f"failed to bring Unity to the foreground (pid={pid}); foreground is '{window_title(user32.GetForegroundWindow())}'")
            return 2
        log(f"focused Unity pid={pid} '{title}'")
        if not args.compile:
            return 0

    result = wait_compile(args, project_path, log_mark, dll_mark, server_was_alive, restore)

    if result is None and not args.wait_only and not args.no_mcp_fallback and server_was_alive:
        # Focus did not make Unity refresh (Auto Refresh off, or the activation was swallowed).
        # The debug server can force one; its own response is lost in the reload, that is fine.
        log("no refresh after focus; asking the debug server for AssetDatabase.Refresh")
        http(args.port, "gm_run?id=EditorControl&action=Refresh", 5)
        result = wait_compile(args, project_path, log_mark, dll_mark, server_was_alive, restore)

    if result is None:
        restore()
        log(f"no refresh observed within {args.start_timeout:.0f}s — nothing to import, or Auto Refresh is disabled")
        return 0
    if result == "timeout":
        restore()
        log(f"timed out after {args.timeout:.0f}s waiting for the compile")
        return 2

    errors, reload_seen, elapsed, status, via = result
    if errors:
        log(f"compile FAILED in {elapsed:.1f}s — {len(errors)} error line(s):")
        for e in errors[:30]:
            print("  " + e, flush=True)
        if status:
            log(f"editor: {status}")
        return 1
    log(f"compile OK in {elapsed:.1f}s (domain reload: {'yes' if reload_seen else 'no'}; detected via {via})")
    if status:
        log(f"editor: {status}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
