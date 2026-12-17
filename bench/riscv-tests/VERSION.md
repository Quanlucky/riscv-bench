# riscv-tests 版本与接入说明

- **上游仓库**：https://github.com/riscv-software-src/riscv-tests
- **锁定 Commit**：`61d7d4863db26c864aeeb84c8381b614b762085e`（2026-12-10）
- **许可证**：BSD-3-Clause（见同目录 `LICENSE`）
- **源码改动说明**：
  - `isa/macros/scalar/test_macros.h`、`isa/rv32ui/*.S`（43 个）、`isa/rv64ui/*.S`（43 个，由 `rv32ui/*.S` 通过 `#include "../rv64ui/xxx.S"` 引用）及 `isa/rv32um/*.S`（8 个，独立 32 位文件）全部**原样复制、零字节修改**；
  - 仅新增底座适配头 `env/riscv_test.h`（替代面向 Spike/QEMU `0x8000_0000` 的官方 `riscv-test-env` 子模块），提供 `0x0000_0000` / `0x0000_0080` 双复位入口，并将 `RVTEST_PASS` / `RVTEST_FAIL` 接入统一 MMIO 退出寄存器 `0x1000_0000`（PASS 写 `0`，FAIL 写非零用例编号 `gp`）；
  - 新增共用配置 `common.mk`（清空 `BENCH_CRT0` 不链接 `start.S`）与各题 2 行显式 `bench.mk`。

## 纳入 `scripts/run_bench.py` 的套件范围（共 48 项）

- **`SUITE=rv32ui`（40 项，适用 `rv32i` 及以上）**：
  `add`, `addi`, `and`, `andi`, `auipc`, `beq`, `bge`, `bgeu`, `blt`, `bltu`, `bne`, `jal`, `jalr`, `lb`, `lbu`, `ld_st`, `lh`, `lhu`, `lui`, `lw`, `or`, `ori`, `sb`, `sh`, `simple`, `sll`, `slli`, `slt`, `slti`, `sltiu`, `sltu`, `sra`, `srai`, `srl`, `srli`, `st_ld`, `sub`, `sw`, `xor`, `xori`
  - 三核实测（`rv32i`）：Ibex **40/40 PASS**，PicoRV32 **40/40 PASS**，VexRiscv **40/40 PASS**，`instret` **40/40 严格一致**（相对 PicoRV32 几何平均提速：Ibex **3.70×**，VexRiscv **3.53×**）。
- **`SUITE=rv32um`（8 项，需 `M` 扩展，无 `M` 时自动标为 `SKIP_INCOMPATIBLE`）**：
  `div`, `divu`, `mul`, `mulh`, `mulhsu`, `mulhu`, `rem`, `remu`
  - 三核实测（`rv32im`）：Ibex **8/8 PASS**，PicoRV32 **8/8 PASS**，VexRiscv **8/8 PASS**，`instret` **8/8 严格一致**（相对 PicoRV32 几何平均提速：Ibex **3.95×**，VexRiscv **3.81×**；其中 `mulh*` 上 VexRiscv 达 **10.21×**）。

## 保留源码但未纳入默认 `SUITES["rv32ui"]` 的 3 项特殊测试

以下 3 项仍完整保留在 `isa/rv32ui/` 与 `rv32ui/<name>/bench.mk` 中，可随时单独复现，不纳入默认 `SUITE=rv32ui` 的原因与实测结果如下：

| 测试项 | 复现命令 | Ibex 实测 | PicoRV32 实测 | VexRiscv 实测 | 原因说明 |
| :--- | :--- | :---: | :---: | :---: | :--- |
| `fence` | `make compare BENCH=riscv-tests/rv32ui/fence` | `PASS`（`instret=62`） | `FAIL_EXIT`（`exit=5`, `instret=42`） | `PASS`（`instret=62`） | 上游 `fence.S` 第 5 小题测试带非零 `rd` 字段的 `fence iorw, iorw`（`.word 0x0ff0070f`），PicoRV32 默认实现未通过 |
| `ma_data` | `make compare BENCH=riscv-tests/rv32ui/ma_data` | `PASS`（`instret=342`） | `UNEXPECTED_TRAP`（`instret=6`） | `UNEXPECTED_TRAP`（`instret=5`） | 考察非对齐 `lh`/`lw` 访存；仅 Ibex 硬件支持拆分，PicoRV32 与 VexRiscv 默认均按预期触发 trap |
| `fence_i` | `make build-bench BENCH=riscv-tests/rv32ui/fence_i MARCH=rv32i_zifencei` | `UNEXPECTED_TRAP`（`instret=50`） | `UNEXPECTED_TRAP`（`instret=22`） | `UNEXPECTED_TRAP`（`instret=25`） | `fence.i` 属于 `Zifencei` 扩展而非纯 `RV32I`（纯 `rv32i` 下 GCC 拒绝汇编），且当前三核默认配置均触发 trap |
