// =============================================================================
// 通用 Verilator C++ 仿真与性能评测驱动 (platform/sim/tb_top.cpp)
// 特性：
//   - 编译一次即可通过 +HEX=<path> 运行任意裸机基准（免重编译！）
//   - 可选 +VCD=<path> 按需导出波形（批量跑分不开 VCD，速度极快）
//   - 统一输出毕设全部 6 项核心指标：
//     cycles, instret, cpi, code_bytes, exec_us(@假定频率), stall/flush/访存统计
//   - 严格返回进程退出码：PASS -> 0，FAIL/越界/异常/超时 -> 非 0（天然对接 CI）
// =============================================================================
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#include "Vsoc_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static std::string get_plusarg_str(int argc, char** argv, const char* prefix, const std::string& def) {
    size_t len = std::strlen(prefix);
    for (int i = 1; i < argc; ++i) {
        if (std::strncmp(argv[i], prefix, len) == 0) {
            return std::string(argv[i] + len);
        }
    }
    return def;
}

static uint64_t get_plusarg_u64(int argc, char** argv, const char* prefix, uint64_t def) {
    std::string s = get_plusarg_str(argc, argv, prefix, "");
    if (s.empty()) return def;
    return std::strtoull(s.c_str(), nullptr, 10);
}

static double get_plusarg_dbl(int argc, char** argv, const char* prefix, double def) {
    std::string s = get_plusarg_str(argc, argv, prefix, "");
    if (s.empty()) return def;
    return std::strtod(s.c_str(), nullptr);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    const std::string core_name   = get_plusarg_str(argc, argv, "+CORE=",       "unknown");
    const std::string bench_name  = get_plusarg_str(argc, argv, "+BENCH=",      "unknown");
    const std::string hex_path    = get_plusarg_str(argc, argv, "+HEX=",        "firmware.hex");
    const std::string vcd_path    = get_plusarg_str(argc, argv, "+VCD=",        "");
    const uint64_t    max_cycles  = get_plusarg_u64(argc, argv, "+MAX_CYCLES=", 5000000ULL);
    const uint64_t    code_bytes  = get_plusarg_u64(argc, argv, "+CODE_BYTES=", 0ULL);
    const double      freq_mhz    = get_plusarg_dbl(argc, argv, "+FREQ_MHZ=",   100.0);

    // 启动仿真前校验固件文件存在且可读，避免 $readmemh 告警后静默执行全零内存
    if (FILE* f = std::fopen(hex_path.c_str(), "r")) {
        std::fclose(f);
    } else {
        std::fprintf(stderr, "[ERROR] Firmware hex file not found or unreadable: %s\n", hex_path.c_str());
        return 5;
    }

    auto* top = new Vsoc_top;
    VerilatedVcdC* tfp = nullptr;
    if (!vcd_path.empty()) {
        Verilated::traceEverOn(true);
        tfp = new VerilatedVcdC;
        top->trace(tfp, 99);
        tfp->open(vcd_path.c_str());
    }

    uint64_t sim_time = 0; // ps (10ns period -> 5000ps half-cycle)
    auto tick = [&]() {
        top->clk = 1;
        top->eval();
        if (tfp) tfp->dump(sim_time);
        sim_time += 5000;

        top->clk = 0;
        top->eval();
        if (tfp) tfp->dump(sim_time);
        sim_time += 5000;
    };

    // 1. 复位 10 个周期
    top->resetn = 0;
    top->clk    = 0;
    for (int i = 0; i < 10; ++i) {
        tick();
    }
    top->resetn = 1;

    // 2. 正式运行并采样统计全程序指标 + 可选 ROI 核心区指标 (0x1000_0008 开关)
    uint64_t cycles       = 0;
    uint64_t instret      = 0;
    uint64_t stall_cycles = 0;
    uint64_t flush_events = 0;
    uint64_t i_reads      = 0;
    uint64_t d_reads      = 0;
    uint64_t d_writes     = 0;
    uint64_t bus_waits    = 0;

    bool     roi_seen     = false;
    uint64_t roi_cycles   = 0;
    uint64_t roi_instret  = 0;
    uint64_t roi_stall    = 0;
    uint64_t roi_flush    = 0;
    uint64_t roi_bus_wait = 0;

    int         ret_status = 0;
    std::string status_str = "PASS";
    int32_t     exit_code  = 0;
    int         post_exit_drain = 0;

    while (cycles < max_cycles) {
        tick();
        ++cycles;

        if (top->perf_instret_inc)    ++instret;
        if (top->perf_stall_inc)      ++stall_cycles;
        if (top->perf_flush_inc)      ++flush_events;
        if (top->stat_i_read_fire)    ++i_reads;
        if (top->stat_d_read_fire)    ++d_reads;
        if (top->stat_d_write_fire)   ++d_writes;
        if (top->stat_bus_wait_cycle) ++bus_waits;

        if (top->roi_active) {
            roi_seen = true;
            ++roi_cycles;
            if (top->perf_instret_inc)    ++roi_instret;
            if (top->perf_stall_inc)      ++roi_stall;
            if (top->perf_flush_inc)      ++roi_flush;
            if (top->stat_bus_wait_cycle) ++roi_bus_wait;
        }

        if (top->bus_err) {
            status_str = "BUS_ERR";
            ret_status = 2;
            std::fprintf(stderr, "\n[FAIL] Bus error (unmapped access) at addr=0x%08x, cycle=%llu\n",
                         top->bus_err_addr, (unsigned long long)cycles);
            break;
        }

        if (top->exit_seen) {
            exit_code = static_cast<int32_t>(top->exit_code);
            if (exit_code != 0) {
                status_str = "FAIL_EXIT";
                ret_status = 1;
            }
            // 多走 2 拍让最后一笔写回执 B 通道完全落定，波形更整洁
            ++post_exit_drain;
            if (post_exit_drain >= 2) {
                break;
            }
        } else if (top->trap) {
            status_str = "UNEXPECTED_TRAP";
            ret_status = 3;
            std::fprintf(stderr, "\n[FAIL] Unexpected CPU trap before exit_code write at cycle=%llu\n",
                         (unsigned long long)cycles);
            break;
        }
    }

    if (cycles >= max_cycles && !top->exit_seen && ret_status == 0) {
        status_str = "TIMEOUT";
        ret_status = 4;
        std::fprintf(stderr, "\n[FAIL] Simulation timeout after %llu cycles\n",
                     (unsigned long long)max_cycles);
    }

    if (tfp) {
        tfp->close();
        delete tfp;
    }
    delete top;

    // 3. 统一输出可读报告 + 机器可解析结构化摘要行（直接满足毕设与 B 线统计）
    const double cpi         = (instret > 0) ? (static_cast<double>(cycles) / static_cast<double>(instret)) : 0.0;
    const double exec_us     = (freq_mhz > 0.0) ? (static_cast<double>(cycles) / freq_mhz) : 0.0; // cycles / (MHz) = us
    const double roi_cpi     = (roi_instret > 0) ? (static_cast<double>(roi_cycles) / static_cast<double>(roi_instret)) : 0.0;
    const double roi_exec_us = (freq_mhz > 0.0) ? (static_cast<double>(roi_cycles) / freq_mhz) : 0.0;

    std::printf("\n==================== BENCHMARK SUMMARY ====================\n");
    std::printf("Core        : %s\n", core_name.c_str());
    std::printf("Benchmark   : %s\n", bench_name.c_str());
    std::printf("Status      : %s (exit_code=%d)\n", status_str.c_str(), exit_code);
    std::printf("Cycles      : %llu\n", (unsigned long long)cycles);
    std::printf("Instret     : %llu\n", (unsigned long long)instret);
    std::printf("CPI         : %.3f\n", cpi);
    std::printf("Code Size   : %llu bytes\n", (unsigned long long)code_bytes);
    std::printf("Exec Time   : %.3f us (@ %.1f MHz)\n", exec_us, freq_mhz);
    std::printf("Bottlenecks : stall_cycles=%llu, flush_events=%llu, bus_wait=%llu\n",
                (unsigned long long)stall_cycles,
                (unsigned long long)flush_events,
                (unsigned long long)bus_waits);
    std::printf("AXI Traffic : I_reads=%llu, D_reads=%llu, D_writes=%llu\n",
                (unsigned long long)i_reads,
                (unsigned long long)d_reads,
                (unsigned long long)d_writes);
    if (roi_seen) {
        std::printf("ROI Window  : cycles=%llu, instret=%llu, cpi=%.3f, exec_us=%.3f, stall=%llu, flush=%llu, bus_wait=%llu\n",
                    (unsigned long long)roi_cycles,
                    (unsigned long long)roi_instret,
                    roi_cpi,
                    roi_exec_us,
                    (unsigned long long)roi_stall,
                    (unsigned long long)roi_flush,
                    (unsigned long long)roi_bus_wait);
    }
    std::printf("===========================================================\n");
    std::printf("[METRIC] core=%s bench=%s status=%s exit=%d cycles=%llu instret=%llu cpi=%.4f code_bytes=%llu exec_us=%.4f stall=%llu flush=%llu bus_wait=%llu i_rd=%llu d_rd=%llu d_wr=%llu roi_used=%d roi_cycles=%llu roi_instret=%llu roi_stall=%llu roi_flush=%llu roi_bus_wait=%llu\n",
                core_name.c_str(), bench_name.c_str(), status_str.c_str(), exit_code,
                (unsigned long long)cycles, (unsigned long long)instret, cpi,
                (unsigned long long)code_bytes, exec_us,
                (unsigned long long)stall_cycles, (unsigned long long)flush_events,
                (unsigned long long)bus_waits, (unsigned long long)i_reads,
                (unsigned long long)d_reads, (unsigned long long)d_writes,
                roi_seen ? 1 : 0,
                (unsigned long long)roi_cycles, (unsigned long long)roi_instret,
                (unsigned long long)roi_stall, (unsigned long long)roi_flush,
                (unsigned long long)roi_bus_wait);

    return ret_status;
}
