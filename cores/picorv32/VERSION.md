# PicoRV32 上游版本与许可证记录

- **上游仓库**：`https://github.com/YosysHQ/picorv32`
- **锁定 Commit**：`ef203c2b0a3fb793280f5114941416c425c5b461`（2026-09-07）
- **开源许可证**：ISC License（见 `rtl/picorv32.v` 文件头）
- **微架构特点**：单总线、多周期状态机（非流水线），支持参数化 RV32I / RV32IM / 桶形移位器 / 单双口寄存器堆
- **纯综合 RTL 顶层**：`picorv32` / `picorv32_axi`（仅需单文件 `rtl/picorv32.v`）
