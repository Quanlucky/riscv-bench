# riscv-bench 平台完整使用手册与命令速查

本文档面向日常开发、毕设实验采集与 B 线自动评测 CI，汇总本平台所有 `Makefile` 目标、参数、测试集组合、跨核对比、指令集切换、微架构调参（DSE）及报表解读方法。

> 所有命令均在 **WSL2（Ubuntu 24.04）** 下进入项目根目录 `cd ~/riscv-bench` 后执行。

---

## 1. 高频场景一键速查（“我想干嘛 → 敲什么命令”）

| 我想做什么 | 直接复制这条命令 | 说明 |
| :--- | :--- | :--- |
| **全量跑 72 题并出总表 + JSON/CSV** | `make report` | 默认 `SUITE=all`，跑全量 6 大套件（`rv32i` 下 `rv32um` 自动 `SKIP_INCOMPATIBLE`），导出 `results/results.json` 和 `results/summary.csv` |
| **跑官方 RV32I 指令准入测试（40 题）** | `make report SUITE=rv32ui` | 三核逐条验证 40 项标准 RV32I 指令边界（需 `rv32i` 及以上） |
| **跑官方 RV32M 乘除指令测试（8 题）** | `make report SUITE=rv32um MARCH=rv32im` | 自动开启硬件乘除扩展并验证 `mul`/`div`/`rem` 等 8 项指令 |
| **3 秒快速回归（冒烟 + 微基准 + CoreMark）** | `make report SUITE=sanity,microbench,coremark` | 跳过耗时较长的 Embench，改完代码后秒级验证 |
| **只跑 Embench-IoT 16 题出总表** | `make report SUITE=embench` | 自动放宽周期上限至 5 亿，无需手写 `MAX_CYCLES` |
| **只跑 CoreMark 1 题出报表** | `make report SUITE=coremark` | 同时输出全程周期与 `0x1000_0008` 纯 ROI 核心区周期 |
| **多核同台 PK 某一道题** | `make compare BENCH=bsearch` | 依次在 `ibex`、`picorv32`、`vexriscv` 上跑同一份 `firmware.hex` 并排对比 |
| **多核 PK 某一道 Embench 题** | `make compare BENCH=embench/src/crc32 MAX_CYCLES=50000000` | 单题 `compare` 默认上限 500 万，跑 Embench 需按需放宽 `MAX_CYCLES` |
| **单核跑某一道题** | `make run CORE=ibex BENCH=smoke` | 仅跑指定一颗核，实时打印串口与详细摘要 |
| **只跑单核的全量/单套件报表** | `make report CORES=ibex SUITE=embench` | 适合 B 线先单独验收某颗核，或做单核 DSE 扫描 |
| **开启硬件乘除扩展 `rv32im` 对比** | `make compare BENCH=matmul MARCH=rv32im` | 自动联动开启 Ibex/PicoRV32/VexRiscv 硬件乘法器，并隔离构建缓存 |
| **开启 16 位压缩指令 `rv32ic` 对比** | `make compare BENCH=smoke MARCH=rv32ic` | 自动联动开启三核 `C` 扩展，对比代码体积缩减 |
| **同时开 `M + C` 扩展跑全量** | `make report MARCH=rv32imc` | 编译和硬件同步切到 `rv32imc` |
| **切 GCC 编译优化等级（`-O0`/`-O3`/`-Os`）** | `make compare BENCH=smoke OPT=-O0` | 不同优化等级自动隔离到 `build/bench/...` |
| **单核微架构 DSE 调参（如开分支预测）** | `make report CORES=ibex SUITE=sanity,microbench,coremark CONFIG_TAG=rv32i_bp1 CORE_DEFINES="+define+IBEX_BRANCH_PRED=1"` | 必须同步设置 `CONFIG_TAG` 区分仿真器缓存与报表名 |
| **导出 VCD 波形并用 GTKWave 查看** | `make run CORE=ibex BENCH=bsearch VCD=1` | 生成 `results/ibex_bsearch.vcd`，随后运行 `gtkwave results/ibex_bsearch.vcd` |
| **不覆盖默认 `results/`，导出到独立实验目录** | `python3 scripts/run_bench.py --suite embench --isa rv32im --out-dir results/exp_rv32im` | 做多组对比实验时避免后一组把前一组 JSON/CSV 覆盖掉 |
| **清理全部构建产物与仿真结果** | `make clean` | 删除 `build/` 及 `results/*.log/.vcd/.json/.csv`（源码毫发无损） |

---

## 2. `Makefile` 全部目标详解

| 目标 | 命令示例 | 实际做的事情 |
| :--- | :--- | :--- |
| **`build-core`** | `make build-core CORE=ibex MARCH=rv32i` | 用 Verilator 编译待测核仿真器到 `build/sim_<CORE>_<CONFIG_TAG>/Vsoc_top`。每核/配置只编一次，换测试题免重编；若宏参数变化会自动通过 `.build_flags` 触发重编。 |
| **`build-bench`** | `make build-bench BENCH=smoke MARCH=rv32i OPT=-O2` | 编译公共库 `build/common/<MARCH>_<OPT>/libmem.a` 和裸机基准 `build/bench/<BENCH_ID>_<MARCH>_<OPT>/firmware.{elf,bin,hex,dis}` 与 `size.txt`。所有核共享同一份 `firmware.hex`。 |
| **`run`** | `make run CORE=ibex BENCH=smoke` | 自动先执行 `build-core` + `build-bench`，再启动 `Vsoc_top` 跑仿真并把日志存到 `results/<CORE>_<BENCH_ID>.log`。 |
| **`compare`** | `make compare BENCH=matmul` | 遍历 `CORES` 列表依次执行 `run`，最后把各核的 `[METRIC]` 行并排打印到一起方便直接对照。 |
| **`report`** | `make report [SUITE=...]` | 调用 `scripts/run_bench.py` 批量执行 `(CORES × 选中测试集)` 矩阵，打印 3 张对齐报表并导出 `results/results.json` 和 `results/summary.csv`。 |
| **`clean`** | `make clean` | 清空 `build/` 目录和 `results/` 下的日志、波形与 JSON/CSV 报表。 |

---

## 3. `Makefile` 全部参数说明

| 参数 | 默认值 | 可选/格式 | 作用说明 |
| :--- | :---: | :--- | :--- |
| **`CORE`** | `ibex` | `ibex` / `picorv32` / `vexriscv` | 单核模式（`build-core` / `run`）指定待测处理器核 |
| **`CORES`** | `ibex picorv32 vexriscv` | 空格分隔的核名列表 | 多核模式（`compare` / `report`）指定参与评测的核，如 `CORES=ibex` 或 `CORES="ibex picorv32 vexriscv"` |
| **`BENCH`** | `smoke` | 见第 4 节全部 72 题路径 | 单题模式（`build-bench` / `run` / `compare`）指定测试程序，如 `matmul`、`coremark`、`embench/src/crc32` |
| **`SUITE`** | `all` | `all` 或 `sanity`、`microbench`、`coremark`、`embench`、`rv32ui`、`rv32um`（支持逗号拼选） | 批量报表模式（`report`）按测试集名称选跑范围，如 `SUITE=rv32ui`、`SUITE=embench`、`SUITE=sanity,microbench,coremark` |
| **`MARCH`** | `rv32i` | `rv32i` / `rv32im` / `rv32ic` / `rv32imc` | RISC-V `-march` 指令集；Makefile 会自动解析单字母扩展 `m`/`c` 联动向 Verilator 注入 `+define+CORE_ISA_M` / `+define+CORE_ISA_C` |
| **`MABI`** | `ilp32` | `ilp32` | GCC ABI，32 位纯整数核固定使用 `ilp32` |
| **`OPT`** | `-O2` | `-O0` / `-O1` / `-O2` / `-O3` / `-Os` | GCC 优化等级；不同优化等级会自动隔离编译目录 |
| **`FREQ_MHZ`** | `100` | 任意正浮点数（如 `50`、`100`、`200`） | 换算执行时间 `Exec(us) = Cycles / FREQ_MHZ` 所假设的时钟频率（单位 MHz） |
| **`MAX_CYCLES`** | 单题 `5000000`；`report` 按套件自动 | 正整数 | 仿真超时保护上限（超过即中止并标记 `TIMEOUT`）。`make report` 不传时按套件自动给值（`embench` 5 亿、`coremark` 2000 万、`rv32ui`/`rv32um` 100 万、其余 500 万）；显式传入时按传入值覆盖 |
| **`VCD`** | `0` | `0` / `1` | 设为 `1` 时导出波形文件 `results/<CORE>_<BENCH_ID>.vcd`（仅建议用于短周期题，勿对上亿周期的 Embench 开 VCD） |
| **`CONFIG_TAG`** | `$(MARCH)` | 自定义短标签（如 `rv32i_bp1`） | 仿真器缓存目录名后缀 `build/sim_<CORE>_<CONFIG_TAG>`，同时写入 `results.json` 的 `core_config` 字段；**使用 `CORE_DEFINES` 调参时强烈建议同步指定** |
| **`CORE_DEFINES`** | 空 | Verilator `+define+...` 宏字符串 | 向处理器核 `wrapper` 透传自定义微架构宏开关，用于 DSE 参数扫描（详见第 5.4 节） |
| **`COREMARK_ITERS`** | `1` | 正整数（需配合环境变量或 `bench.mk`） | 控制 CoreMark 迭代次数（`make run BENCH=coremark COREMARK_ITERS=2`） |
| **`EMBENCH_GSF`** | `1` | 正整数 | 控制 Embench-IoT 全局缩放因子 `GLOBAL_SCALE_FACTOR`（默认 `1` 为官方标准迭代倍数） |
| **`CROSS`** | `riscv64-unknown-elf-` | 工具链前缀 | RISC-V 交叉编译工具链前缀 |

---

## 4. 全部 6 大测试集（`SUITE`）与 72 项基准清单

平台按**测试集原名**组织为 6 个 `SUITE`，在 [scripts/run_bench.py](../scripts/run_bench.py) 的 `SUITES` 字典中统一登记：

| `SUITE` 名称 | 默认周期上限 | 题数 | 包含的 `BENCH` 名称 | 定位与典型瓶颈 |
| :--- | :---: | :---: | :--- | :--- |
| **`sanity`** | `5,000,000` | 1 | `smoke` | 平台冒烟自检（`.bss` 清零、求和、插排、字节/半字访存、串口与退出码） |
| **`microbench`** | `5,000,000` | 6 | `matmul`、`crc32`、`fir`、`bsearch`、`qsort`、`mem_stream` | 单瓶颈微基准探针：乘法循环（`matmul`/`fir`）、位运算（`crc32`）、分支冲刷（`bsearch`）、递归栈帧（`qsort`）、Load-Use 与双总线（`mem_stream`） |
| **`coremark`** | `20,000,000` | 1 | `coremark` | EEMBC CoreMark 综合整数基准（静态内存、核心算法零改动、启用 `0x1000_0008` ROI 计时） |
| **`embench`** | `500,000,000` | 16 | `embench/src/aha-mont64`、`crc32`、`edn`、`huffbench`、`matmult-int`、`md5sum`、`nettle-aes`、`nettle-sha256`、`nsichneu`、`picojpeg`、`qrduino`、`sglib-combined`、`slre`、`tarfind`、`ud`、`xgboost` | Embench-IoT 2.0 全部 16 项纯整数基准（官方源码零改动、全部启用 `0x1000_0008` ROI 计时；不含 3 项浮点题 `wikisort`/`depthconv`/`statemate`） |
| **`rv32ui`** | `1,000,000` | 40 | `riscv-tests/rv32ui/add`、`addi`、`and`、`...`、`xori`（详见 `bench/riscv-tests/VERSION.md`） | RISC-V 官方 RV32I 单指令边界验证（源码零改动；另保留 `fence`/`ma_data`/`fence_i` 供单题复现） |
| **`rv32um`** | `1,000,000` | 8 | `riscv-tests/rv32um/div`、`divu`、`mul`、`mulh`、`mulhsu`、`mulhu`、`rem`、`remu` | RISC-V 官方 RV32M 乘除指令验证（需 `M` 扩展；无 `M` 时自动记为 `SKIP_INCOMPATIBLE`） |

**`SUITE` 点选示例**：
```bash
make report                                   # 等价于 SUITE=all（跑全部 72 题；rv32i 下 rv32um 自动跳过）
make report SUITE=rv32ui                      # 只跑 RV32I 指令测试 40 题
make report SUITE=rv32um MARCH=rv32im         # 只跑 RV32M 乘除测试 8 题
make report SUITE=sanity                      # 只跑冒烟 1 题
make report SUITE=microbench                  # 只跑 6 个自研微基准
make report SUITE=coremark                    # 只跑 CoreMark
make report SUITE=embench                     # 只跑 Embench-IoT 16 题
make report SUITE=sanity,microbench,coremark  # 逗号组合任意多个测试集（8 题，约 3 秒）
make report SUITE=coremark,embench            # 仅跑国际标准性能套件（17 题）
```

---

## 5. 常见评测与毕设对比实验配方

### 5.1 跨核横向对比（Ibex vs PicoRV32 vs VexRiscv）
```bash
# 单题快速 PK（三核共享同一份 firmware.hex）
make compare BENCH=bsearch
make compare BENCH=coremark
make compare BENCH=embench/src/nettle-sha256 MAX_CYCLES=50000000

# 全套 72 题三核对比总表 + JSON/CSV
make report
```

### 5.2 指令集扩展对比（`rv32i` vs `rv32im` vs `rv32ic` vs `rv32imc`）
切换 `MARCH` 时，Makefile 会自动做两件事：① 切换 GCC 的 `-march=` 和 `libgcc.a`；② 自动注入 `+define+CORE_ISA_M` / `+define+CORE_ISA_C` 开启三核对应硬件模块，并将仿真器缓存隔离在 `build/sim_<CORE>_<MARCH>`：

```bash
# 对比硬件乘法器收益（重点看 matmul / fir / coremark / embench 的 edn 与 matmult-int）
make compare BENCH=matmul MARCH=rv32i
make compare BENCH=matmul MARCH=rv32im

# 对比 16 位压缩指令的代码体积缩减与 CPI 变化
make compare BENCH=coremark MARCH=rv32ic
make compare BENCH=coremark MARCH=rv32imc

# 跑一份完整的 rv32im 报表并独立保存，不覆盖默认 rv32i 结果
python3 scripts/run_bench.py --suite all --isa rv32im --out-dir results/rv32im
```

### 5.3 编译器优化等级对比（`-O0` / `-O2` / `-O3` / `-Os`）
```bash
make compare BENCH=smoke OPT=-O0
make compare BENCH=smoke OPT=-O2
make compare BENCH=smoke OPT=-O3
make compare BENCH=smoke OPT=-Os

# 批量跑 -Os 代码体积优化模式并独立保存
python3 scripts/run_bench.py --suite sanity,microbench,coremark --opt=-Os --out-dir results/rv32i_Os
```

### 5.4 微架构参数调优 / 设计空间探索（DSE）
利用 `CORE_DEFINES` 直接覆盖处理器核 `wrapper` 中的参数宏（**全程零修改上游核 RTL**）。

**Ibex 可扫微架构宏**（定义于 [cores/ibex/ibex_wrapper.sv](../cores/ibex/ibex_wrapper.sv)）：

| 宏名 | 默认值 | 可选取值 | 硬件含义 |
| :--- | :---: | :--- | :--- |
| `IBEX_RV32M` | 随 `MARCH` 自动 | `ibex_pkg::RV32MNone` / `RV32MSlow` / `RV32MFast` / `RV32MSingleCycle` | 乘除法器实现档位（需配合 `MARCH=rv32im` 使用） |
| `IBEX_WRITEBACK_STAGE` | `1'b0` | `1'b0` / `1'b1` | 0 = 2 级流水线；1 = 开启第 3 级写回（WB）级 |
| `IBEX_BRANCH_PRED` | `1'b0` | `1'b0` / `1'b1` | 0 = 关闭；1 = 开启静态分支预测器 |
| `IBEX_BRANCH_TARGET` | `1'b0` | `1'b0` / `1'b1` | 0 = 关闭；1 = 开启独立分支目标 ALU（减少跳转惩罚） |

**PicoRV32 可扫微架构宏**（定义于 [cores/picorv32/picorv32_wrapper.sv](../cores/picorv32/picorv32_wrapper.sv)）：

| 宏名 | 默认值 | 可选取值 | 硬件含义 |
| :--- | :---: | :--- | :--- |
| `PICORV32_BARREL_SHIFTER` | `1'b0` | `1'b0` / `1'b1` | 0 = 逐拍移位；1 = 单拍桶形移位器（打 `nettle-sha256` / `aha-mont64` 收益极大） |
| `PICORV32_ENABLE_MUL` | 随 `MARCH` 自动 | `1'b0` / `1'b1` | 迭代乘法器（配合 `MARCH=rv32im`） |
| `PICORV32_ENABLE_FAST_MUL` | `1'b0` | `1'b0` / `1'b1` | 单周期快速乘法器（配合 `MARCH=rv32im`） |
| `PICORV32_ENABLE_DIV` | 随 `MARCH` 自动 | `1'b0` / `1'b1` | 硬件除法器（配合 `MARCH=rv32im`） |
| `PICORV32_COMPRESSED_ISA` | 随 `MARCH` 自动 | `1'b0` / `1'b1` | 16 位 C 扩展指令（配合 `MARCH=rv32ic`/`rv32imc`） |
| `PICORV32_ENABLE_REGS_DUALPORT` | `1'b1` | `1'b0` / `1'b1` | 双端口 / 单端口寄存器堆面积与周期权衡 |

**VexRiscv 变体切换宏**（定义于 [cores/vexriscv/vexriscv_wrapper.sv](../cores/vexriscv/vexriscv_wrapper.sv)，新变体生成命令见 [cores/vexriscv/VERSION.md](../cores/vexriscv/VERSION.md)）：

| 宏名 | 默认值 | 可选取值 | 硬件含义 |
| :--- | :---: | :--- | :--- |
| `VEXRISCV_MOD` | 随 `MARCH` 自动 | `VexRiscv_rv32i` / `VexRiscv_rv32im` / `VexRiscv_rv32ic` / `VexRiscv_rv32imc` 或任意用 `GenRiscvBench.scala` 新生成的模块名 | 选择 `cores/vexriscv/rtl/<模块名>.v`（24 端口完全一致，可直接切换前递、移位器、分支预测、早期分支、快速乘法等设计空间变体） |

**DSE 实战命令示例**（注意：**一定要配不同的 `CONFIG_TAG` 和 `--out-dir`**）：
```bash
# 示例 1：Ibex 开启静态分支预测（看 bsearch / coremark 的 flush 下降）
make run CORE=ibex BENCH=bsearch CONFIG_TAG=rv32i_bp1 CORE_DEFINES="+define+IBEX_BRANCH_PRED=1"

# 示例 2：Ibex 开启 3 级流水线（WritebackStage=1）+ 分支目标 ALU 跑全套微基准
python3 scripts/run_bench.py \
    --cores ibex --suite sanity,microbench,coremark \
    --isa rv32i --config-tag rv32i_wb1_bt1 \
    --core-defines "+define+IBEX_WRITEBACK_STAGE=1 +define+IBEX_BRANCH_TARGET=1" \
    --out-dir results/dse_ibex_wb1_bt1

# 示例 3：Ibex 对比 3 档硬件乘法器（RV32MSlow vs RV32MFast vs RV32MSingleCycle）
make run CORE=ibex BENCH=matmul MARCH=rv32im CONFIG_TAG=rv32im_slow   CORE_DEFINES="+define+IBEX_RV32M=ibex_pkg::RV32MSlow"
make run CORE=ibex BENCH=matmul MARCH=rv32im CONFIG_TAG=rv32im_fast   CORE_DEFINES="+define+IBEX_RV32M=ibex_pkg::RV32MFast"
make run CORE=ibex BENCH=matmul MARCH=rv32im CONFIG_TAG=rv32im_single CORE_DEFINES="+define+IBEX_RV32M=ibex_pkg::RV32MSingleCycle"

# 示例 4：PicoRV32 开启桶形移位器打 nettle-sha256（验证 CPI 从 6.06 大幅回落）
make run CORE=picorv32 BENCH=embench/src/nettle-sha256 MAX_CYCLES=50000000 \
    CONFIG_TAG=rv32i_bs1 CORE_DEFINES="+define+PICORV32_BARREL_SHIFTER=1"

# 示例 5：VexRiscv 切换用 GenRiscvBench.scala 生成的自定义变体（如开动态分支预测）
make run CORE=vexriscv BENCH=bsearch CONFIG_TAG=rv32i_dyn CORE_DEFINES="+define+VEXRISCV_MOD=VexRiscv_rv32i_dyn"
```

### 5.5 波形导出与调试（VCD + GTKWave）
```bash
# 导出单题波形到 results/ibex_smoke.vcd
make run CORE=ibex BENCH=smoke VCD=1

# 在 WSL2（带 WSLg 图形界面）中打开波形查看流水线停顿、AXI 握手与冲刷脉冲
gtkwave results/ibex_smoke.vcd
```
> 提示：反汇编清单同步生成在 `build/bench/<BENCH_ID>_<MARCH>_<OPT>/firmware.dis`，可与波形中的 `PC` 地址一一对照。

---

## 6. `scripts/run_bench.py` 全量 CLI 参数说明

`make report` 底层调用 [scripts/run_bench.py](../scripts/run_bench.py)。需要更细粒度控制（如指定任意自定义 `--benches` 子集或独立输出目录 `--out-dir`）时，可直接调用 Python 脚本：

| CLI 参数 | 默认值 | 说明 |
| :--- | :---: | :--- |
| `--cores` | `ibex,picorv32,vexriscv` | 逗号或空格分隔的待测核列表（自动读取 `cores/<core>/core.yaml` 检查 ISA 兼容性） |
| `--baseline-core` | 自动（优先 `picorv32`） | 表 2 同台对比的提速比基准核；未指定时优先选 `picorv32`，否则取第一个有 `PASS` 的核 |
| `--suite` | `all` | 按测试集名选跑：`all` 或逗号分隔的 `sanity`、`microbench`、`coremark`、`embench`、`rv32ui`、`rv32um` |
| `--benches` | 空 | 显式指定任意逗号分隔的测试名列表（**传入时优先级高于 `--suite`**），如 `--benches smoke,matmul,embench/src/crc32` |
| `--isa` | `rv32i` | RISC-V `-march` 指令集；若某核 `core.yaml` 不支持该 ISA，会自动标记 `SKIP_INCOMPATIBLE` |
| `--opt` | `-O2` | GCC 优化等级 |
| `--config-tag` | 同 `--isa` | 仿真器缓存与 `core_config` 标签 |
| `--core-defines` | 空 | 透传给 Verilator 的 `+define+...` 微架构参数宏 |
| `--freq-mhz` | `100.0` | 执行时间换算主频（MHz） |
| `--max-cycles` | `0` | 周期超时上限；`0` 表示按套件自动取值（`embench` 5 亿、`coremark` 2000 万、`rv32ui`/`rv32um` 100 万、其余 500 万）；`>0` 则强制覆盖全部题 |
| `--vcd` | 关闭 | 开关参数，加上后为本次每组运行导出 VCD 波形 |
| `--out-dir` | `results` | 输出目录（存放 `results.json`、`summary.csv` 与各组 `.log`） |

**直接调用示例**：
```bash
# 只把两道乘法重点题单独出表并存到独立目录
python3 scripts/run_bench.py \
    --cores ibex,picorv32,vexriscv \
    --benches matmul,embench/src/edn,embench/src/matmult-int \
    --isa rv32im \
    --out-dir results/mul_focus_rv32im
```

---

## 7. 报表、指标与状态码解读

### 7.1 `make report` 打印的三张表分别看什么
1. **表 1 `RISCV-BENCH REPORT`（全流程原始成绩单）**
   - 统计**从上电复位第 1 拍到程序写 `0x1000_0000` 退出**的完整指标（含初始化、主算法、校验与串口输出）。
   - 列含义：`Cycles`（总周期）、`Instret`（退休指令数）、`CPI`（每条指令平均周期数）、`CodeB`（`.text` 代码字节数）、`Exec(us)`（等效执行微秒）、`Stall`（流水线/总线停顿拍数）、`Flush`（分支跳转冲刷事件数）、`BusW`（AXI 外部等待拍数，本底座固定 1 拍响应故为 `0`）。
2. **表 2 `... Head-to-Head (base=...)`（通用多核同台 PK 榜）**
   - 当至少有 2 颗核跑出 `PASS` 时自动输出（支持 2 核、3 核及任意 N 核）。
   - `Instret(Eq?)` 显示 `(OK)` 表示全部 `PASS` 核的退休指令数逐条一致，保证对比绝对公平；列明各核 `Cyc`、`CPI` 及相对基准核的提速比，末尾给出每颗非基准核的总几何平均提速比与各套件分项几何平均提速比。
3. **表 3 `ROI Window Summary (0x1000_0008 Triggered)`（纯核心算法掐表榜）**
   - 仅列出触发过硬件秒表寄存器 `0x1000_0008`（`sim_timer_start()` / `sim_timer_stop()`）的测试项（目前为 `coremark` 和全部 16 项 `embench`）。
   - 精确剔除了开机启动、输入准备和结果校验等外围开销，只保留核心 `benchmark()` 段的纯净周期、指令数、CPI、停顿与冲刷。

### 7.2 统一 6 态 `status` 枚举（对齐 B 线 CI）

| 状态值 | 含义 | 常见排查方向 |
| :--- | :--- | :--- |
| `PASS` | 编译通过、无硬件异常、算法自检返回 `exit_code=0` | 正常通过 |
| `FAIL_WRONG_RESULT` | 仿真正常退出但程序返回非零退出码 | 算法结果校验失败、或触发 `abort()`/`assert()` |
| `FAIL_COMPILE` | 核仿真器编译或裸机基准编译失败 | 检查头文件/库函数缺失、语法错误或 SRAM 溢出 |
| `FAIL_SIM_ERROR` | 硬件触发 `trap` 或总线越界 `bus_err` | 非法指令（核未开对应 ISA）、非对齐访存（PicoRV32 / VexRiscv）、访问未映射地址 |
| `TIMEOUT` | 超过 `MAX_CYCLES` 仍未写 `0x1000_0000` | 死循环，或大题周期超过默认上限（适当调大 `MAX_CYCLES`） |
| `SKIP_INCOMPATIBLE` | 待测核 `core.yaml` 声明不支持当前 `--isa` | 按预期跳过，不视为报错 |

### 7.3 导出文件说明
- `results/results.json`：给 B 线自动 CI 读取的结构化报告，内含 `environment`（完整 `cflags`/`ldflags`、GCC/Verilator 版本、256 KB 双口 SRAM 模型、全程与 ROI 计时规则）、`cores` 元数据以及逐条 `records`（含 `roi_*`、`log_file` 与 `run_mode`）。
- `results/summary.csv`：与 `records` 字段一一对应的扁平表格，可直接用 Excel / Python Pandas 读取绘制毕设对比图。
- `results/<CORE>_<BENCH_ID>.log`：每次仿真的完整标准输出（含程序串口打印与 `[METRIC]` 原始行）。

---

## 8. 扩展新测试程序与公共库

1. **添加单个独立 C 基准**：新建 `bench/<name>/main.c`（可直接 `#include "mmio.h"` 与 `<string.h>`/`<stdlib.h>`/`<ctype.h>` 等公共裸机标准头），无需修改 `Makefile`，直接跑 `make compare BENCH=<name>`。
2. **添加多文件外部测试集**：把源码放入 `bench/<suite>/...`，新建 `bench.mk` 用 `BENCH_SRCS += ...`、`BENCH_CFLAGS += ...` 追加源码与宏；如需纳入 `make report`，在 [scripts/run_bench.py](../scripts/run_bench.py) 的 `SUITES` 与 `SUITE_DEFAULT_MAX_CYCLES` 中各加一项即可自动支持 `SUITE=<name>`。
3. **补充裸机 C 标准库函数**：所有公共裸机标准库头文件与 `.c` 实现统一收口在 [bench/common/libc/](../bench/common/libc/)，`Makefile` 会自动扫描该目录下全部 `.c` 编译进 `libmem.a`（按需链接，未引用 0 字节开销），新增文件后无需修改 `Makefile`。
