#!/usr/bin/env python3
"""
riscv-bench 多核自动评测与结构化报表导出脚本 (scripts/run_bench.py)

功能：
  1. 批量编译并运行指定处理器核 x 基准程序矩阵（每核只编译一次 Verilator，秒级跑完全套）；
  2. 严格对齐 B 线 6 态 status 枚举（PASS / FAIL_WRONG_RESULT / FAIL_COMPILE /
     FAIL_SIM_ERROR / TIMEOUT / SKIP_INCOMPATIBLE）；
  3. 导出 results/results.json（结构化元数据 + 全字段指标）与 results/summary.csv；
  4. 终端打印双核/多核并排对比表（含退休指令数一致性核验与 Ibex 相对提速比）。
"""
import argparse
import csv
import datetime
import json
import math
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent

DEFAULT_CORES = ["ibex", "picorv32"]
DEFAULT_BENCHES = [
    ("smoke", "sanity"),
    ("matmul", "microbench"),
    ("crc32", "microbench"),
    ("fir", "microbench"),
    ("bsearch", "microbench"),
    ("qsort", "microbench"),
    ("mem_stream", "microbench"),
    ("coremark", "coremark"),
]

SUITE_MAP = {name: suite for name, suite in DEFAULT_BENCHES}

METRIC_RE = re.compile(r"^\[METRIC\]\s+(.*)$", re.MULTILINE)


def parse_core_yaml(core: str) -> dict:
    """轻量零依赖解析 cores/<core>/core.yaml 中的关键字段。"""
    yaml_path = ROOT_DIR / "cores" / core / "core.yaml"
    info = {
        "name": core,
        "commit": "unknown",
        "config_name": f"{core}_default",
        "default_isa": "rv32i",
        "supported_isa": ["rv32i"],
    }
    if not yaml_path.exists():
        return info

    text = yaml_path.read_text(encoding="utf-8")
    m_commit = re.search(r'^[ \t]*commit:[ \t]*"?([0-9a-fA-F]+)"?', text, re.MULTILINE)
    if m_commit:
        info["commit"] = m_commit.group(1)

    m_cfg = re.search(r'^[ \t]*config_name:[ \t]*"?([^"\r\n#]+)"?', text, re.MULTILINE)
    if m_cfg:
        info["config_name"] = m_cfg.group(1).strip()

    # 解析 isa: 块下的 default 与 supported 列表（兼容 LF / CRLF 与行尾注释）
    lines = text.splitlines()
    in_isa_block = False
    isa_indent = 0
    in_supported = False
    sup_indent = 0
    isas: list[str] = []
    for raw_line in lines:
        line_no_comment = raw_line.split("#", 1)[0].rstrip()
        if not line_no_comment.strip():
            continue
        indent = len(line_no_comment) - len(line_no_comment.lstrip(" "))
        stripped = line_no_comment.strip()

        if re.match(r"^isa:\s*$", stripped):
            in_isa_block = True
            isa_indent = indent
            in_supported = False
            continue

        if in_isa_block and indent <= isa_indent:
            in_isa_block = False
            in_supported = False

        if in_isa_block:
            m_def = re.match(r'^default:\s*"?([A-Za-z0-9_]+)"?$', stripped)
            if m_def:
                info["default_isa"] = m_def.group(1)
                in_supported = False
                continue
            if re.match(r"^supported:\s*$", stripped):
                in_supported = True
                sup_indent = indent
                continue
            if in_supported:
                if indent > sup_indent and stripped.startswith("-"):
                    item = stripped[1:].strip().strip('"').strip("'")
                    if item:
                        isas.append(item)
                else:
                    in_supported = False

    if isas:
        info["supported_isa"] = isas
    return info


def parse_metric_line(stdout_text: str) -> dict:
    """解析 tb_top.cpp 输出的 [METRIC] k=v 行。"""
    m = METRIC_RE.search(stdout_text)
    if not m:
        return {}
    kv = {}
    for token in m.group(1).split():
        if "=" in token:
            k, v = token.split("=", 1)
            kv[k] = v
    return kv


def map_sim_status(returncode: int, metric: dict) -> str:
    """将仿真进程退出码映射为 B 线统一 6 态 status 枚举。"""
    raw = metric.get("status", "")
    # 若未输出 [METRIC] 摘要行，说明仿真器启动/运行异常，不能误判为程序算错结果
    if not raw:
        return "FAIL_SIM_ERROR"
    if returncode == 0 and raw == "PASS":
        return "PASS"
    if raw == "FAIL_EXIT":
        return "FAIL_WRONG_RESULT"
    if raw in ("BUS_ERR", "UNEXPECTED_TRAP") or returncode in (2, 3):
        return "FAIL_SIM_ERROR"
    if raw == "TIMEOUT" or returncode == 4:
        return "TIMEOUT"
    return "FAIL_SIM_ERROR"


def run_cmd(cmd: list[str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        cmd,
        cwd=str(ROOT_DIR),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )


def get_tool_version(cmd: list[str]) -> str:
    try:
        res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        first = (res.stdout or "").strip().splitlines()
        return first[0] if first else "unknown"
    except Exception:
        return "unknown"


def format_path(p: Path) -> str:
    try:
        return str(p.relative_to(ROOT_DIR))
    except ValueError:
        return str(p)


def main() -> int:
    parser = argparse.ArgumentParser(description="Run multi-core riscv-bench suite and export JSON/CSV.")
    parser.add_argument(
        "--cores",
        default=",".join(DEFAULT_CORES),
        help="Comma-separated core names (default: ibex,picorv32)",
    )
    parser.add_argument(
        "--benches",
        default=",".join(name for name, _ in DEFAULT_BENCHES),
        help="Comma-separated benchmark names",
    )
    parser.add_argument("--isa", default="rv32i", help="RISC-V -march value (default: rv32i)")
    parser.add_argument("--opt", default="-O2", help="GCC optimization flag (default: -O2)")
    parser.add_argument("--config-tag", default="", help="Optional simulator config tag (default: same as --isa)")
    parser.add_argument("--core-defines", default="", help="Extra Verilator +define+ flags for DSE sweeps")
    parser.add_argument("--freq-mhz", type=float, default=100.0, help="Assumed frequency in MHz (default: 100.0)")
    parser.add_argument("--max-cycles", type=int, default=5000000, help="Timeout cycle limit (default: 5000000)")
    parser.add_argument("--vcd", action="store_true", help="Dump VCD waveform for each run")
    parser.add_argument("--out-dir", default="results", help="Output directory (default: results)")
    args = parser.parse_args()

    cores = [c.strip() for c in re.split(r"[,\s]+", args.cores) if c.strip()]
    benches = [b.strip() for b in re.split(r"[,\s]+", args.benches) if b.strip()]
    config_tag = args.config_tag.strip() or args.isa
    out_dir = ROOT_DIR / args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    core_meta = {c: parse_core_yaml(c) for c in cores}

    # 1. 预编译各基准程序（所有核共享同一份 firmware.hex；若全部核均不兼容则跳过编译）
    any_compatible_core = any(args.isa in core_meta[c]["supported_isa"] for c in cores)
    bench_ok = {}
    bench_meta = {}
    opt_clean = args.opt.replace("-", "")
    for b in benches:
        if not any_compatible_core:
            bench_ok[b] = False
            continue
        res = run_cmd([
            "make", "--no-print-directory", "build-bench",
            f"BENCH={b}", f"MARCH={args.isa}", f"OPT={args.opt}",
        ])
        bench_id = b.replace("/", "_")
        bench_dir = ROOT_DIR / "build" / "bench" / f"{bench_id}_{args.isa}_{opt_clean}"
        hex_path = bench_dir / "firmware.hex"
        size_path = bench_dir / "size.txt"
        if res.returncode != 0 or not hex_path.exists():
            bench_ok[b] = False
            print(f"[ERROR] Failed to compile benchmark '{b}':\n{res.stdout}", file=sys.stderr)
        else:
            bench_ok[b] = True
            code_bytes = 0
            if size_path.exists():
                lines = size_path.read_text(encoding="utf-8").strip().splitlines()
                if len(lines) >= 2:
                    code_bytes = int(lines[1].split()[0])
            bench_meta[b] = {"hex": hex_path, "code_bytes": code_bytes}

    # 2. 预编译各待测核 Verilator 仿真器（按 CORE + CONFIG_TAG 隔离缓存，自动匹配 MARCH 硬件扩展）
    core_ok = {}
    for c in cores:
        if args.isa not in core_meta[c]["supported_isa"]:
            core_ok[c] = "SKIP"
            continue
        build_cmd = [
            "make", "--no-print-directory", "build-core",
            f"CORE={c}", f"MARCH={args.isa}", f"CONFIG_TAG={config_tag}",
        ]
        if args.core_defines.strip():
            build_cmd.append(f"CORE_DEFINES={args.core_defines.strip()}")
        res = run_cmd(build_cmd)
        sim_bin = ROOT_DIR / "build" / f"sim_{c}_{config_tag}" / "Vsoc_top"
        if res.returncode != 0 or not sim_bin.exists():
            core_ok[c] = False
            print(f"[ERROR] Failed to build simulator for core '{c}':\n{res.stdout}", file=sys.stderr)
        else:
            core_ok[c] = True

    # 3. 执行 (core x bench) 评测矩阵
    records = []
    any_failed = False

    for c in cores:
        meta = core_meta[c]
        sim_bin = ROOT_DIR / "build" / f"sim_{c}_{config_tag}" / "Vsoc_top"
        effective_cfg = (
            meta["config_name"]
            if (args.isa == meta["default_isa"] and config_tag == args.isa and not args.core_defines.strip())
            else f"{c}_{config_tag}"
        )
        for b in benches:
            bench_id = b.replace("/", "_")
            suite = SUITE_MAP.get(b, "custom")
            base_rec = {
                "core": c,
                "core_config": effective_cfg,
                "core_commit": meta["commit"],
                "isa": args.isa,
                "opt": args.opt,
                "test": b,
                "suite": suite,
                "status": "FAIL_COMPILE",
                "exit_code": -1,
                "cycles": 0,
                "instret": 0,
                "cpi": 0.0,
                "ipc": 0.0,
                "code_size_bytes": bench_meta.get(b, {}).get("code_bytes", 0),
                "freq_mhz": args.freq_mhz,
                "exec_time_us": 0.0,
                "stall_cycles": 0,
                "flush_events": 0,
                "bus_wait_cycles": 0,
                "i_reads": 0,
                "d_reads": 0,
                "d_writes": 0,
                "roi_used": False,
                "roi_cycles": 0,
                "roi_instret": 0,
                "roi_cpi": 0.0,
                "roi_exec_time_us": 0.0,
                "roi_stall_cycles": 0,
                "roi_flush_events": 0,
                "roi_bus_wait_cycles": 0,
                "log_file": "",
                "run_mode": "baremetal_full",
            }

            if core_ok[c] == "SKIP":
                base_rec["status"] = "SKIP_INCOMPATIBLE"
                records.append(base_rec)
                continue

            if not core_ok[c] or not bench_ok[b]:
                base_rec["status"] = "FAIL_COMPILE"
                any_failed = True
                records.append(base_rec)
                continue

            sim_cmd = [
                str(sim_bin),
                f"+CORE={c}",
                f"+BENCH={b}",
                f"+HEX={bench_meta[b]['hex']}",
                f"+CODE_BYTES={bench_meta[b]['code_bytes']}",
                f"+FREQ_MHZ={args.freq_mhz}",
                f"+MAX_CYCLES={args.max_cycles}",
            ]
            if args.vcd:
                sim_cmd.append(f"+VCD={out_dir / f'{c}_{bench_id}.vcd'}")

            sim_res = run_cmd(sim_cmd)
            log_file = out_dir / f"{c}_{bench_id}.log"
            log_file.write_text(sim_res.stdout, encoding="utf-8")

            metric = parse_metric_line(sim_res.stdout)
            status = map_sim_status(sim_res.returncode, metric)
            if status != "PASS":
                any_failed = True

            cycles = int(metric.get("cycles", 0))
            instret = int(metric.get("instret", 0))
            cpi = round(cycles / instret, 4) if instret > 0 else 0.0
            ipc = round(instret / cycles, 4) if cycles > 0 else 0.0
            exec_us = round(cycles / args.freq_mhz, 4) if args.freq_mhz > 0 else 0.0

            roi_used = int(metric.get("roi_used", 0)) != 0
            roi_cycles = int(metric.get("roi_cycles", 0))
            roi_instret = int(metric.get("roi_instret", 0))
            roi_cpi = round(roi_cycles / roi_instret, 4) if roi_instret > 0 else 0.0
            roi_exec_us = round(roi_cycles / args.freq_mhz, 4) if args.freq_mhz > 0 else 0.0

            if b == "coremark":
                cm_iters = os.environ.get("COREMARK_ITERS", "1")
                run_mode = f"sim_regression_iter{cm_iters}_not_official_coremark"
            elif roi_used:
                run_mode = "baremetal_roi"
            else:
                run_mode = "baremetal_full"

            base_rec.update({
                "status": status,
                "exit_code": int(metric.get("exit", sim_res.returncode)),
                "cycles": cycles,
                "instret": instret,
                "cpi": cpi,
                "ipc": ipc,
                "code_size_bytes": int(metric.get("code_bytes", base_rec["code_size_bytes"])),
                "exec_time_us": exec_us,
                "stall_cycles": int(metric.get("stall", 0)),
                "flush_events": int(metric.get("flush", 0)),
                "bus_wait_cycles": int(metric.get("bus_wait", 0)),
                "i_reads": int(metric.get("i_rd", 0)),
                "d_reads": int(metric.get("d_rd", 0)),
                "d_writes": int(metric.get("d_wr", 0)),
                "roi_used": roi_used,
                "roi_cycles": roi_cycles,
                "roi_instret": roi_instret,
                "roi_cpi": roi_cpi,
                "roi_exec_time_us": roi_exec_us,
                "roi_stall_cycles": int(metric.get("roi_stall", 0)),
                "roi_flush_events": int(metric.get("roi_flush", 0)),
                "roi_bus_wait_cycles": int(metric.get("roi_bus_wait", 0)),
                "log_file": format_path(log_file),
                "run_mode": run_mode,
            })
            records.append(base_rec)

    # 4. 导出 results.json（包含完整编译参数、存储模型、计时起止规则与各测试日志路径，便于 B 线 CI 复跑）
    cross_prefix = os.environ.get("CROSS", "riscv64-unknown-elf-")
    json_payload = {
        "schema_version": "1.0",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "environment": {
            "isa": args.isa,
            "mabi": "ilp32",
            "opt": args.opt,
            "config_tag": config_tag,
            "core_defines": args.core_defines.strip(),
            "freq_mhz": args.freq_mhz,
            "max_cycles": args.max_cycles,
            "cflags": (
                f"-march={args.isa} -mabi=ilp32 {args.opt} -g -Wall -Wextra "
                "-ffreestanding -nostdlib -fno-builtin -fno-tree-loop-distribute-patterns"
            ),
            "ldflags": "-T bench/common/linker.ld -nostdlib -Wl,--no-warn-rwx-segments",
            "gcc": get_tool_version([f"{cross_prefix}gcc", "--version"]),
            "verilator": get_tool_version(["verilator", "--version"]),
            "memory": {
                "type": "onchip_dual_port_sram",
                "size_kb": 256,
                "base_addr": "0x00000000",
                "end_addr": "0x0003ffff",
                "stack_top": "0x00040000",
                "bus_protocol": "dual_axi4_lite",
                "latency_cycles": 1,
                "icache": False,
                "dcache": False,
            },
            "timing": {
                "counter": "verilator_tb_top_unified_cycle_counter",
                "full_window_rule": "resetn_deassert_to_mmio_exit_0x10000000_plus_2_drain_cycles",
                "roi_window_rule": "mmio_timer_0x10000008_write_nonzero_start_to_write_zero_stop",
                "notes": "No mcycle CSR dependency; identical firmware.hex executed on all cores. CoreMark uses short iterations for fast regression/architecture comparison only (not an official EEMBC >=10s score).",
            },
        },
        "cores": core_meta,
        "records": records,
    }
    json_path = out_dir / "results.json"
    json_path.write_text(json.dumps(json_payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    # 5. 导出 summary.csv
    csv_fields = [
        "core", "core_config", "core_commit", "isa", "opt", "test", "suite",
        "status", "exit_code", "cycles", "instret", "cpi", "ipc",
        "code_size_bytes", "freq_mhz", "exec_time_us",
        "stall_cycles", "flush_events", "bus_wait_cycles",
        "i_reads", "d_reads", "d_writes",
        "roi_used", "roi_cycles", "roi_instret", "roi_cpi",
        "roi_exec_time_us", "roi_stall_cycles", "roi_flush_events", "roi_bus_wait_cycles",
        "log_file", "run_mode",
    ]
    csv_path = out_dir / "summary.csv"
    with csv_path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=csv_fields)
        writer.writeheader()
        for r in records:
            writer.writerow(r)

    # 6. 终端打印直观汇总对比表
    print(f"\n==================== RISCV-BENCH REPORT ({args.isa} {args.opt} @ {args.freq_mhz:.0f} MHz) ====================")
    header = (
        f"{'Core':<10} {'Test':<11} {'Suite':<10} {'Status':<8} "
        f"{'Cycles':>9} {'Instret':>9} {'CPI':>6} {'CodeB':>6} "
        f"{'Exec(us)':>9} {'Stall':>8} {'Flush':>7} {'BusW':>5}"
    )
    print(header)
    print("-" * len(header))
    for r in records:
        print(
            f"{r['core']:<10} {r['test']:<11} {r['suite']:<10} {r['status']:<8} "
            f"{r['cycles']:>9d} {r['instret']:>9d} {r['cpi']:>6.3f} {r['code_size_bytes']:>6d} "
            f"{r['exec_time_us']:>9.2f} {r['stall_cycles']:>8d} {r['flush_events']:>7d} {r['bus_wait_cycles']:>5d}"
        )

    # 若同时跑了 ibex 和 picorv32，额外打印同台提速比与退休指令一致性检查
    by_key = {(r["core"], r["test"]): r for r in records}
    if "ibex" in cores and "picorv32" in cores:
        print("\n-------------------- Ibex vs PicoRV32 Head-to-Head --------------------")
        print(f"{'Test':<11} {'Instret(Eq?)':>14} {'Pico Cycles':>12} {'Ibex Cycles':>12} {'Pico CPI':>9} {'Ibex CPI':>9} {'Speedup':>9}")
        speedups = []
        for b in benches:
            rp = by_key.get(("picorv32", b))
            ri = by_key.get(("ibex", b))
            if rp and ri and rp["status"] == "PASS" and ri["status"] == "PASS" and ri["cycles"] > 0:
                sp = rp["cycles"] / ri["cycles"]
                speedups.append(sp)
                eq_tag = "OK" if rp["instret"] == ri["instret"] else f"DIFF({rp['instret']}/{ri['instret']})"
                inst_col = f"{ri['instret']} ({eq_tag})"
                print(
                    f"{b:<11} {inst_col:>14} "
                    f"{rp['cycles']:>12d} {ri['cycles']:>12d} "
                    f"{rp['cpi']:>9.3f} {ri['cpi']:>9.3f} {sp:>8.2f}x"
                )
        if speedups:
            geomean = math.exp(sum(math.log(x) for x in speedups) / len(speedups))
            print(f"Geometric Mean Speedup (Ibex / PicoRV32 over {len(speedups)} tests): {geomean:.2f}x")

    # 若本次测试中有基准启用了 0x1000_0008 ROI 计时触发口，额外打印纯核心区指标摘要
    roi_recs = [r for r in records if r["roi_used"]]
    if roi_recs:
        print("\n-------------------- ROI Window Summary (0x1000_0008 Triggered) --------------------")
        print(f"{'Core':<10} {'Test':<16} {'ROI Cycles':>11} {'ROI Instret':>11} {'ROI CPI':>8} {'ROI(us)':>10} {'Stall':>8} {'Flush':>7} {'BusW':>5}")
        for r in roi_recs:
            print(
                f"{r['core']:<10} {r['test']:<16} {r['roi_cycles']:>11d} {r['roi_instret']:>11d} "
                f"{r['roi_cpi']:>8.3f} {r['roi_exec_time_us']:>10.2f} "
                f"{r['roi_stall_cycles']:>8d} {r['roi_flush_events']:>7d} {r['roi_bus_wait_cycles']:>5d}"
            )

    print(f"\nSaved: {format_path(json_path)}  &  {format_path(csv_path)}")
    return 1 if any_failed else 0


if __name__ == "__main__":
    sys.exit(main())
