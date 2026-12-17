# riscv-bench — 多核 RISC-V 处理器统一评测与对比平台

面向开源 RISC-V 处理器核的**统一裸机功能验证、双口 AXI4-Lite 仿真底座与多维性能评测仓库**。

- **设计原则**：不修改任何上游处理器核 RTL；所有待测核通过统一的 `core_axi_top` 插槽接入同一套双口 AXI4-Lite 256 KB SRAM + MMIO 仿真平台，运行完全相同的裸机 `firmware.hex`，确保多核横向对比与 B 线自动 CI 评测严格公平、可复现。
- **合规说明**：本仓库仅包含纯开源 RTL、自研评测底座、裸机测试程序与统计脚本，不含任何工艺库（PDK）、商业 EDA License 或内部会议资料。

---

## 1. 目录结构

```text
riscv-bench/
├── cores/                       # 待测开源处理器核（上游锁定版本 + core.yaml + 统一插槽封装）
│   ├── ibex/                    # lowRISC Ibex (Apache-2.0) —— B 线优先对齐接口主力核
│   │   ├── rtl/                 # 精简后的官方 Ibex RTL + lowRISC 通用原语
│   │   ├── ibex_wrapper.sv      # core_axi_top 插槽封装（内置零延迟 OBI -> AXI4-Lite 桥接）
│   │   ├── core.yaml            # 核元数据清单（版本、ISA、后端、顶层、可扫参数）
│   │   ├── filelist.f
│   │   ├── LICENSE
│   │   └── VERSION.md
│   ├── picorv32/                # YosysHQ PicoRV32 (ISC)
│   │   ├── rtl/picorv32.v
│   │   ├── picorv32_wrapper.sv  # core_axi_top 插槽封装
│   │   ├── core.yaml
│   │   ├── filelist.f
│   │   └── VERSION.md
│   └── vexriscv/                # SpinalHDL VexRiscv (MIT) —— 5 级有序哈佛双总线核
│       ├── rtl/                 # 4 份纯净无外部依赖的单文件 .v（rv32i / rv32im / rv32ic / rv32imc）
│       ├── gen/GenRiscvBench.scala  # 可复现 SpinalHDL 生成配方（支持扩展自定义变体）
│       ├── vexriscv_wrapper.sv  # core_axi_top 插槽封装（IBus/DBusSimple -> AXI4-Lite 桥接）
│       ├── core.yaml
│       ├── filelist.f
│       ├── LICENSE
│       └── VERSION.md
├── platform/                    # 多核共用统一评测底座（切换核时一字不改）
│   ├── rtl/
│   │   ├── axi_ram_mmio.sv      # 256 KB 双端口 AXI4-Lite SRAM + 串口/退出码 MMIO + 越界报错
│   │   └── soc_top.sv           # 统一 SoC 顶层：core_axi_top <-> axi_ram_mmio
│   └── sim/
│       └── tb_top.cpp           # 通用 Verilator C++ 驱动（+HEX= 动态加载，输出 [METRIC]）
├── bench/                       # 统一裸机测试与基准套件（所有核运行同一份 ELF/HEX）
│   ├── common/                  # 公共底座：start.S（0x00/0x80 双入口）、linker.ld、mmio.h、bin2hex.py
│   │   └── libc/                # 公共迷你裸机 C 库：memops.c（编进 libmem.a）+ 6 个标准库头文件
│   ├── smoke/                   # 冒烟自检（suite=sanity）：.bss 清零 / 求和 / 插排 / 字节半字访存
│   ├── matmul/                  # 微基准 1（suite=microbench）：8x8 整数矩阵乘法（嵌套循环 MAC + 跨步访存）
│   ├── crc32/                   # 微基准 2（suite=microbench）：IEEE 802.3 CRC32（按位分支 + 半字节查表双校验）
│   ├── fir/                     # 微基准 3（suite=microbench）：16 阶定点 FIR 滤波（DSP 滑动窗口 + 乘加）
│   ├── bsearch/                 # 微基准 4（suite=microbench）：512 次二分查找（纯 xorshift32，分支冲刷专项）
│   ├── qsort/                   # 微基准 5（suite=microbench）：128 元素递归快速排序（栈帧 + 访存分支综合）
│   ├── mem_stream/              # 微基准 6（suite=microbench）：1024 步指针追逐 + 搬运累加（Load-Use 与双总线专项）
│   ├── coremark/                # 国际标杆（suite=coremark）：EEMBC CoreMark（官方核心零改动 + ROI 计时）
│   ├── embench/                 # 国际标杆（suite=embench）：Embench-IoT 2.0 全部 16 项纯整数基准（官方源码零改动 + ROI 计时）
│   └── riscv-tests/             # 指令准入（suite=rv32ui 40 项 + rv32um 8 项）：官方 riscv-tests（源码零改动 + 双复位适配头）
├── docs/
│   └── USAGE.md                 # 平台完整使用手册、全部参数速查、DSE 调参配方与报表解读
├── scripts/
│   └── run_bench.py             # 自动跑分矩阵脚本，按 SUITE 灵活选跑并导出 results.json 与 summary.csv
├── results/                     # 自动生成的日志、JSON/CSV 报表与按需 VCD 波形（.gitignore 已排除）
├── Makefile                     # 一键编译、单核评测、多核对比与全量报表入口
└── .gitignore
```

---

## 2. 已接入处理器核与锁定版本

| 处理器核 (`CORE`) | 上游仓库 | 锁定 Commit | 许可证 | 微架构类型 | 当前默认配置 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `ibex` | `https://github.com/lowRISC/ibex` | `743aa1ac58a274d569e91814fc1b53e54ff804dd` | Apache-2.0 | 哈佛双总线、2 级有序流水线 | `RV32I`（无 Cache、无乘除、无分支预测） |
| `picorv32` | `https://github.com/YosysHQ/picorv32` | `ef203c2b0a3fb793280f5114941416c425c5b461` | ISC | 单总线、多周期状态机 | `RV32I`（无乘除、无桶形移位器） |
| `vexriscv` | `https://github.com/SpinalHDL/VexRiscv` | `baf7dc82f855eddaf5b0a20a6802c526f127e38a` | MIT | 哈佛双总线、5 级有序流水线 | `RV32I`（完整前递、桶形移位器、无乘除、无分支预测） |

> 完整元数据、支持指令集及可调设计空间参数均声明在各核目录下的 `core.yaml`。

---

## 3. 统一评测底座规范（对接 B 线自动 CI）

### 3.1 总线与内存映射

所有核统一挂接在 `platform/rtl/axi_ram_mmio.sv` 提供的双口 AXI4-Lite 底座（1 拍固定访问延迟、无 Cache）：

- **`S_AXI_I`**：只读指令口（供哈佛双总线核 Ibex / VexRiscv 连续流水取指；单总线核 PicoRV32 拉 0 闲置）。
- **`S_AXI_D`**：读写数据与 MMIO 口（单总线核的取指与访存统一走该端口）。

| 地址区间 | 用途 | 行为说明 |
| :--- | :--- | :--- |
| `0x0000_0000 ~ 0x0003_FFFF` | 256 KB 片上双口 SRAM | 存放 `.text` / `.rodata` / `.data` / `.bss` 与栈（`_stack_top = 0x0004_0000`） |
| `0x1000_0004`（写） | 虚拟串口 TX | 写低 8 位立即实时输出字符到标准输出 |
| `0x1000_0000`（写） | 程序退出码寄存器 | 写入 `main()` 返回值 `a0` 后锁存 `exit_seen=1`、`exit_code=wdata` 并正常结束仿真 |
| `0x1000_0008`（写） | 统一 ROI 计时触发口 | 写非 0 开启核心区计时（`sim_timer_start()`），写 0 关闭（`sim_timer_stop()`），供 CoreMark/Embench 精确隔离初始化开销 |
| 其他未映射地址 | 越界保护 | 拉高 `bus_err=1`、回 AXI `SLVERR`（`2'b10`）并以非零状态码报错终止 |

### 3.2 统一复位、状态码与报表 Schema

- **统一复位**：`bench/common/start.S` 在 `0x0000_0000`（PicoRV32 / VexRiscv）和 `0x0000_0080`（Ibex `boot_addr_i=0`）各放 1 条 `j _reset_entry`，确保所有核执行完全相同的 `firmware.hex` 且退休指令数严格相等。
- **插件化多文件测试接入**：`Makefile` 自动扫描 `bench/<BENCH>/*.c` 并加载可选的 `bench/<BENCH>/bench.mk`（可在其中通过 `BENCH_SRCS += ...`、`BENCH_HDRS += ...`、`BENCH_CFLAGS += ...` 追加外部测试集公共源码与编译宏），接入 CoreMark / Embench-IoT 等多文件套件时无需改动主 `Makefile` 与硬件底座。
- **统一 6 态 `status`**：`PASS` / `FAIL_WRONG_RESULT` / `FAIL_COMPILE` / `FAIL_SIM_ERROR` / `TIMEOUT` / `SKIP_INCOMPATIBLE`。
- **导出字段**（`results/results.json` & `results/summary.csv`）：
  `results.json` 的 `environment` 显式记录完整编译参数（`cflags`/`ldflags`/`gcc`/`verilator`）、存储模型（256 KB 双口 SRAM、1 拍延迟、无 Cache）与统一计时起止规则；每条 `records` 包含 `core`、`core_config`、`core_commit`、`isa`、`opt`、`test`、`suite`、`status`、`exit_code`、`cycles`、`instret`、`cpi`、`ipc`、`code_size_bytes`、`freq_mhz`、`exec_time_us`、`stall_cycles`、`flush_events`、`bus_wait_cycles`、`i_reads`、`d_reads`、`d_writes`、可选 ROI 区间指标 `roi_*`、`log_file` 路径及 `run_mode` 标识。

---

## 4. 环境依赖与一键运行命令

### 4.1 依赖工具（已在 WSL2 Ubuntu 24.04 验证）

- `riscv64-unknown-elf-gcc` / `objcopy` / `objdump` / `size`（13.2.0，含 `libgcc.a`）
- `verilator`（5.020）+ `g++`（13.3.0）
- `make`、`python3`（3.12，仅使用标准库，零外部 pip 依赖）

### 4.2 常用命令（全部参数与 DSE 调参配方详见 [docs/USAGE.md](docs/USAGE.md)）

```bash
# 1. 批量报表（默认 SUITE=all 跑全量 72 题并导出 results/results.json 与 results/summary.csv）
make report                                   # 全量 72 题（rv32i 下 rv32um 自动 SKIP_INCOMPATIBLE）
make report SUITE=rv32ui                      # 仅跑官方 RV32I 指令准入测试（40 题）
make report SUITE=rv32um MARCH=rv32im         # 仅跑官方 RV32M 乘除指令测试（8 题）
make report SUITE=sanity,microbench,coremark  # 3 秒快速回归（冒烟 + 6 微基准 + CoreMark）
make report SUITE=embench                     # 仅跑 Embench-IoT 16 项纯整数基准
make report SUITE=coremark                    # 仅跑 CoreMark

# 2. 单核 / 三核运行任意单题（每核只编译一次 Verilator，换题免重编译）
make run     CORE=ibex BENCH=smoke
make compare BENCH=bsearch
make compare BENCH=embench/src/crc32 MAX_CYCLES=50000000

# 3. 仅跑单核报表（例如 B 线先单独验 Ibex）
make report CORES=ibex SUITE=embench

# 4. 切换指令集扩展与微架构 DSE 调参（自动隔离 build/sim_<core>_<tag> 缓存）
make compare BENCH=matmul MARCH=rv32im                    # 自动开启硬件 M 乘除扩展
make compare BENCH=smoke  MARCH=rv32ic                    # 自动开启 16 位 C 压缩指令
make compare BENCH=matmul MARCH=rv32imc                   # M + C 组合
make run CORE=ibex BENCH=bsearch CONFIG_TAG=rv32i_bp1 CORE_DEFINES="+define+IBEX_BRANCH_PRED=1"

# 5. 切换优化等级或导出 VCD 波形（输出到 results/<core>_<bench>.vcd）
make run CORE=ibex BENCH=smoke   OPT=-O0
make run CORE=ibex BENCH=bsearch VCD=1

# 6. 清理全部构建与结果文件
make clean
```

---

> **官方指令级功能验证（`riscv-tests`，commit `61d7d486`）**：
> - **`SUITE=rv32ui`（40 项，纯 `rv32i`）**：Ibex **40/40 PASS**，PicoRV32 **40/40 PASS**，VexRiscv **40/40 PASS**，`instret` **40/40 严格一致**（相对 PicoRV32 几何平均提速：Ibex **3.70×**，VexRiscv **3.53×**）。
> - **`SUITE=rv32um`（8 项，`rv32im`）**：Ibex **8/8 PASS**，PicoRV32 **8/8 PASS**，VexRiscv **8/8 PASS**，`instret` **8/8 严格一致**（相对 PicoRV32 几何平均提速：Ibex **3.95×**，VexRiscv **3.81×**；其中 `mulh*` 上 VexRiscv 达 **10.21×**；`rv32i` 下自动标记 `SKIP_INCOMPATIBLE`）。
> - 上游另外 3 项特殊测试（`fence` / `ma_data` / `fence_i`）的源码仍保留且可单独复现，三核实测差异详见 [bench/riscv-tests/VERSION.md](bench/riscv-tests/VERSION.md)（其中 `fence` 在 Ibex 与 VexRiscv 均 PASS，检出 PicoRV32 非零 `rd` 编码 `FAIL_EXIT`；`ma_data` 在 PicoRV32 与 VexRiscv 默认配置下均按预期 trap）。

## 5. 全量 24 项性能基准三核裸机实测对比结果（`rv32i -O2`，`@ 100 MHz`）

三颗核运行**完全相同的 `firmware.hex`**，全量 24 项基准（1 项冒烟 + 6 项微基准 + CoreMark + 16 项 Embench-IoT = **72 组**）全部 **PASS**，退休指令数与 ROI 指令数 **24/24 严格逐条一致**，`bus_wait` 均为 `0`：

| 测试项 (`test`) | 套件 (`suite`) | 代码体积 (B) | 退休指令 (`instret`) | PicoRV32 周期 / CPI | Ibex 周期 / CPI | VexRiscv 周期 / CPI | Ibex / Pico | Vex / Pico |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `smoke` | sanity | 1,220 | 1,345 | 7,136 / `5.306` | 2,206 / `1.640` | 2,445 / `1.818` | **3.23×** | **2.92×** |
| `matmul` | microbench | 845 | 56,769 | 277,260 / `4.884` | 77,845 / `1.371` | 88,620 / `1.561` | **3.56×** | **3.13×** |
| `crc32` | microbench | 781 | 11,513 | 54,481 / `4.732` | 15,112 / `1.313` | 16,697 / `1.450` | **3.61×** | **3.26×** |
| `fir` | microbench | 756 | 120,717 | 592,419 / `4.907` | 166,914 / `1.383` | 190,862 / `1.581` | **3.55×** | **3.10×** |
| `bsearch` | microbench | 748 | 47,316 | 242,291 / `5.121` | 66,821 / `1.412` | 89,728 / `1.896` | **3.63×** | **2.70×** |
| `qsort` | microbench | 822 | 13,196 | 73,307 / `5.555` | 21,119 / `1.600` | 23,744 / `1.799` | **3.47×** | **3.09×** |
| `mem_stream` | microbench | 700 | 14,397 | 73,959 / `5.137` | 21,576 / `1.499` | 25,011 / `1.737` | **3.43×** | **2.96×** |
| `coremark` | coremark | 12,208 | 767,356 | 3,959,515 / `5.160` | 1,124,017 / `1.465` | 1,305,342 / `1.701` | **3.52×** | **3.03×** |
| `embench/src/aha-mont64` | embench | 5,064 | 11,582,042 | 67,217,428 / `5.804` | 14,516,885 / `1.253` | 16,194,259 / `1.398` | **4.63×** | **4.15×** |
| `embench/src/crc32` | embench | 2,792 | 5,920,868 | 31,170,091 / `5.264` | 7,140,004 / `1.206` | 9,229,671 / `1.559` | **4.37×** | **3.38×** |
| `embench/src/edn` | embench | 6,224 | 68,619,470 | 349,622,871 / `5.095` | 102,369,718 / `1.492` | 119,898,356 / `1.747` | **3.42×** | **2.92×** |
| `embench/src/huffbench` | embench | 4,428 | 2,714,586 | 14,491,664 / `5.338` | 4,228,430 / `1.558` | 4,310,863 / `1.588` | **3.43×** | **3.36×** |
| `embench/src/matmult-int` | embench | 4,100 | 24,743,139 | 127,730,129 / `5.162` | 37,751,339 / `1.526` | 43,390,803 / `1.754` | **3.38×** | **2.94×** |
| `embench/src/md5sum` | embench | 2,912 | 3,125,673 | 15,693,748 / `5.021` | 4,258,329 / `1.362` | 4,323,605 / `1.383` | **3.69×** | **3.63×** |
| `embench/src/nettle-aes` | embench | 15,860 | 4,707,142 | 25,159,096 / `5.345` | 5,770,131 / `1.226` | 5,176,377 / `1.100` | **4.36×** | **4.86×** |
| `embench/src/nettle-sha256` | embench | 8,944 | 5,156,550 | 31,247,081 / `6.060` | 6,261,544 / `1.214` | 5,805,792 / `1.126` | **4.99×** | **5.38×** |
| `embench/src/nsichneu` | embench | 21,072 | 2,242,468 | 13,220,507 / `5.896` | 4,081,958 / `1.820` | 5,360,829 / `2.391` | **3.24×** | **2.47×** |
| `embench/src/picojpeg` | embench | 19,196 | 3,723,047 | 21,162,444 / `5.684` | 5,219,352 / `1.402` | 5,387,375 / `1.447` | **4.05×** | **3.93×** |
| `embench/src/qrduino` | embench | 15,695 | 4,916,496 | 24,731,314 / `5.030` | 6,892,083 / `1.402` | 7,687,737 / `1.564` | **3.59×** | **3.22×** |
| `embench/src/sglib-combined` | embench | 13,016 | 3,015,959 | 16,430,871 / `5.448` | 4,751,231 / `1.575` | 5,170,726 / `1.714` | **3.46×** | **3.18×** |
| `embench/src/slre` | embench | 5,744 | 2,616,133 | 13,582,284 / `5.192` | 3,947,877 / `1.509` | 4,185,120 / `1.600` | **3.44×** | **3.25×** |
| `embench/src/tarfind` | embench | 2,108 | 6,111,261 | 32,531,902 / `5.323` | 9,458,916 / `1.548` | 11,011,126 / `1.802` | **3.44×** | **2.95×** |
| `embench/src/ud` | embench | 3,068 | 6,426,642 | 31,968,898 / `4.974` | 9,144,737 / `1.423` | 10,308,927 / `1.604` | **3.50×** | **3.10×** |
| `embench/src/xgboost` | embench | 41,615 | 3,559,601 | 20,080,733 / `5.641` | 4,925,550 / `1.384` | 5,209,260 / `1.463` | **4.08×** | **3.85×** |
| **全量几何平均（24 题）** | `sanity` / `microbench` / `coremark` / `embench` | — | **24/24 严格一致** | — | — | `bus_wait = 0` | **3.69×** | **3.31×** |

> 分套件相对 PicoRV32 几何平均提速：
> - **Ibex**：`sanity 3.23×` / `microbench 3.54×` / `coremark 3.52×` / `embench 3.78×`（24 题总计 **3.69×**）
> - **VexRiscv**：`sanity 2.92×` / `microbench 3.03×` / `coremark 3.03×` / `embench 3.47×`（24 题总计 **3.31×**）

> **CoreMark & Embench-IoT 合规标注**：
> - `coremark` 采用 `ITERATIONS=1`、`MEM_METHOD=MEM_STATIC`、`PERFORMANCE_RUN=1` 短期回归模式，并通过底座 `0x1000_0008` 统计纯算法 ROI 区间（PicoRV32 `3,847,322` 拍 / Ibex `1,093,374` 拍 / VexRiscv `1,271,509` 拍，三核 ROI 指令数均为 `746,583`，Ibex **3.52×** / VexRiscv **3.03×**）；仅用于快速功能回归与同条件跨核微架构对比，不作为 EEMBC 官方 ≥10 秒认证分数。
> - `embench` 接入 Embench-IoT 2.0（commit `09c2ed8c`）全部 16 项纯整数基准（上游源码零改动，`GLOBAL_SCALE_FACTOR=1`、`WARMUP_HEAT=0`，全部命中 `0x1000_0008` ROI 计时，Ibex 几何平均 **3.78×** / VexRiscv **3.47×**）。

### 初步微架构观察（可直接支撑后续调参对比与毕设分析）
- **移位器瓶颈（`nettle-sha256`、`aha-mont64`）**：SHA-256 与 64 位模乘含大量多位循环移位，PicoRV32 默认关闭桶形移位器（`BARREL_SHIFTER=0`）导致 CPI 飙升至 `6.060` / `5.804`，而 Ibex 与 VexRiscv 均配单拍桶形移位器，CPI 压至 `1.126 ~ 1.398`；
- **5 级 vs 2 级流水线的结构性分化（同关闭分支预测）**：
  - 在**分支稀疏、直线计算/访存密集**的密码学核上，VexRiscv 凭借 5 级流水线 + 完整前递全面反超 Ibex：`nettle-aes` CPI **`1.100`**（`4.86×` vs Ibex `4.36×`，`stall` 从 `94.0 万` 降至 `10.2 万`），`nettle-sha256` CPI **`1.126`**（`5.38×` vs Ibex `4.99×`，`stall` 从 `94.7 万` 降至 `17.5 万`）；
  - 在**分支密集**负载上，两者冲刷次数几乎一致（如 CoreMark ROI 均为 `151,322` 次），但 5 级流水线每次跳转冲刷比 2 级多浪费约 2 拍，使默认关闭分支预测的 VexRiscv 在 `coremark`（`3.03×` vs `3.52×`）、`bsearch`（`2.70×` vs `3.63×`）、`nsichneu`（`2.47×` vs `3.24×`）上低于 Ibex；这正是后续在 VexRiscv 上打开静态/动态分支预测器与早期分支判断的核心实验动机；
- **软件乘法瓶颈（`edn`、`matmult-int`、`matmul`、`fir`）**：纯 `RV32I` 下依赖 `libgcc` 软件乘 `__mulsi3`（`matmult-int` 上 VexRiscv `stall` 仅 `4,762` 拍却有 `621 万` 次软件乘循环分支冲刷），后续开启 `RV32M` 硬件乘法器可同时消除指令膨胀与分支冲刷，形成极显著的“性能—面积”权衡对比。
