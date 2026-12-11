# EEMBC CoreMark 上游版本与适配记录

- 上游仓库：https://github.com/eembc/coremark
- 许可证：Apache-2.0 / CoreMark License（见 LICENSE.md）
- 移植范围：官方 6 个核心文件零改动，仅修改 core_portme.h / core_portme.c
- RTL 仿真配置：ITERATIONS=1, MEM_METHOD=MEM_STATIC, PERFORMANCE_RUN=1，由底座 0x1000_0008 精确统计 ROI 核心区周期