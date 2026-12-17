#!/usr/bin/env python3
"""
riscv-bench 多核自动评测与结构化报表导出脚本 (scripts/run_bench.py)

功能：
  1. 批量编译并运行指定处理器核 x 基准程序矩阵（每核只编译一次 Verilator，秒级跑完全套）；
  2. 严格对齐 B 线 6 态 status 枚举（PASS / FAIL_WRONG_RESULT / FAIL_COMPILE /
     FAIL_SIM_ERROR / TIMEOUT / SKIP_INCOMPATIBLE）；
  3. 导出 results/results.json（结构化元数据 + 全字段指标）与 results/summary.csv；
  4. 终端打印多核并排对比表（含全核退休指令数一致性核验与相对基线核提速比）。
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

DEFAULT_CORES = ["ibex", "picorv32", "vexriscv"]

# 按“测试集名称（suite）”分组注册：新增测试集只需在此登记，无需按快慢分类
SUITES = {
    "sanity": [
        "smoke",
    ],
    "microbench": [
        "matmul",
        "crc32",
        "fir",
        "bsearch",
        "qsort",
        "mem_stream",
    ],
    "coremark": [
        "coremark",
    ],
    "embench": [
        "embench/src/aha-mont64",
        "embench/src/crc32",
        "embench/src/edn",
        "embench/src/huffbench",
        "embench/src/matmult-int",
        "embench/src/md5sum",
        "embench/src/nettle-aes",
        "embench/src/nettle-sha256",
        "embench/src/nsichneu",
        "embench/src/picojpeg",
        "embench/src/qrduino",
        "embench/src/sglib-combined",
        "embench/src/slre",
        "embench/src/tarfind",
        "embench/src/ud",
        "embench/src/xgboost",
    ],
    "rv32ui": [
        "riscv-tests/rv32ui/add",
        "riscv-tests/rv32ui/addi",
        "riscv-tests/rv32ui/and",
        "riscv-tests/rv32ui/andi",
        "riscv-tests/rv32ui/auipc",
        "riscv-tests/rv32ui/beq",
        "riscv-tests/rv32ui/bge",
        "riscv-tests/rv32ui/bgeu",
        "riscv-tests/rv32ui/blt",
        "riscv-tests/rv32ui/bltu",
        "riscv-tests/rv32ui/bne",
        "riscv-tests/rv32ui/jal",
        "riscv-tests/rv32ui/jalr",
        "riscv-tests/rv32ui/lb",
        "riscv-tests/rv32ui/lbu",
        "riscv-tests/rv32ui/ld_st",
        "riscv-tests/rv32ui/lh",
        "riscv-tests/rv32ui/lhu",
        "riscv-tests/rv32ui/lui",
        "riscv-tests/rv32ui/lw",
        "riscv-tests/rv32ui/or",
        "riscv-tests/rv32ui/ori",
        "riscv-tests/rv32ui/sb",
        "riscv-tests/rv32ui/sh",
        "riscv-tests/rv32ui/simple",
        "riscv-tests/rv32ui/sll",
        "riscv-tests/rv32ui/slli",
        "riscv-tests/rv32ui/slt",
        "riscv-tests/rv32ui/slti",
        "riscv-tests/rv32ui/sltiu",
        "riscv-tests/rv32ui/sltu",
        "riscv-tests/rv32ui/sra",
        "riscv-tests/rv32ui/srai",
        "riscv-tests/rv32ui/srl",
        "riscv-tests/rv32ui/srli",
        "riscv-tests/rv32ui/st_ld",
        "riscv-tests/rv32ui/sub",
        "riscv-tests/rv32ui/sw",
        "riscv-tests/rv32ui/xor",
        "riscv-tests/rv32ui/xori",
    ],
    "rv32um": [
        "riscv-tests/rv32um/div",
        "riscv-tests/rv32um/divu",
        "riscv-tests/rv32um/mul",
        "riscv-tests/rv32um/mulh",
        "riscv-tests/rv32um/mulhsu",
        "riscv-tests/rv32um/mulhu",
        "riscv-tests/rv32um/rem",
        "riscv-tests/rv32um/remu",
    ],
}

# 各测试集默认仿真周期上限（命令行显式指定 --max-cycles 时统一按命令行覆盖）
SUITE_DEFAULT_MAX_CYCLES = {
    "sanity": 5_000_000,
    "microbench": 5_000_000,
    "coremark": 20_000_000,
    "embench": 500_000_000,
    "rv32ui": 1_000_000,
    "rv32um": 1_000_000,
}

# 各测试集必需的 RV32 单字母 ISA 扩展（不满足时自动记为 SKIP_INCOMPATIBLE，不报编译错）
SUITE_REQUIRED_EXT = {
    "rv32um": "m",
}

DEFAULT_BENCHES = [
    (name, suite)
    for suite, names in SUITES.items()
    for name in names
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
        help="Comma-separated core names (default: ibex,picorv32,vexriscv)",
    )
    parser.add_argument(
        "--baseline-core",
        default="",
        help="Baseline core for Head-to-Head speedup (default: picorv32 if present, else first active core)",
    )
    parser.add_argument(
        "--suite",
        default="all",
        help=(
            "Benchmark suite(s) to run: 'all' or comma-separated names from "
            f"{','.join(SUITES.keys())} (default: all)"
        ),
    )
    parser.add_argument(
        "--benches",
        default="",
        help="Optional explicit comma-separated benchmark names (overrides --suite)",
    )
    parser.add_argument("--isa", default="rv32i", help="RISC-V -march value (default: rv32i)")
    parser.add_argument("--opt", default="-O2", help="GCC optimization flag (default: -O2)")
    parser.add_argument("--config-tag", default="", help="Optional simulator config tag (default: same as --isa)")
    parser.add_argument("--core-defines", default="", help="Extra Verilator +define+ flags for DSE sweeps")
    parser.add_argument("--freq-mhz", type=float, default=100.0, help="Assumed frequency in MHz (default: 100.0)")
    parser.add_argument(
        "--max-cycles",
        type=int,
        default=0,
        help="Timeout cycle limit (0 = auto per-suite default; >0 overrides all)",
    )
    parser.add_argument("--vcd", action="store_true", help="Dump VCD waveform for each run")
    parser.add_argument("--out-dir", default="results", help="Output directory (default: results)")
    args = parser.parse_args()

    cores = [c.strip() for c in re.split(r"[,\s]+", args.cores) if c.strip()]
    if args.benches.strip():
        benches = [b.strip() for b in re.split(r"[,\s]+", args.benches) if b.strip()]
        selected_suite_label = "custom"
    else:
        req_suites = [s.strip() for s in re.split(r"[,\s]+", args.suite) if s.strip()]
        if not req_suites or "all" in req_suites:
            benches = [name for name, _ in DEFAULT_BENCHES]
            selected_suite_label = "all"
        else:
            unknown = [s for s in req_suites if s not in SUITES]
            if unknown:
                valid = ", ".join(["all", *SUITES.keys()])
                print(
                    f"[ERROR] Unknown suite(s): {', '.join(unknown)}. Valid options: {valid}",
                    file=sys.stderr,
                )
                return 2
            benches = []
            seen = set()
            for s in req_suites:
                for b in SUITES[s]:
                    if b not in seen:
                        benches.append(b)
                        seen.add(b)
            selected_suite_label = ",".join(req_suites)

    config_tag = args.config_tag.strip() or args.isa
    out_dir = ROOT_DIR / args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    core_meta = {c: parse_core_yaml(c) for c in cores}

    # 1. 预编译各基准程序（所有核共享同一份 firmware.hex；若全部核或 ISA 扩展均不兼容则跳过编译）
    isa_base = args.isa.split("_", 1)[0].lower()
    isa_exts = isa_base[4:] if isa_base.startswith("rv32") else isa_base
    any_compatible_core = any(args.isa in core_meta[c]["supported_isa"] for c in cores)
    bench_ok = {}
    bench_meta = {}
    opt_clean = args.opt.replace("-", "")
    for b in benches:
        b_suite = SUITE_MAP.get(b, "custom")
        req_ext = SUITE_REQUIRED_EXT.get(b_suite)
        if req_ext and req_ext not in isa_exts:
            bench_ok[b] = "SKIP"
            continue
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
    total_runs = len(cores) * len(benches)
    run_idx = 0
    used_max_cycles = []

    for c in cores:
        meta = core_meta[c]
        sim_bin = ROOT_DIR / "build" / f"sim_{c}_{config_tag}" / "Vsoc_top"
        effective_cfg = (
            meta["config_name"]
            if (args.isa == meta["default_isa"] and config_tag == args.isa and not args.core_defines.strip())
            else f"{c}_{config_tag}"
        )
        for b in benches:
            run_idx += 1
            bench_id = b.replace("/", "_")
            suite = SUITE_MAP.get(b, "custom")
            eff_max_cycles = (
                args.max_cycles
                if args.max_cycles > 0
                else SUITE_DEFAULT_MAX_CYCLES.get(suite, 5_000_000)
            )
            used_max_cycles.append(eff_max_cycles)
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

            if core_ok[c] == "SKIP" or bench_ok[b] == "SKIP":
                base_rec["status"] = "SKIP_INCOMPATIBLE"
                base_rec["exit_code"] = 0
                print(
                    f"[{run_idx:>{len(str(total_runs))}}/{total_runs}] "
                    f"{c:<9} {b:<26} {'SKIP_INCOMPATIBLE':<17} (isa={args.isa})",
                    flush=True,
                )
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
                f"+MAX_CYCLES={eff_max_cycles}",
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
            elif suite == "embench":
                gsf = os.environ.get("EMBENCH_GSF", "1")
                run_mode = f"baremetal_roi_gsf{gsf}"
            elif suite in ("rv32ui", "rv32um"):
                run_mode = "isa_compliance_asm"
            elif roi_used:
                run_mode = "baremetal_roi"
            else:
                run_mode = "baremetal_full"

            print(
                f"[{run_idx:>{len(str(total_runs))}}/{total_runs}] "
                f"{c:<9} {b:<26} {status:<8} cycles={cycles}",
                flush=True,
            )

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
    reported_max_cycles = args.max_cycles if args.max_cycles > 0 else (max(used_max_cycles) if used_max_cycles else 5_000_000)
    json_payload = {
        "schema_version": "1.0",
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "environment": {
            "suite": selected_suite_label,
            "isa": args.isa,
            "mabi": "ilp32",
            "opt": args.opt,
            "config_tag": config_tag,
            "core_defines": args.core_defines.strip(),
            "freq_mhz": args.freq_mhz,
            "max_cycles": reported_max_cycles,
            "max_cycles_policy": "explicit_override" if args.max_cycles > 0 else "per_suite_default",
            "cflags": (
                f"-march={args.isa} -mabi=ilp32 {args.opt} -g -Wall -Wextra "
                "-ffreestanding -nostdlib -fno-builtin -fno-tree-loop-distribute-patterns "
                "-Ibench/common -Ibench/common/libc"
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

    # 6. 终端打印直观汇总对比表（列宽按当前批次最长内容自动对齐）
    w_core = max(10, max((len(r["core"]) for r in records), default=4) + 1)
    w_test = max(11, max((len(r["test"]) for r in records), default=4) + 1)
    w_suite = max(10, max((len(r["suite"]) for r in records), default=5) + 1)
    w_status = max(8, max((len(r["status"]) for r in records), default=6) + 1)
    w_cyc = max(9, max((len(str(r["cycles"])) for r in records), default=1))
    w_ins = max(9, max((len(str(r["instret"])) for r in records), default=1))
    w_code = max(6, max((len(str(r["code_size_bytes"])) for r in records), default=1))
    w_exec = max(9, max((len(f"{r['exec_time_us']:.2f}") for r in records), default=4))
    w_stall = max(8, max((len(str(r["stall_cycles"])) for r in records), default=1))
    w_flush = max(7, max((len(str(r["flush_events"])) for r in records), default=1))
    w_busw = max(5, max((len(str(r["bus_wait_cycles"])) for r in records), default=1))

    print(
        f"\n==================== RISCV-BENCH REPORT "
        f"(suite={selected_suite_label}, {args.isa} {args.opt} @ {args.freq_mhz:.0f} MHz) ===================="
    )
    header = (
        f"{'Core':<{w_core}} {'Test':<{w_test}} {'Suite':<{w_suite}} {'Status':<{w_status}} "
        f"{'Cycles':>{w_cyc}} {'Instret':>{w_ins}} {'CPI':>6} {'CodeB':>{w_code}} "
        f"{'Exec(us)':>{w_exec}} {'Stall':>{w_stall}} {'Flush':>{w_flush}} {'BusW':>{w_busw}}"
    )
    print(header)
    print("-" * len(header))
    for r in records:
        print(
            f"{r['core']:<{w_core}} {r['test']:<{w_test}} {r['suite']:<{w_suite}} {r['status']:<{w_status}} "
            f"{r['cycles']:>{w_cyc}d} {r['instret']:>{w_ins}d} {r['cpi']:>6.3f} {r['code_size_bytes']:>{w_code}d} "
            f"{r['exec_time_us']:>{w_exec}.2f} {r['stall_cycles']:>{w_stall}d} "
            f"{r['flush_events']:>{w_flush}d} {r['bus_wait_cycles']:>{w_busw}d}"
        )

    # 若至少有 2 颗核跑出 PASS，额外打印通用 N 核同台对比表（含全核退休指令一致性与相对基线核提速比）
    def short_core_label(name: str) -> str:
        return {"picorv32": "Pico", "ibex": "Ibex", "vexriscv": "Vex"}.get(name, name)

    by_key = {(r["core"], r["test"]): r for r in records}
    active_cores = [
        c for c in cores if any(by_key.get((c, b), {}).get("status") == "PASS" for b in benches)
    ]
    if len(active_cores) >= 2:
        req_base = args.baseline_core.strip()
        if req_base and req_base in active_cores:
            base_core = req_base
        elif "picorv32" in active_cores:
            base_core = "picorv32"
        else:
            base_core = active_cores[0]
        other_cores = [c for c in active_cores if c != base_core]
        ordered_cores = [base_core, *other_cores]

        h2h_rows = []
        speedups: dict[str, list[float]] = {c: [] for c in other_cores}
        suite_speedups: dict[str, dict[str, list[float]]] = {c: {} for c in other_cores}
        for b in benches:
            recs = [by_key.get((c, b)) for c in ordered_cores]
            if not all(r and r["status"] == "PASS" and r["cycles"] > 0 for r in recs):
                continue
            base_r = recs[0]
            instrets = [r["instret"] for r in recs]
            if len(set(instrets)) == 1:
                inst_col = f"{instrets[0]} (OK)"
            else:
                inst_col = "DIFF(" + "/".join(str(x) for x in instrets) + ")"
            cycs = [r["cycles"] for r in recs]
            cpis = [r["cpi"] for r in recs]
            sps = []
            for c, r in zip(other_cores, recs[1:]):
                sp = base_r["cycles"] / r["cycles"]
                sps.append(sp)
                speedups[c].append(sp)
                suite_speedups[c].setdefault(r["suite"], []).append(sp)
            h2h_rows.append((b, inst_col, cycs, cpis, sps))

        if h2h_rows:
            labels = {c: short_core_label(c) for c in ordered_cores}
            base_lbl = labels[base_core]
            title_cores = " vs ".join(labels[c] for c in [*other_cores, base_core])
            w_ht = max(11, max(len(x[0]) for x in h2h_rows) + 1)
            w_hi = max(14, max(len(x[1]) for x in h2h_rows))
            w_cycs = [
                max(len(f"{labels[c]} Cyc"), 9, max(len(str(x[2][i])) for x in h2h_rows))
                for i, c in enumerate(ordered_cores)
            ]
            w_cpis = [max(len(f"{labels[c]} CPI"), 8) for c in ordered_cores]
            w_sps = [max(len(f"{labels[c]}/{base_lbl}"), 8) for c in other_cores]

            print(f"\n-------------------- {title_cores} Head-to-Head (base={base_core}) --------------------")
            h_parts = [f"{'Test':<{w_ht}}", f"{'Instret(Eq?)':>{w_hi}}"]
            h_parts += [f"{labels[c] + ' Cyc':>{w_cycs[i]}}" for i, c in enumerate(ordered_cores)]
            h_parts += [f"{labels[c] + ' CPI':>{w_cpis[i]}}" for i, c in enumerate(ordered_cores)]
            h_parts += [f"{labels[c] + '/' + base_lbl:>{w_sps[i]}}" for i, c in enumerate(other_cores)]
            h_line = " ".join(h_parts)
            print(h_line)
            print("-" * len(h_line))
            for b, inst_col, cycs, cpis, sps in h2h_rows:
                r_parts = [f"{b:<{w_ht}}", f"{inst_col:>{w_hi}}"]
                r_parts += [f"{cycs[i]:>{w_cycs[i]}d}" for i in range(len(ordered_cores))]
                r_parts += [f"{cpis[i]:>{w_cpis[i]}.3f}" for i in range(len(ordered_cores))]
                r_parts += [f"{sps[i]:>{w_sps[i] - 1}.2f}x" for i in range(len(other_cores))]
                print(" ".join(r_parts))
            for c in other_cores:
                lbl = labels[c]
                vals = speedups[c]
                geomean = math.exp(sum(math.log(x) for x in vals) / len(vals))
                print(f"Geometric Mean Speedup ({lbl} / {base_lbl} over {len(vals)} tests): {geomean:.2f}x")
                if len(suite_speedups[c]) > 1:
                    parts = []
                    for s_name, s_vals in suite_speedups[c].items():
                        s_gm = math.exp(sum(math.log(x) for x in s_vals) / len(s_vals))
                        parts.append(f"{s_name}({len(s_vals)}): {s_gm:.2f}x")
                    print(f"  Per-suite ({lbl} / {base_lbl}): " + " | ".join(parts))

    # 若本次测试中有基准启用了 0x1000_0008 ROI 计时触发口，额外打印纯核心区指标摘要
    roi_recs = [r for r in records if r["roi_used"]]
    if roi_recs:
        w_rt = max(16, max(len(r["test"]) for r in roi_recs) + 1)
        w_rc = max(11, max(len(str(r["roi_cycles"])) for r in roi_recs))
        w_ri = max(11, max(len(str(r["roi_instret"])) for r in roi_recs))
        w_re = max(10, max(len(f"{r['roi_exec_time_us']:.2f}") for r in roi_recs))
        w_rs = max(8, max(len(str(r["roi_stall_cycles"])) for r in roi_recs))
        w_rf = max(7, max(len(str(r["roi_flush_events"])) for r in roi_recs))
        w_rb = max(5, max(len(str(r["roi_bus_wait_cycles"])) for r in roi_recs))
        print("\n-------------------- ROI Window Summary (0x1000_0008 Triggered) --------------------")
        print(
            f"{'Core':<{w_core}} {'Test':<{w_rt}} {'ROI Cycles':>{w_rc}} {'ROI Instret':>{w_ri}} "
            f"{'ROI CPI':>8} {'ROI(us)':>{w_re}} {'Stall':>{w_rs}} {'Flush':>{w_rf}} {'BusW':>{w_rb}}"
        )
        for r in roi_recs:
            print(
                f"{r['core']:<{w_core}} {r['test']:<{w_rt}} {r['roi_cycles']:>{w_rc}d} {r['roi_instret']:>{w_ri}d} "
                f"{r['roi_cpi']:>8.3f} {r['roi_exec_time_us']:>{w_re}.2f} "
                f"{r['roi_stall_cycles']:>{w_rs}d} {r['roi_flush_events']:>{w_rf}d} {r['roi_bus_wait_cycles']:>{w_rb}d}"
            )

    print(f"\nSaved: {format_path(json_path)}  &  {format_path(csv_path)}")
    return 1 if any_failed else 0


if __name__ == "__main__":
    sys.exit(main())
