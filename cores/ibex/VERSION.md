# lowRISC Ibex 上游版本与许可证记录

- **上游仓库**：`https://github.com/lowRISC/ibex`
- **锁定 Commit**：`743aa1ac58a274d569e91814fc1b53e54ff804dd`（2026-12-02）
- **开源许可证**：Apache License 2.0（见 `LICENSE`）
- **微架构特点**：2 级（可配 3 级写回）有序流水线、哈佛双总线（原生 OBI 协议，已通过零额外延迟极薄桥接适配为标准双口 AXI4-Lite）
- **设计空间探索参数**：`RV32M`（None/Slow/Fast/SingleCycle）、`WritebackStage`（0/1）、`BranchPredictor`（0/1）、`BranchTargetALU`（0/1）
