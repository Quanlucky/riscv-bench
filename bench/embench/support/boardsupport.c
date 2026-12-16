#include "support.h"
#include "mmio.h"

void initialise_board(void) {
    /* 虚拟双口 AXI4-Lite 底座上电即就绪，无需额外板级初始化 */
}

void start_trigger(void) {
    sim_timer_start(); /* 写 0x1000_0008 = 1：硬件底座开始计 ROI 周期 */
}

void stop_trigger(void) {
    sim_timer_stop();  /* 写 0x1000_0008 = 0：硬件底座停止计 ROI 周期 */
}