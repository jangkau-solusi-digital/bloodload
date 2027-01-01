#!/usr/bin/env python3
"""Compare Bloodload, hey, Vegeta, and k6 on the same local workloads.

    python3 benchmarks/compare.py [--workload get --workload post] [--trials 7]

Needs hey, vegeta, k6, and go on PATH, and dist/bloodload. Runs one tool at a time against
benchmarks/server and checks every trial against what the server received. Repeats a trial when
other processes were using the CPU, and records how often. Writes benchmarks/measurements.json.
Needs Linux, because it reads CPU use from /proc/stat. Exits 1 if a tool sent the wrong traffic, 2 on bad input.
"""

import argparse
import json
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import urllib.request
from dataclasses import asdict, dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "benchmarks/measurements.json"
PLAIN = "http://127.0.0.1:18967"
TLS = "https://127.0.0.1:18968"
TOOLS = ("bloodload", "hey", "vegeta", "k6")
TRIAL_TIMEOUT = 60
# Lets the CPU cool down, so that a throttled laptop does not slow whichever tool runs next.
COOLDOWN_SECONDS = 1
# A trial is repeated when other processes used more than this share of the machine's CPU time.
MAX_OTHER_LOAD = 0.1
MAX_REPEATS = 200


@dataclass(frozen=True)
class Workload:
    name: str
    title: str
    url: str
    requests: int
    workers: int
    method: str = "GET"
    body_bytes: int = 0
    http2: bool = False
    rate: int = 0
    seconds: int = 0


WORKLOADS = (
    Workload("startup", "1 request", f"{PLAIN}/", 1, 1),
    Workload("get", "50,000 GET, 4 workers", f"{PLAIN}/", 50_000, 4),
    Workload("get-50", "50,000 GET, 50 workers", f"{PLAIN}/", 50_000, 50),
    Workload("post", "50,000 POST with 4 KiB, 4 workers", f"{PLAIN}/", 50_000, 4, "POST", 4096),
    Workload("https", "20,000 HTTPS GET, 4 workers", f"{TLS}/", 20_000, 4),
    Workload("http2", "20,000 HTTP/2 GET, 4 workers", f"{TLS}/", 20_000, 4, http2=True),
    Workload("mixed", "10,000 GET, 10% slow, 10% 503, 8 workers", f"{PLAIN}/mixed", 10_000, 8),
    Workload(
        "rate", "2,000 req/s for 3 s, 16 workers", f"{PLAIN}/", 6_000, 16, rate=2_000, seconds=3
    ),
)


@dataclass(frozen=True)
class Trial:
    seconds: float
    cpu_seconds: float
    connections: int
    pacing_p99_ms: float | None = None


@dataclass(frozen=True)
class Outcome:
    trial: Trial
    received: int
    other_load: float


class TrafficError(Exception):
    """A tool sent something other than the workload asked for."""


def bloodload_command(load: Workload, payload: Path) -> list[str]:
    args = ["./dist/bloodload", "attack", "-c", str(load.workers), "-t", "5s", "-m", load.method]
    args += ["--report", "json", "--progress", "never"]
    if load.rate:
        args += ["--arrival-rate", str(load.rate), "-z", f"{load.seconds}s"]
    else:
        args += ["-n", str(load.requests)]
    if load.body_bytes:
        args += ["-T", "text/plain", "-D", str(payload)]
    if load.url.startswith("https"):
        args.append("--insecure")
    if load.http2:
        args.append("--http2")
    return [*args, load.url]


def hey_command(load: Workload, payload: Path) -> list[str]:
    args = ["hey", "-n", str(load.requests), "-c", str(load.workers), "-t", "5", "-m", load.method]
    args += ["-disable-redirects", "-disable-compression"]
    if load.rate:
        args += ["-q", str(load.rate // load.workers)]
    if load.body_bytes:
        args += ["-T", "text/plain", "-D", str(payload)]
    if load.http2:
        args.append("-h2")
    return [*args, load.url]


def vegeta_command(load: Workload, payload: Path, targets: Path) -> list[str]:
    workers = str(load.workers)
    args = ["vegeta", "attack", "-timeout=5s", "-redirects=-1", f"-http2={str(load.http2).lower()}"]
    args += [f"-workers={workers}", f"-max-workers={workers}"]
    args += [f"-connections={workers}", f"-max-connections={workers}", "-insecure"]
    if load.rate:
        targets.write_text(f"{load.method} {load.url}\n", encoding="utf-8")
        args += [f"-rate={load.rate}", f"-duration={load.seconds}s"]
    else:
        # Vegeta has no request count, so a lazy target list of that length ends the attack.
        targets.write_text(f"{load.method} {load.url}\n" * load.requests, encoding="utf-8")
        args += ["-rate=0", "-lazy"]
    if load.body_bytes:
        args += ["-body", str(payload), "-header", "Content-Type: text/plain"]
    return [*args, f"-targets={targets}"]


def k6_command(load: Workload) -> list[str]:
    settings = {
        "URL": load.url,
        "METHOD": load.method,
        "COUNT": load.requests,
        "WORKERS": load.workers,
        "RATE": load.rate,
        "SECONDS": load.seconds,
        "BODY_BYTES": load.body_bytes,
    }
    # k6 always offers HTTP/2 over TLS. This Go setting is its documented way to turn that off.
    protocol = [] if load.http2 else ["env", "GODEBUG=http2client=0"]
    args = [*protocol, "k6", "run", "--quiet", "--no-usage-report"]
    for name, value in settings.items():
        args += ["-e", f"{name}={value}"]
    return [*args, "benchmarks/k6.js"]


def commands_for(load: Workload, scratch: Path) -> dict[str, list[str]]:
    payload = scratch / "payload.txt"
    payload.write_text("x" * load.body_bytes, encoding="utf-8")
    return {
        "bloodload": bloodload_command(load, payload),
        "hey": hey_command(load, payload),
        "vegeta": vegeta_command(load, payload, scratch / "targets.txt"),
        "k6": k6_command(load),
    }


def run_timed(args: list[str], scratch: Path) -> tuple[float, float]:
    """Return the wall and CPU seconds of one command."""
    with (scratch / "stdout").open("wb") as out, (scratch / "stderr").open("wb") as err:
        started = time.perf_counter()
        process = subprocess.Popen(
            ["timeout", "--foreground", str(TRIAL_TIMEOUT), *args], cwd=ROOT, stdout=out, stderr=err
        )
        _, status, usage = os.wait4(process.pid, 0)
        elapsed = time.perf_counter() - started
    process.returncode = os.waitstatus_to_exitcode(status)
    if process.returncode != 0:
        detail = (scratch / "stderr").read_text(encoding="utf-8", errors="replace")[-400:]
        raise TrafficError(f"{args[0]} exited {process.returncode}: {detail}")
    return elapsed, usage.ru_utime + usage.ru_stime


def busy_cpu_seconds() -> float:
    """Return the CPU seconds every process on the machine has used since boot."""
    fields = Path("/proc/stat").read_text(encoding="utf-8").split("\n", 1)[0].split()[1:]
    user, nice, system, _idle, _iowait, irq, softirq = (int(value) for value in fields[:7])
    return (user + nice + system + irq + softirq) / os.sysconf("SC_CLK_TCK")


def process_cpu_seconds(pid: int) -> float:
    # The name in field 2 may contain spaces, so count fields from the closing parenthesis.
    fields = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8").rpartition(")")[2].split()
    user_ticks, system_ticks = int(fields[11]), int(fields[12])
    return (user_ticks + system_ticks) / os.sysconf("SC_CLK_TCK")


def server_snapshot() -> dict:
    with urllib.request.urlopen(f"{PLAIN}/snapshot", timeout=10) as response:
        return json.load(response)


def wait_until_ready(server: subprocess.Popen) -> None:
    for _ in range(100):
        if server.poll() is not None:
            raise TrafficError("the benchmark server could not start. Is port 18967 in use?")
        try:
            with urllib.request.urlopen(f"{PLAIN}/ready", timeout=1):
                return
        except OSError:
            time.sleep(0.02)
    raise TrafficError("the benchmark server did not start")


def check_traffic(load: Workload, seen: dict) -> None:
    received = len(seen["arrivals_ns"])
    if load.rate == 0 and received != load.requests:
        raise TrafficError(f"server received {received} of {load.requests} requests")
    protocol = "HTTP/2.0" if load.http2 else "HTTP/1.1"
    if set(seen["protocols"]) != {protocol}:
        raise TrafficError(f"expected {protocol}, server saw {seen['protocols']}")
    if seen["bytes_in"] != received * load.body_bytes:
        raise TrafficError(f"server received {seen['bytes_in']} body bytes")


def pacing_error_p99(load: Workload, arrivals: list[int]) -> float:
    """Return the p99 gap, in milliseconds, between each arrival and its evenly spaced due time.

    The median offset is removed first, so a constant start delay does not count as jitter.
    """
    spacing = 1_000_000_000 / load.rate
    offsets = [at - index * spacing for index, at in enumerate(sorted(arrivals))]
    center = statistics.median(offsets)
    errors = sorted(abs(offset - center) for offset in offsets)
    return errors[int(len(errors) * 0.99)] / 1_000_000


def run_trial(tool: str, load: Workload, server: Path, scratch: Path) -> Outcome:
    args = commands_for(load, scratch)[tool]
    time.sleep(COOLDOWN_SECONDS)
    with subprocess.Popen([str(server)]) as target:
        try:
            wait_until_ready(target)
            busy_before, server_before = busy_cpu_seconds(), process_cpu_seconds(target.pid)
            seconds, cpu = run_timed(args, scratch)
            busy = busy_cpu_seconds() - busy_before
            server_cpu = process_cpu_seconds(target.pid) - server_before
            seen = server_snapshot()
        finally:
            target.terminate()
    check_traffic(load, seen)
    other = max(busy - cpu - server_cpu, 0) / (seconds * (os.cpu_count() or 1))
    pacing = round(pacing_error_p99(load, seen["arrivals_ns"]), 3) if load.rate else None
    # The readiness probe and the snapshot each opened one connection.
    trial = Trial(round(seconds, 4), round(cpu, 4), seen["connections"] - 2, pacing)
    return Outcome(trial, len(seen["arrivals_ns"]), other)


def run_quiet_trial(tool: str, load: Workload, server: Path, scratch: Path) -> tuple[Outcome, int]:
    """Return the first trial that had the machine to itself, and how many were thrown away."""
    for repeats in range(MAX_REPEATS):
        outcome = run_trial(tool, load, server, scratch)
        # /proc/stat ticks every 10 ms, which is too coarse to judge a run this short.
        if outcome.other_load <= MAX_OTHER_LOAD or load.requests == 1:
            return outcome, repeats
        print(f"busy: {outcome.other_load:.0%} other load, repeating {tool}", file=sys.stderr)
    raise TrafficError("other processes kept the machine busy")


def measure(load: Workload, trials: int, server: Path, scratch: Path) -> dict:
    outcomes: dict[str, list[Outcome]] = {tool: [] for tool in TOOLS}
    repeats = dict.fromkeys(TOOLS, 0)
    for index in range(trials):
        shift = index % len(TOOLS)
        for tool in TOOLS[shift:] + TOOLS[:shift]:
            outcome, discarded = run_quiet_trial(tool, load, server, scratch)
            outcomes[tool].append(outcome)
            repeats[tool] += discarded
            print(f"{load.name} {index + 1} {tool}: {outcome.trial.seconds:.3f}s", file=sys.stderr)
    return {
        **asdict(load),
        "tools": {
            tool: {
                "trials": [asdict(outcome.trial) for outcome in outcomes[tool]],
                "received": [outcome.received for outcome in outcomes[tool]],
                "repeated": repeats[tool],
            }
            for tool in TOOLS
        },
    }


def cpu_model() -> str:
    cpuinfo = Path("/proc/cpuinfo")
    if not cpuinfo.exists():
        return platform.processor()
    match = re.search(r"^model name\s*: (.+)$", cpuinfo.read_text(encoding="utf-8"), re.MULTILINE)
    return match[1] if match else platform.machine()


def tool_versions() -> dict[str, str]:
    hey = subprocess.check_output(["go", "version", "-m", shutil.which("hey") or "hey"], text=True)
    vegeta = subprocess.check_output(["vegeta", "-version"], text=True)
    k6 = subprocess.check_output(["k6", "version"], text=True)
    bloodload = subprocess.check_output(["./dist/bloodload", "--version"], cwd=ROOT, text=True)
    # `go version -m` prints a line such as "mod  github.com/rakyll/hey  v0.1.4  h1:...".
    hey_version = re.search(r"^\s+mod\s+\S+\s+(\S+)", hey, re.MULTILINE)
    vegeta_version = re.search(r"Version: (\S+)", vegeta)
    return {
        "bloodload": bloodload.split()[1],
        "hey": hey_version[1] if hey_version else "unknown",
        "vegeta": vegeta_version[1] if vegeta_version else "unknown",
        "k6": k6.split()[1],
    }


def print_medians(workloads: list[dict]) -> None:
    print(f"{'workload':10}" + "".join(f"{tool:>12}" for tool in TOOLS))
    for load in workloads:
        medians = [
            statistics.median(t["seconds"] for t in load["tools"][tool]["trials"]) for tool in TOOLS
        ]
        print(f"{load['name']:10}" + "".join(f"{value * 1000:>9.1f} ms" for value in medians))


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    names = [load.name for load in WORKLOADS]
    parser.add_argument("--workload", action="append", choices=names, help="default: all of them")
    parser.add_argument("--trials", type=int, default=7, help="trials per tool (default: 7)")
    parser.add_argument("--output", type=Path, default=RESULTS, help="JSON file to write")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    missing = [tool for tool in ("hey", "vegeta", "k6", "go") if not shutil.which(tool)]
    if missing or not (ROOT / "dist/bloodload").exists():
        print(f"missing: {', '.join(missing) or 'dist/bloodload'}", file=sys.stderr)
        return 2
    selected = [w for w in WORKLOADS if not args.workload or w.name in args.workload]
    with tempfile.TemporaryDirectory() as temporary:
        scratch = Path(temporary)
        server = scratch / "server"
        subprocess.run(
            ["go", "build", "-o", str(server), "."], cwd=ROOT / "benchmarks/server", check=True
        )
        try:
            workloads = [measure(load, args.trials, server, scratch) for load in selected]
        except TrafficError as error:
            print(error, file=sys.stderr)
            return 1
    report = {
        "cpu": cpu_model(),
        "cpus": os.cpu_count(),
        "trials": args.trials,
        "platform": platform.system() + " " + platform.machine(),
        "versions": tool_versions(),
        "workloads": workloads,
    }
    args.output.write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    print_medians(workloads)
    return 0


if __name__ == "__main__":
    sys.exit(main())
