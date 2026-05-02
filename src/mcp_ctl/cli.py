#!/usr/bin/env python3
"""mcp-ctl — Zero-intervention MCP lifecycle manager.

One tool. All CLIs. Auto-discover, auto-start, auto-stop, auto-heal.

Commands:
  mcp-ctl list                      Status dashboard
  mcp-ctl on <name> [...]           Enable + start daemon + sync all CLIs
  mcp-ctl off <name> [...]          Disable + stop daemon + sync all CLIs
  mcp-ctl preset <group>            Activate engagement mode
  mcp-ctl presets [-v]              List presets
  mcp-ctl search <q>                Find MCPs
  mcp-ctl add <name> <cmd> [args]   Register new MCP
  mcp-ctl rm <name>                 Remove MCP
  mcp-ctl sync                      Force sync → all CLIs
  mcp-ctl import                    Pull from all CLIs → source
  mcp-ctl targets                   Show managed CLIs
  mcp-ctl running                   Show active daemons + containers
  mcp-ctl deps <name>               Dependencies + daemon status
  mcp-ctl start/stop <name>         Manual daemon control
  mcp-ctl health                    Health check all enabled MCPs
  mcp-ctl watch                     Run full scan cycle (what cron does)
  mcp-ctl daemon                    Run as background daemon (watch+heal+reap)
  mcp-ctl backup / restore          Config backup/restore
  mcp-ctl config idle <minutes>     Set global idle timeout
  mcp-ctl config idle <name> <min>  Set per-MCP idle timeout
"""

import json, os, sys, shutil, copy, subprocess, time, signal
from datetime import datetime, timedelta
from pathlib import Path

HOME = Path.home()
CFG_DIR = HOME / ".config" / "mcp-ctl"
SOT_PATH = CFG_DIR / "mcps.json"
REGISTRY_PATH = CFG_DIR / "registry.json"
DAEMONS_PATH = CFG_DIR / "daemons.json"
ACTIVITY_PATH = CFG_DIR / "activity.json"
CONFIG_PATH = CFG_DIR / "config.json"
PID_PATH = CFG_DIR / "daemon.pid"
BACKUP_DIR = HOME / ".recon" / "mcp-backups"
LOG_DIR = HOME / ".recon"

SYNC_TARGETS = {
    "claude-code":     HOME / ".claude.json",
    "claude-settings": HOME / ".claude" / "settings.json",
    "claude-desktop":  HOME / ".config" / "Claude" / "claude_desktop_config.json",
    "claude-desktop2": HOME / ".config" / "Claude" / "config.json",
    "claude-omc":      HOME / ".config" / "claude-omc" / "default-mcp.json",
    "openclaude":      HOME / ".openclaude" / "settings.json",
    "openclaude-mcp":  HOME / ".openclaude" / ".mcp.json",
    "opencode":        HOME / ".config" / "opencode" / "opencode.json",
    "opencode-home":   HOME / ".opencode" / "config.json",
    "codex":           HOME / ".codex" / "config.json",
    "cursor":          HOME / ".cursor" / "mcp.json",
    "windsurf":        HOME / ".codeium" / "windsurf" / "mcp_config.json",
    "copilot-cli":     HOME / ".copilot" / "mcp.json",
    "copilot-config":  HOME / ".config" / "github-copilot" / "mcp.json",
    "hermes":          HOME / ".hermes" / "mcp.json",
    "pi-cli":          HOME / ".pi" / "mcp.json",
    "pi-cli-omp":      HOME / ".omp" / "mcp.json",
    "mcp-fleet":       HOME / ".config" / "mcp-fleet" / "servers.json",
    "generic":         HOME / ".mcp.json",
}

SCAN_DIRS = [HOME, HOME/"security-tools", HOME/"tools", HOME/"tools"/"repos",
             HOME/".local"/"share", HOME/".config", HOME/"projects", HOME/"code",
             Path("/opt"), Path("/tmp")]
SKIP_DIRS = {"node_modules",".git","__pycache__","dist","build",".next",".cache",".npm","venv",".venv"}
MCP_KEY = "mcpServers"
DEFAULT_IDLE = 15

# ━━━ JSON helpers ━━━
def lj(p):
    try:
        with open(p) as f: return json.load(f)
    except: return {}

def sj(p, d):
    p.parent.mkdir(parents=True, exist_ok=True)
    with open(p,"w") as f: json.dump(d,f,indent=2)

def cfg():
    c = lj(CONFIG_PATH)
    c.setdefault("idle_minutes", DEFAULT_IDLE)
    c.setdefault("per_mcp_idle", {})
    c.setdefault("auto_heal", True)
    c.setdefault("watch_interval", 120)
    return c


def target_mcp_key(target):
    # opencode's schema uses top-level "mcp". "mcpServers" is Claude/Cursor-style
    # and makes opencode refuse to start.
    return "mcp" if target == "opencode" else MCP_KEY


def to_opencode_mcp(mc):
    out = {"enabled": not mc.get("disabled", False)}
    env = mc.get("environment", mc.get("env"))
    if isinstance(env, dict) and env:
        out["environment"] = env

    typ = mc.get("type")
    if typ in ("sse", "http") or ("url" in mc and "command" not in mc):
        out["type"] = "remote"
        if "url" in mc:
            out["url"] = mc["url"]
        for k in ("headers", "oauth"):
            if k in mc:
                out[k] = mc[k]
        return out

    out["type"] = "local"
    cmd = mc.get("command", [])
    if isinstance(cmd, str):
        cmd = [cmd]
    elif not isinstance(cmd, list):
        cmd = [str(cmd)] if cmd else []
    args = mc.get("args", [])
    if isinstance(args, str):
        args = [args]
    elif not isinstance(args, list):
        args = [str(args)] if args else []
    out["command"] = cmd + args
    return out


def from_opencode_mcp(mc):
    out = {"disabled": not mc.get("enabled", True)}
    env = mc.get("environment")
    if isinstance(env, dict) and env:
        out["env"] = env

    if mc.get("type") == "remote":
        out["type"] = "sse"
        if "url" in mc:
            out["url"] = mc["url"]
        return out

    cmd = mc.get("command", [])
    if isinstance(cmd, str):
        cmd = [cmd]
    out["type"] = "stdio"
    out["command"] = cmd[0] if cmd else ""
    out["args"] = cmd[1:] if len(cmd) > 1 else []
    return out

# ━━━ Source of truth ━━━
def load_sot(): return lj(SOT_PATH)
def save_sot(d): sj(SOT_PATH, d)

# ━━━ Backup ━━━
def backup():
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.now().strftime("%Y%m%d-%H%M%S")
    bd = BACKUP_DIR/ts; bd.mkdir(exist_ok=True)
    for n,p in SYNC_TARGETS.items():
        if p.exists(): shutil.copy2(p, bd/f"{n}--{p.name}")
    if SOT_PATH.exists(): shutil.copy2(SOT_PATH, bd/"mcps.json")
    return bd

# ━━━ Sync ━━━
def sync(sot):
    results = []
    for tn,tp in SYNC_TARGETS.items():
        tp.parent.mkdir(parents=True, exist_ok=True)
        ex = lj(tp) if tp.exists() else {}
        if not isinstance(ex,dict): ex = {}
        key = target_mcp_key(tn)
        old = ex.get(key, {})
        merged = {}
        # Claude Code and several MCP clients do not consistently honor a
        # per-server "disabled" flag inside mcpServers. Writing disabled entries
        # still makes them spawn/fail at startup. Keep disabled servers only in
        # mcp-ctl's source of truth, and write active servers to client configs.
        source_items = [(mn, mc) for mn, mc in sot.items() if not mc.get("disabled", False)]
        for mn,mc in source_items:
            if tn == "opencode":
                if mn in old and isinstance(old[mn],dict):
                    e = copy.deepcopy(old[mn])
                    e.pop("disabled", None)
                    e["enabled"] = not mc.get("disabled",False)
                else:
                    e = to_opencode_mcp(mc)
            elif mn in old and isinstance(old[mn],dict):
                e = copy.deepcopy(old[mn]); e["disabled"] = mc.get("disabled",False)
            else:
                e = copy.deepcopy(mc)
            merged[mn] = e
        ex[key] = merged
        if tn == "opencode":
            ex.pop(MCP_KEY, None)
        sj(tp, ex)
        results.append((tn,tp,len(merged)))
    return results

# ━━━ Import ━━━
def import_all():
    a = {}
    for tn,tp in SYNC_TARGETS.items():
        d = lj(tp)
        key = target_mcp_key(tn)
        for n,c in d.get(key,{}).items():
            if not isinstance(c,dict) or n in a:
                continue
            a[n] = from_opencode_mcp(c) if tn == "opencode" else c
    return a

# ━━━ Docker helpers ━━━
def docker_images():
    try:
        r = subprocess.run(["docker","images","--format","{{.Repository}}"],
                          capture_output=True,text=True,timeout=10)
        return [i for i in r.stdout.strip().split("\n") if i.endswith("-mcp") and i]
    except: return []

def docker_running():
    try:
        r = subprocess.run(["docker","ps","--format","{{.Names}}\t{{.Status}}"],
                          capture_output=True,text=True,timeout=10)
        return {l.split("\t")[0]:l.split("\t")[1] if "\t" in l else ""
                for l in r.stdout.strip().split("\n") if l and "mcp" in l.lower()}
    except: return {}

def docker_cpu(name):
    try:
        r = subprocess.run(["docker","stats",name,"--no-stream","--format","{{.CPUPerc}}"],
                          capture_output=True,text=True,timeout=10)
        return float(r.stdout.strip().replace("%","") or 0)
    except: return 0.0

def docker_start(name, image=None):
    img = image or name
    check = subprocess.run(f"docker ps -q -f name=^{name}$", shell=True,
                          capture_output=True,text=True,timeout=5)
    if check.stdout.strip(): return True
    # Stop leftover stopped container
    subprocess.run(f"docker rm {name} 2>/dev/null", shell=True, capture_output=True, timeout=5)
    r = subprocess.run(f"docker run -d --name {name} --restart unless-stopped {img}:latest",
                      shell=True, capture_output=True, text=True, timeout=30)
    return r.returncode == 0

def docker_stop(name):
    subprocess.run(f"docker stop {name} 2>/dev/null; docker rm {name} 2>/dev/null",
                  shell=True, capture_output=True, timeout=15)

# ━━━ Daemon management ━━━
def load_daemons():
    d = lj(DAEMONS_PATH)
    if not d:
        d = {
            "metasploit": {
                "start": "docker run -d --name msfrpcd --restart unless-stopped -p 55553:55553 metasploitframework/metasploit-framework ./msfrpcd -P password -S -a 0.0.0.0",
                "stop": "docker stop msfrpcd 2>/dev/null; docker rm msfrpcd 2>/dev/null",
                "check": "docker ps -q -f name=^msfrpcd$",
                "mcps": ["metasploit-mcp"], "desc": "Metasploit RPC"
            },
            "ghidra": {
                "start": "docker run -d --name ghidra-server --restart unless-stopped -p 18489:18489 ghidra-mcp:latest",
                "stop": "docker stop ghidra-server 2>/dev/null; docker rm ghidra-server 2>/dev/null",
                "check": "docker ps -q -f name=^ghidra",
                "mcps": ["ghidra-mcp","ghidra-mcp-lauriewired","ghidra-mcp-http"], "desc": "Ghidra"
            },
            "bloodhound": {
                "start": "docker run -d --name bloodhound --restart unless-stopped -p 8080:8080 specterops/bloodhound:latest",
                "stop": "docker stop bloodhound 2>/dev/null; docker rm bloodhound 2>/dev/null",
                "check": "docker ps -q -f name=^bloodhound$",
                "mcps": ["bloodhound-mcp"], "desc": "BloodHound CE"
            },
            "mobsf": {
                "start": "docker run -d --name mobsf --restart unless-stopped -p 8000:8000 opensecurity/mobile-security-framework-mobsf:latest",
                "stop": "docker stop mobsf 2>/dev/null; docker rm mobsf 2>/dev/null",
                "check": "docker ps -q -f name=^mobsf$",
                "mcps": ["android-re-mcp"], "desc": "MobSF"
            },
        }
        sj(DAEMONS_PATH, d)
    return d

def mcp_to_daemon():
    m = {}
    for dn,dc in load_daemons().items():
        for mcp in dc.get("mcps",[]): m[mcp] = dn
    return m

def daemon_running(dn):
    d = load_daemons().get(dn,{})
    check = d.get("check","")
    if not check: return False
    r = subprocess.run(check.replace("$HOME",str(HOME)), shell=True,
                      capture_output=True, text=True, timeout=5)
    return bool(r.stdout.strip())

def start_daemon(dn, quiet=False):
    d = load_daemons().get(dn)
    if not d: return False
    if daemon_running(dn):
        if not quiet: print(f"  ⚡ {dn} already running")
        return True
    if not quiet: print(f"  🚀 Starting {dn}...")
    cmd = d["start"].replace("$HOME", str(HOME))
    subprocess.run(cmd, shell=True, capture_output=True, timeout=30)
    time.sleep(2)
    ok = daemon_running(dn)
    if not quiet: print(f"  {'✅' if ok else '⚠️ '} {dn} {'started' if ok else 'may need manual start'}")
    return ok

def stop_daemon(dn, quiet=False):
    d = load_daemons().get(dn)
    if not d: return
    if not daemon_running(dn):
        if not quiet: print(f"  ⚪ {dn} not running")
        return
    if not quiet: print(f"  🛑 Stopping {dn}...")
    subprocess.run(d["stop"].replace("$HOME",str(HOME)), shell=True, capture_output=True, timeout=15)

def auto_start(mcp_name, quiet=False):
    m2d = mcp_to_daemon()
    if mcp_name in m2d: start_daemon(m2d[mcp_name], quiet)
    imgs = docker_images()
    if mcp_name in imgs:
        if not quiet: print(f"  🐳 docker start {mcp_name}")
        docker_start(mcp_name)

def auto_stop(mcp_name, quiet=False):
    m2d = mcp_to_daemon()
    sot = load_sot()
    if mcp_name in m2d:
        dn = m2d[mcp_name]
        others = [m for m in load_daemons()[dn].get("mcps",[]) if m != mcp_name]
        if not any(not sot.get(m,{}).get("disabled",True) for m in others):
            stop_daemon(dn, quiet)
    if mcp_name in docker_images():
        docker_stop(mcp_name)

# ━━━ Watch: scan filesystem + docker images ━━━
def watch_scan(quiet=False):
    sot = load_sot()
    daemons = load_daemons()
    new_mcps = 0
    new_daemons = 0

    # Scan filesystem for .mcp.json
    for sd in SCAN_DIRS:
        if not sd.exists(): continue
        for root,dirs,files in os.walk(sd, followlinks=False):
            depth = len(Path(root).parts) - len(sd.parts)
            if depth > 6: dirs.clear(); continue
            dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
            for fn in files:
                if not fn.endswith(".json"): continue
                fp = Path(root)/fn
                try:
                    if fp.stat().st_size > 1_000_000: continue
                    data = lj(fp)
                    for n,c in data.get("mcpServers",{}).items():
                        if isinstance(c,dict) and n not in sot:
                            c.setdefault("disabled", True)
                            sot[n] = c; new_mcps += 1
                            if not quiet: print(f"  ✅ NEW: {n}")
                except: pass

    # Scan Docker images
    for img in docker_images():
        dn = img.replace("-mcp","")
        if dn not in daemons:
            daemons[dn] = {
                "check": f"docker ps -q -f name=^{img}$",
                "start": f"docker run -d --name {img} --restart unless-stopped {img}:latest",
                "stop": f"docker stop {img} 2>/dev/null; docker rm {img} 2>/dev/null",
                "mcps": [img], "desc": f"Docker: {img}"
            }
            new_daemons += 1
        if img not in sot:
            sot[img] = {"command":"docker","args":["run","--rm","-i",f"{img}:latest"],"disabled":True}
            new_mcps += 1
            if not quiet: print(f"  🐳 NEW: {img}")

    if new_daemons: sj(DAEMONS_PATH, daemons)
    if new_mcps: save_sot(sot); sync(sot)
    return new_mcps, new_daemons

# ━━━ Health check: restart crashed containers ━━━
def health_check(quiet=False):
    sot = load_sot()
    c = cfg()
    healed = 0
    for name, mc in sot.items():
        if mc.get("disabled", True): continue
        m2d = mcp_to_daemon()
        if name in m2d:
            dn = m2d[name]
            if not daemon_running(dn):
                if c.get("auto_heal", True):
                    if not quiet: print(f"  💊 Healing {dn} (was crashed)...")
                    start_daemon(dn, quiet=True)
                    healed += 1
                else:
                    if not quiet: print(f"  ⚠️  {dn} down (auto-heal disabled)")
    return healed

# ━━━ Idle reaper: stop inactive containers ━━━
def idle_reap(quiet=False):
    c = cfg()
    activity = lj(ACTIVITY_PATH)
    now = datetime.now()
    containers = docker_running()
    reaped = 0

    for name in containers:
        cpu = docker_cpu(name)
        if cpu > 0.5:
            activity[name] = {"ts": now.isoformat(), "cpu": cpu}
        else:
            last = activity.get(name, {}).get("ts")
            if not last:
                activity[name] = {"ts": now.isoformat(), "cpu": 0}
            else:
                idle_min = (now - datetime.fromisoformat(last)).total_seconds() / 60
                threshold = c.get("per_mcp_idle", {}).get(name, c["idle_minutes"])
                if idle_min >= threshold:
                    if not quiet: print(f"  💀 {name}: idle {idle_min:.0f}m ≥ {threshold}m → reaping")
                    docker_stop(name)
                    sot = load_sot()
                    if name in sot:
                        sot[name]["disabled"] = True
                        save_sot(sot); sync(sot)
                    del activity[name]
                    reaped += 1

    sj(ACTIVITY_PATH, activity)
    return reaped

# ━━━ Presets ━━━
PRESETS = {
    "no-key":  {"d":"Best no-key core",    "m":["duckduckgo-search","fetch","filesystem","memory","git-mcp","git","sequential_thinking","wikipedia","time","markitdown","context7","playwright"]},
    "research":{"d":"No-key web/GitHub research", "m":["duckduckgo-search","fetch","wikipedia","markitdown","context7","playwright","git","git-mcp","time"]},
    "coding":  {"d":"Agentic coding/docs/browser", "m":["filesystem","git-mcp","git","sequential_thinking","context7","playwright","chrome-devtools","serena"]},
    "business":{"d":"Business ops + local analytics", "m":["duckduckgo-search","fetch","wikipedia","markitdown","filesystem","memory","sqlite","time"]},
    "infra":   {"d":"Infra/containers/K8s/IaC", "m":["docker","kubectl","terraform","filesystem","git-mcp","semgrep-mcp","trivy-mcp","gitleaks-mcp"]},
    "re-safe": {"d":"Local RE without docker/sudo", "m":["pyghidra","ReVa","r2pipe-mcp","ghidra-mcp-http","checksec-mcp","angr","gdb-mcp"]},
    "recon":   {"d":"Reconnaissance",     "m":["nmap-mcp","zoomeye-mcp","dnstwist-mcp","waybackurls-mcp","whatweb-mcp","maigret-mcp","externalattacker-mcp","pd-tools-mcp"]},
    "web":     {"d":"Web app testing",     "m":["ffuf-mcp","nuclei-mcp","sqlmap-mcp","nikto-mcp","externalattacker-mcp","turnstile-solver"]},
    "exploit": {"d":"Exploitation",        "m":["searchsploit-mcp","pwntools-mcp","ropgadget-mcp","pentest-host-mcp","metasploit-mcp"]},
    "re":      {"d":"Reverse engineering", "m":["radare2-mcp","r2pipe-mcp","ghidra-mcp","capa-mcp","binwalk-mcp","yara-mcp","gdb-mcp","angr-mcp","checksec-mcp","pyghidra","ReVa"]},
    "mobile":  {"d":"Mobile security",     "m":["android-re-mcp","frida-mcp"]},
    "proxy":   {"d":"HTTP interception",   "m":["caido-mcp","burp-mcp"]},
    "network": {"d":"Network analysis",    "m":["nmap-mcp","masscan-mcp","wireshark-mcp"]},
    "osint":   {"d":"OSINT + intel",       "m":["zoomeye-mcp","maigret-mcp","otx-mcp","dnstwist-mcp"]},
    "fuzz":    {"d":"Fuzzing",             "m":["dharma-mcp","boofuzz-mcp","go-fuzzer-mcp","go-analyzer-mcp"]},
    "web3":    {"d":"Blockchain",          "m":["medusa-mcp","solazy-mcp"]},
    "forensic":{"d":"Forensics",           "m":["volatility-mcp","wireshark-mcp"]},
    "devsec":  {"d":"DevSecOps",           "m":["semgrep-mcp","trivy-mcp","gitleaks-mcp"]},
    "crack":   {"d":"Password cracking",   "m":["hashcat-mcp","sec-hashcat-hub"]},
}

# ━━━ CLI ━━━
def main():
    if len(sys.argv) < 2: print(__doc__); sys.exit(0)
    cmd = sys.argv[1].lower(); args = sys.argv[2:]
    reg = lj(REGISTRY_PATH); sot = load_sot()

    if not sot and cmd not in ("import","watch","daemon"):
        sot = import_all(); save_sot(sot)
        print(f"Imported {len(sot)} MCPs.\n")

    if cmd in ("list","ls","status"):
        tiers = {0:[],1:[],2:[]}
        for n in sorted(sot):
            r = reg.get(n,{}); t = r.get("tier",2)
            tiers[t].append((n, not sot[n].get("disabled",False), r.get("desc",sot[n].get("command","?"))[:42]))
        names = {0:"CORE (always on)", 1:"ON-DEMAND", 2:"HEAVY (auto-daemon)"}
        for t in (0,1,2):
            on = sum(1 for _,e,_ in tiers[t] if e)
            print(f"\n{'='*80}\n  TIER {t}: {names[t]}  ({on} on, {len(tiers[t])-on} off)\n{'='*80}")
            for n,e,d in tiers[t]: print(f"  {'✅ ON ' if e else '❌ OFF'}  {n:35s}  {d}")
        on = sum(1 for v in sot.values() if not v.get("disabled",False))
        print(f"\n  {len(sot)} MCPs | {on} on | {len(sot)-on} off | {sum(1 for p in SYNC_TARGETS.values() if p.exists())} CLIs")

    elif cmd == "on":
        if not args: sys.exit(1)
        backup()
        for n in args:
            if n in sot:
                sot[n]["disabled"] = False
                d = reg.get(n,{}).get("deps",[])
                print(f"  ✅ {n}" + (f" (needs: {', '.join(d)})" if d else ""))
                auto_start(n)
            else: print(f"  ⚪ {n} not found")
        save_sot(sot); sync(sot)
        print(f"\n  → {len(SYNC_TARGETS)} CLIs synced. 🔄 Restart sessions.")

    elif cmd == "off":
        if not args: sys.exit(1)
        backup()
        for n in args:
            if n in sot:
                sot[n]["disabled"] = True; print(f"  ❌ {n}")
                auto_stop(n)
        save_sot(sot); sync(sot)
        print(f"\n  → {len(SYNC_TARGETS)} CLIs synced. 🔄 Restart sessions.")

    elif cmd == "toggle":
        if not args: sys.exit(1)
        backup(); n = args[0]
        if n in sot:
            was_off = sot[n].get("disabled",False)
            sot[n]["disabled"] = not was_off
            if was_off: print(f"  ✅ {n}"); auto_start(n)
            else: print(f"  ❌ {n}"); auto_stop(n)
            save_sot(sot); sync(sot); print("  → Synced.")

    elif cmd == "preset":
        if not args:
            for n,p in sorted(PRESETS.items()): print(f"  {n:12s} ({len(p['m']):2d}) {p['d']}")
            sys.exit(0)
        g = args[0]
        if g == "full":
            backup()
            for n in sot: sot[n]["disabled"]=False; auto_start(n,quiet=True)
            save_sot(sot); sync(sot); print(f"  All {len(sot)} on. 🔄 Restart.")
        elif g == "minimal":
            backup()
            for n in sot:
                t = reg.get(n,{}).get("tier",2); sot[n]["disabled"] = (t!=0)
                if t!=0: auto_stop(n, quiet=True)
            save_sot(sot); sync(sot); print("  Minimal. 🔄 Restart.")
        elif g in PRESETS:
            backup(); p = PRESETS[g]; print(f"Activating: {g} — {p['d']}")
            for n in p["m"]:
                if n in sot: sot[n]["disabled"]=False; print(f"  ✅ {n}"); auto_start(n)
            save_sot(sot); sync(sot); print(f"\n  → Synced. 🔄 Restart.")
        else: print(f"Unknown: {g}")

    elif cmd == "presets":
        v = "-v" in args
        for n,p in sorted(PRESETS.items()):
            print(f"  {n:12s} ({len(p['m']):2d}) {p['d']}")
            if v:
                for m in p["m"]: print(f"               - {m}")

    elif cmd == "search":
        if not args: sys.exit(1)
        q = " ".join(args).lower()
        for n in sorted(sot):
            r = reg.get(n,{})
            if q in f"{n} {r.get('desc','')} {' '.join(r.get('group',[]))}".lower():
                print(f"  {'✅' if not sot[n].get('disabled') else '❌'} T{r.get('tier','?')} {n:35s} {r.get('desc','')[:40]}")

    elif cmd == "deps":
        if not args: sys.exit(1)
        n = args[0]; r = reg.get(n,{}); m2d = mcp_to_daemon()
        deps = r.get("deps",[]); dn = m2d.get(n)
        print(f"{n}:")
        if deps: print(f"  Deps: {', '.join(deps)}")
        if dn: print(f"  Daemon: {dn} ({'✅ running' if daemon_running(dn) else '❌ stopped'})")
        if not deps and not dn: print("  No dependencies. Lightweight.")

    elif cmd == "add":
        if len(args)<2: sys.exit(1)
        backup(); sot[args[0]] = {"command":args[1],"args":args[2:],"disabled":True}
        save_sot(sot); sync(sot)
        print(f"  ✅ {args[0]} added → {len(SYNC_TARGETS)} CLIs. Run: mcp-ctl on {args[0]}")

    elif cmd == "rm":
        if not args: sys.exit(1)
        backup()
        if args[0] in sot: del sot[args[0]]; save_sot(sot); sync(sot); print(f"  ✅ {args[0]} removed")

    elif cmd == "sync":
        backup(); r = sync(sot)
        print(f"Synced {len(sot)} MCPs → {len(r)} CLIs. 🔄 Restart.")

    elif cmd == "import":
        backup(); imp = import_all()
        new = sum(1 for n in imp if n not in sot)
        for n,c in imp.items():
            if n not in sot: sot[n] = c
        save_sot(sot); print(f"Imported {new} new ({len(sot)} total)")

    elif cmd == "targets":
        for n,p in sorted(SYNC_TARGETS.items()):
            c = f"({len(lj(p).get(target_mcp_key(n),{}))} MCPs)" if p.exists() else ""
            print(f"  {'✅' if p.exists() else '❌'} {n:20s} {str(p).replace(str(HOME),'~')} {c}")

    elif cmd == "running":
        daemons = load_daemons()
        print("Daemons:")
        for dn in sorted(daemons):
            r = daemon_running(dn)
            print(f"  {'✅' if r else '❌'} {dn:25s} {daemons[dn]['desc']}")
        print("\nDocker MCP containers:")
        for n,s in docker_running().items(): print(f"  🐳 {n:25s} {s}")
        if not docker_running(): print("  (none)")

    elif cmd == "start":
        if not args: sys.exit(1)
        n = args[0]; m2d = mcp_to_daemon()
        if n in load_daemons(): start_daemon(n)
        elif n in m2d: start_daemon(m2d[n])
        elif n in docker_images(): docker_start(n); print(f"  🐳 {n} started")
        else: print(f"  ⚪ No daemon for {n}")

    elif cmd == "stop":
        if not args: sys.exit(1)
        n = args[0]; m2d = mcp_to_daemon()
        if n in load_daemons(): stop_daemon(n)
        elif n in m2d: stop_daemon(m2d[n])
        else: docker_stop(n); print(f"  🛑 {n}")

    elif cmd == "health":
        print("Health check:")
        sot2 = load_sot()
        m2d = mcp_to_daemon()
        for n in sorted(sot2):
            if sot2[n].get("disabled"): continue
            if n in m2d:
                dn = m2d[n]; ok = daemon_running(dn)
                print(f"  {'✅' if ok else '❌ CRASHED'} {n} → {dn}")
                if not ok and cfg().get("auto_heal"): start_daemon(dn)
        cont = docker_running()
        for n,s in cont.items():
            healthy = "unhealthy" not in s.lower()
            print(f"  {'✅' if healthy else '⚠️  UNHEALTHY'} {n}: {s}")

    elif cmd == "watch":
        nm, nd = watch_scan()
        h = health_check()
        r = idle_reap()
        print(f"Watch: {nm} new MCPs, {nd} new daemons, {h} healed, {r} reaped")

    elif cmd == "daemon":
        print(f"mcp-ctl daemon running (PID {os.getpid()}). Ctrl+C to stop.")
        sj(PID_PATH, {"pid": os.getpid(), "started": datetime.now().isoformat()})
        def sigterm(s,f): sys.exit(0)
        signal.signal(signal.SIGTERM, sigterm)
        try:
            while True:
                watch_scan(quiet=True)
                health_check(quiet=True)
                idle_reap(quiet=True)
                time.sleep(cfg().get("watch_interval", 120))
        except (KeyboardInterrupt, SystemExit):
            PID_PATH.unlink(missing_ok=True)
            print("\nDaemon stopped.")

    elif cmd == "config":
        c = cfg()
        if not args:
            print(f"  idle_minutes: {c['idle_minutes']}")
            print(f"  auto_heal: {c['auto_heal']}")
            print(f"  watch_interval: {c['watch_interval']}s")
            if c['per_mcp_idle']: print(f"  per_mcp_idle: {json.dumps(c['per_mcp_idle'])}")
        elif args[0] == "idle":
            if len(args) == 2:
                c["idle_minutes"] = int(args[1]); sj(CONFIG_PATH, c)
                print(f"  Global idle → {args[1]}min")
            elif len(args) == 3:
                c["per_mcp_idle"][args[1]] = int(args[2]); sj(CONFIG_PATH, c)
                print(f"  {args[1]} idle → {args[2]}min")
        elif args[0] == "heal":
            c["auto_heal"] = args[1].lower() in ("true","on","1","yes") if len(args)>1 else not c["auto_heal"]
            sj(CONFIG_PATH, c); print(f"  auto_heal → {c['auto_heal']}")
        elif args[0] == "interval":
            if len(args)>1: c["watch_interval"] = int(args[1]); sj(CONFIG_PATH, c)
            print(f"  watch_interval → {c['watch_interval']}s")

    elif cmd == "backup":
        bd = backup(); print(f"✅ {bd}")

    elif cmd == "restore":
        bks = sorted(BACKUP_DIR.glob("*"))
        if not bks: print("No backups."); sys.exit(1)
        latest = bks[-1]
        for f in latest.glob("*.json"):
            if f.name == "mcps.json": shutil.copy2(f, SOT_PATH); print("  ✅ SOT")
            else:
                parts = f.stem.split("--")
                if len(parts)==2 and parts[0] in SYNC_TARGETS:
                    shutil.copy2(f, SYNC_TARGETS[parts[0]]); print(f"  ✅ {parts[0]}")
        print("🔄 Restart sessions.")

    else: print(f"Unknown: {cmd}"); print(__doc__); sys.exit(1)

if __name__ == "__main__": main()
