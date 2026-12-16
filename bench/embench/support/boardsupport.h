#ifndef BOARDSUPPORT_H
#define BOARDSUPPORT_H

/* 我们底座无 Cache，不需要暖机浪费仿真时间 */
#ifndef WARMUP_HEAT
#define WARMUP_HEAT 0
#endif

/* Embench 2.0 全局缩放因子（默认 1 = 官方原版迭代次数；也支持命令行覆盖） */
#ifndef GLOBAL_SCALE_FACTOR
#define GLOBAL_SCALE_FACTOR 1
#endif

#endif /* BOARDSUPPORT_H */