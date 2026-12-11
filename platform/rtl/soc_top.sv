// =============================================================================
// 统一多核 SoC 顶层 (platform/rtl/soc_top.sv)
// 所有待测开源核（PicoRV32 / Ibex / VexRiscv）均通过统一的 core_axi_top 插槽接入，
// 切换处理器核时本文件一字不改，保证三核运行环境 100% 一致！
// =============================================================================
`timescale 1 ns / 1 ps

module soc_top (
    input  logic        clk,
    input  logic        resetn,

    // 评测结束、异常与越界状态
    output logic        trap,
    output logic        exit_seen,
    output logic [31:0] exit_code,
    output logic        roi_active,
    output logic        bus_err,
    output logic [31:0] bus_err_addr,

    // 统一性能与微架构瓶颈脉冲（每拍采样，供 Verilator C++ 精准累计）
    output logic        perf_instret_inc,
    output logic        perf_stall_inc,
    output logic        perf_flush_inc,
    output logic        stat_i_read_fire,
    output logic        stat_d_read_fire,
    output logic        stat_d_write_fire,
    output logic        stat_bus_wait_cycle
);

    // -------------------- M_AXI_I（只读指令口） --------------------
    logic        axi_i_arvalid, axi_i_arready;
    logic [31:0] axi_i_araddr;
    logic [ 2:0] axi_i_arprot;
    logic        axi_i_rvalid,  axi_i_rready;
    logic [31:0] axi_i_rdata;
    logic [ 1:0] axi_i_rresp;

    // -------------------- M_AXI_D（读写数据口） --------------------
    logic        axi_d_awvalid, axi_d_awready;
    logic [31:0] axi_d_awaddr;
    logic [ 2:0] axi_d_awprot;
    logic        axi_d_wvalid,  axi_d_wready;
    logic [31:0] axi_d_wdata;
    logic [ 3:0] axi_d_wstrb;
    logic        axi_d_bvalid,  axi_d_bready;
    logic [ 1:0] axi_d_bresp;
    logic        axi_d_arvalid, axi_d_arready;
    logic [31:0] axi_d_araddr;
    logic [ 2:0] axi_d_arprot;
    logic        axi_d_rvalid,  axi_d_rready;
    logic [31:0] axi_d_rdata;
    logic [ 1:0] axi_d_rresp;

    // 1. 统一待测核插槽（编译时由 cores/<core>/filelist.f 决定具体例化哪个核）
    core_axi_top u_core (
        .clk              (clk),
        .resetn           (resetn),
        .trap             (trap),

        .m_axi_i_arvalid  (axi_i_arvalid),
        .m_axi_i_arready  (axi_i_arready),
        .m_axi_i_araddr   (axi_i_araddr),
        .m_axi_i_arprot   (axi_i_arprot),
        .m_axi_i_rvalid   (axi_i_rvalid),
        .m_axi_i_rready   (axi_i_rready),
        .m_axi_i_rdata    (axi_i_rdata),
        .m_axi_i_rresp    (axi_i_rresp),

        .m_axi_d_awvalid  (axi_d_awvalid),
        .m_axi_d_awready  (axi_d_awready),
        .m_axi_d_awaddr   (axi_d_awaddr),
        .m_axi_d_awprot   (axi_d_awprot),
        .m_axi_d_wvalid   (axi_d_wvalid),
        .m_axi_d_wready   (axi_d_wready),
        .m_axi_d_wdata    (axi_d_wdata),
        .m_axi_d_wstrb    (axi_d_wstrb),
        .m_axi_d_bvalid   (axi_d_bvalid),
        .m_axi_d_bready   (axi_d_bready),
        .m_axi_d_bresp    (axi_d_bresp),
        .m_axi_d_arvalid  (axi_d_arvalid),
        .m_axi_d_arready  (axi_d_arready),
        .m_axi_d_araddr   (axi_d_araddr),
        .m_axi_d_arprot   (axi_d_arprot),
        .m_axi_d_rvalid   (axi_d_rvalid),
        .m_axi_d_rready   (axi_d_rready),
        .m_axi_d_rdata    (axi_d_rdata),
        .m_axi_d_rresp    (axi_d_rresp),

        .perf_instret_inc (perf_instret_inc),
        .perf_stall_inc   (perf_stall_inc),
        .perf_flush_inc   (perf_flush_inc)
    );

    // 2. 统一 256 KB 双口 AXI4-Lite 片上 SRAM + MMIO
    axi_ram_mmio #(
        .MEM_WORDS (65536),
        .ADDR_BITS (18)
    ) u_ram_mmio (
        .clk                 (clk),
        .resetn              (resetn),

        .s_axi_i_arvalid     (axi_i_arvalid),
        .s_axi_i_arready     (axi_i_arready),
        .s_axi_i_araddr      (axi_i_araddr),
        .s_axi_i_arprot      (axi_i_arprot),
        .s_axi_i_rvalid      (axi_i_rvalid),
        .s_axi_i_rready      (axi_i_rready),
        .s_axi_i_rdata       (axi_i_rdata),
        .s_axi_i_rresp       (axi_i_rresp),

        .s_axi_d_awvalid     (axi_d_awvalid),
        .s_axi_d_awready     (axi_d_awready),
        .s_axi_d_awaddr      (axi_d_awaddr),
        .s_axi_d_awprot      (axi_d_awprot),
        .s_axi_d_wvalid      (axi_d_wvalid),
        .s_axi_d_wready      (axi_d_wready),
        .s_axi_d_wdata       (axi_d_wdata),
        .s_axi_d_wstrb       (axi_d_wstrb),
        .s_axi_d_bvalid      (axi_d_bvalid),
        .s_axi_d_bready      (axi_d_bready),
        .s_axi_d_bresp       (axi_d_bresp),
        .s_axi_d_arvalid     (axi_d_arvalid),
        .s_axi_d_arready     (axi_d_arready),
        .s_axi_d_araddr      (axi_d_araddr),
        .s_axi_d_arprot      (axi_d_arprot),
        .s_axi_d_rvalid      (axi_d_rvalid),
        .s_axi_d_rready      (axi_d_rready),
        .s_axi_d_rdata       (axi_d_rdata),
        .s_axi_d_rresp       (axi_d_rresp),

        .exit_seen           (exit_seen),
        .exit_code           (exit_code),
        .roi_active          (roi_active),
        .bus_err             (bus_err),
        .bus_err_addr        (bus_err_addr),

        .stat_i_read_fire    (stat_i_read_fire),
        .stat_d_read_fire    (stat_d_read_fire),
        .stat_d_write_fire   (stat_d_write_fire),
        .stat_bus_wait_cycle (stat_bus_wait_cycle)
    );

endmodule
