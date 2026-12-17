# VexRiscv 版本与复现生成说明

- **上游仓库**：https://github.com/SpinalHDL/VexRiscv
- **锁定 Commit**：`baf7dc82f855eddaf5b0a20a6802c526f127e38a`（2026-09-24）
- **许可证**：MIT（见同目录 `LICENSE`）
- **生成工具**：OpenJDK 11 + `sbt` 1.x（`project/build.properties` 锁定 `sbt 1.6.0`）+ Scala `2.12.18` + SpinalHDL `1.13.0`
- **源码改动说明**：上游 VexRiscv Scala 源码**零修改**；仅通过官方插件配置脚本 [gen/GenRiscvBench.scala](gen/GenRiscvBench.scala)（含 10 行 `PerfCounterPlugin` 导出退休/停顿/冲刷信号）生成单文件纯 Verilog（`zeroBoot=false`，无外部 `$readmemb` 依赖，可直接用于 Verilator 仿真与逻辑综合）。

## 默认 4 个 ISA 变体（均位于 `rtl/`）

| 文件 / 模块名 | 指令集 | 乘除法 | 压缩指令 | 流水线 / 前递 / 移位 / 分支预测 |
| :--- | :---: | :--- | :---: | :--- |
| `rtl/VexRiscv_rv32i.v` | `rv32i` | 无 | 无 | 5 级 / 全前递 / 桶形移位器 / 无预测（`NONE`） |
| `rtl/VexRiscv_rv32im.v` | `rv32im` | `MulPlugin` + 迭代 `Div` | 无 | 同上 |
| `rtl/VexRiscv_rv32ic.v` | `rv32ic` | 无 | `compressedGen` | 同上 |
| `rtl/VexRiscv_rv32imc.v` | `rv32imc` | `MulPlugin` + 迭代 `Div` | `compressedGen` | 同上 |

## 100% 复现生成命令

```bash
git clone https://github.com/SpinalHDL/VexRiscv.git ~/vexriscv-upstream
git -C ~/vexriscv-upstream checkout baf7dc82f855eddaf5b0a20a6802c526f127e38a
cp ~/riscv-bench/cores/vexriscv/gen/GenRiscvBench.scala ~/vexriscv-upstream/src/main/scala/vexriscv/demo/
cd ~/vexriscv-upstream
sbt "runMain vexriscv.demo.GenRiscvBench --out=$HOME/riscv-bench/cores/vexriscv/rtl --preset=all_isa"
rm -f ~/vexriscv-upstream/src/main/scala/vexriscv/demo/GenRiscvBench.scala
```

## 生成自定义调参变体（供设计空间实验使用）

```bash
# 例：关闭全部流水线前递
sbt "runMain vexriscv.demo.GenRiscvBench --out=$HOME/riscv-bench/cores/vexriscv/rtl --name=VexRiscv_rv32i_nobypass --bypass=false"
# 运行时通过 +define+VEXRISCV_MOD=<模块名> 与 CONFIG_TAG 切换
make run CORE=vexriscv BENCH=smoke CONFIG_TAG=rv32i_nobypass CORE_DEFINES="+define+VEXRISCV_MOD=VexRiscv_rv32i_nobypass"
```
