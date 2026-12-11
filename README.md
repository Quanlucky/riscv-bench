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
│   └── picorv32/                # YosysHQ PicoRV32 (ISC)
│       ├── rtl/picorv32.v
│       ├── picorv32_wrapper.sv  # core_axi_top 插槽封装
│       ├── core.yaml
│       ├── filelist.f
│       └── VERSION.md
├── platform/                    # 多核共用统一评测底座（切换核时一字不改）
│   ├── rtl/
│   │   ├── axi_ram_mmio.sv      # 256 KB 双端口 AXI4-Lite SRAM + 串口/退出码 MMIO + 越界报错
│   │   └── soc_top.sv           # 统一 SoC 顶层：core_axi_top <-> axi_ram_mmio
│   └── sim/
│       └── tb_top.cpp           # 通用 Verilator C++ 驱动（+HEX= 动态加载，输出 [METRIC]）
├── bench/                       # 统一裸机测试与自编微基准套件（所有核运行同一份 ELF/HEX）
│   ├── common/                  # 公共启动汇编 start.S（0x00/0x80 双入口）、linker.ld、mmio.h、memops.c、bin2hex.py
│   ├── smoke/                   # 平台冒烟自检（.bss 清零 / 求和 / 插入排序 / 字节半字访存）
│   ├── matmul/                  # 微测试 1：8x8 整数矩阵乘法（嵌套循环 MAC + 跨步访存）
│   ├── crc32/                   # 微测试 2：IEEE 802.3 CRC32（按位分支版 + 半字节查表版双校验）
│   ├── fir/                     # 微测试 3：16 阶定点 FIR 滤波（DSP 滑动窗口 + 乘加）
│   ├── bsearch/                 # 微测试 4：512 次二分查找（纯 xorshift32，分支冲刷 flush 专项）
│   ├── qsort/                   # 微测试 5：128 元素递归快速排序（函数调用栈帧 + 访存分支综合）
│   ├── mem_stream/              # 微测试 6：1024 步指针追逐 + 搬运累加（Load-Use 停顿与双总线专项）
│   └── coremark/                # 综合基准：EEMBC CoreMark（官方核心零改动 + MEM_STATIC + ROI 计时，短期迭代回归）
├── scripts/
│   └── run_bench.py             # 自动跑分矩阵脚本，导出 results/results.json 与 results/summary.csv
├── results/                     # 自动生成的日志、JSON/CSV 报表与按需 VCD 波形（.gitignore 已排除）
├── Makefile                     # 一键编译、单核评测、双核对比与全量报表入口
└── .gitignore
```

---

## 2. 已接入处理器核与锁定版本

| 处理器核 (`CORE`) | 上游仓库 | 锁定 Commit | 许可证 | 微架构类型 | 当前默认配置 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `ibex` | `https://github.com/lowRISC/ibex` | `743aa1ac58a274d569e91814fc1b53e54ff804dd` | Apache-2.0 | 哈佛双总线、2 级有序流水线 | `RV32I`（无 Cache、无乘除、无分支预测） |
| `picorv32` | `https://github.com/YosysHQ/picorv32` | `ef203c2b0a3fb793280f5114941416c425c5b461` | ISC | 单总线、多周期状态机 | `RV32I`（无乘除、无桶形移位器） |

> 完整元数据、支持指令集及可调设计空间参数均声明在各核目录下的 `core.yaml`。

---

## 3. 统一评测底座规范（对接 B 线自动 CI）

### 3.1 总线与内存映射

所有核统一挂接在 `platform/rtl/axi_ram_mmio.sv` 提供的双口 AXI4-Lite 底座（1 拍固定访问延迟、无 Cache）：

- **`S_AXI_I`**：只读指令口（供哈佛双总线核如 Ibex / 后续 VexRiscv 连续流水取指；单总线核如 PicoRV32 拉 0 闲置）。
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

### 4.2 常用命令

```bash
# 1. 一键运行双核全量 7 项基准并生成 results/results.json 与 results/summary.csv
make report

# 2. 单核运行任意基准（每核只编译一次 Verilator，换题免重编译）
make run CORE=ibex     BENCH=smoke
make run CORE=ibex     BENCH=bsearch
make run CORE=picorv32 BENCH=matmul

# 3. 仅跑单核全量基准（例如 B 线先单独验 Ibex）
python3 scripts/run_bench.py --cores ibex

# 4. 切换指令集扩展（自动联动双核硬件参数，按 build/sim_<core>_<tag> 隔离缓存）
make report MARCH=rv32im                                  # 自动开启硬件 M 乘除扩展
make compare BENCH=smoke  MARCH=rv32ic                    # 自动开启 16 位 C 压缩指令
make compare BENCH=matmul MARCH=rv32imc                   # M + C 组合
make report CORES=ibex CONFIG_TAG=rv32i_bp1 CORE_DEFINES="+define+IBEX_BRANCH_PRED=1"

# 5. 切换优化等级或导出 VCD 波形（输出到 results/<core>_<bench>.vcd）
make run CORE=ibex BENCH=bsearch OPT=-O0
make run CORE=ibex BENCH=bsearch VCD=1

# 6. 清理全部构建与结果文件
make clean
```

---

## 5. 全量 8 项裸机实测对比结果（`rv32i -O2`，`@ 100 MHz`）

两颗核运行**完全相同的 `firmware.hex`**，8 项基准（1 项冒烟 + 6 项自编微基准 + CoreMark）全部 **PASS**，退休指令数与写访存次数 100% 严格一致，`bus_wait` 均为 `0`：

| 测试项 (`test`) | 类别 | 代码体积 (B) | 退休指令 (`instret`) | PicoRV32 周期 / CPI | Ibex 周期 / CPI | Ibex 瓶颈 (`stall` / `flush`) | Ibex 相对提速 |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `smoke` | sanity | 1220 | 1,345 | 7,136 / `5.306` | 2,206 / `1.640` | 578 / 283 | **3.23×** |
| `matmul` | microbench | 845 | 56,769 | 277,260 / `4.884` | 77,845 / `1.371` | 10,673 / 10,403 | **3.56×** |
| `crc32` | microbench | 781 | 11,513 | 54,481 / `4.732` | 15,112 / `1.313` | 2,167 / 1,432 | **3.61×** |
| `fir` | microbench | 756 | 120,717 | 592,419 / `4.907` | 166,914 / `1.383` | 23,178 / 23,019 | **3.55×** |
| `bsearch` | microbench | 748 | 47,316 | 242,291 / `5.121` | 66,821 / `1.412` | 11,303 / 8,202 | **3.63×** |
| `qsort` | microbench | 822 | 13,196 | 73,307 / `5.555` | 21,119 / `1.600` | 5,670 / 2,253 | **3.47×** |
| `mem_stream` | microbench | 700 | 14,397 | 73,959 / `5.137` | 21,576 / `1.499` | 4,773 / 2,406 | **3.43×** |
| `coremark` | coremark | 12208 | 767,356 | 3,959,515 / `5.160` | 1,124,017 / `1.465` | 201,787 / 154,874 | **3.52×** |
| **几何平均** | — | — | **8/8 严格一致** | — | — | `bus_wait = 0` | **3.50×** |

> **CoreMark 合规标注**：当前 RTL 仿真中 `coremark` 采用 `ITERATIONS=1`、`MEM_METHOD=MEM_STATIC`、`PERFORMANCE_RUN=1` 短期回归模式，并通过底座 `0x1000_0008` 统计纯算法 ROI 区间（Ibex `1,093,374` 拍 / PicoRV32 `3,847,322` 拍，双核 ROI 指令数均为 `746,583`，提速 **3.52×**）。该短期迭代模式仅用于快速功能回归与同条件跨核微架构对比，**不作为 EEMBC 官方 ≥10 秒运行规则下的正式认证发布分数**。

### 初步微架构观察（可直接支撑后续分析与调参）
- **`crc32`** 呈现最低 Ibex CPI（`1.313`），以纯 ALU 移位与异或运算为主，访存密度低；
- **`qsort`** 与 **`mem_stream`** 呈现最高 CPI（Ibex `1.600` / `1.499`），分别由递归栈帧密集读写与指针追逐 Load-Use 相关停顿主导（`stall` 占总周期约 22%~27%）；
- **`matmul`**、**`fir`** 在纯 `RV32I` 下依赖软件乘 `__mulsi3` 产生大量循环与分支冲刷（`flush` 占退休指令近 18%~19%），后续打开 `RV32M` 硬件乘法器可形成显著的“性能—面积”权衡对比；
- **`bsearch`** 纯靠二分跳转触发 8,202 次冲刷，是后续验证 Ibex `BranchPredictor=1` 开关收益的理想测试项。
