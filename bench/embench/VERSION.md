# Embench-IoT 版本与接入说明

- **上游仓库**：https://github.com/embench/embench-iot
- **锁定 Commit**：`09c2ed8c3b7008c95d08b038de4a3f6dc103ed70`（Embench-IoT 2.0）
- **许可证**：GPL-3.0-or-later（见同目录 `LICENSE`）
- **接入范围**：16 项纯整数基准（上游 `src/` 源码**零修改**）
  - `aha-mont64`, `crc32`, `edn`, `huffbench`, `matmult-int`, `md5sum`, `nettle-aes`, `nettle-sha256`, `nsichneu`, `picojpeg`, `qrduino`, `sglib-combined`, `slre`, `tarfind`, `ud`, `xgboost`
- **排除项（3 项）**：`wikisort`（调用 `sqrt`）、`depthconv`（浮点）、`statemate`（浮点），因当前默认基线为纯整数 `rv32i`（无 FPU、无 `libm`）。
- **板级适配**：仅通过 `support/boardsupport.c` 与 `support/boardsupport.h` 接入底座 ROI 计时器（`0x1000_0008`），`WARMUP_HEAT=0`、`GLOBAL_SCALE_FACTOR=1`。
