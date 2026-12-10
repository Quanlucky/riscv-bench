// =============================================================================
// lowRISC Ibex 统一双口 AXI4-Lite 插槽封装 (cores/ibex/ibex_wrapper.sv)
// - 例化官方 ibex_top（不修改上游 RTL 一行代码！）
// - 内置零额外延迟的 OBI -> AXI4-Lite 极薄桥接：
//     * I-Bus (instr_*) -> M_AXI_I（只读指令口，支持每拍连续流水取指）
//     * D-Bus (data_*)  -> M_AXI_D（读写数据口，支持 AW/W 同拍或分拍握手）
// - 直接引出 Ibex 原生性能事件：perf_instr_ret_wb / stall / taken branch+jump
// =============================================================================
`timescale 1 ns / 1 ps

// 根据 Makefile 传入的 MARCH 自动匹配硬件扩展宏（也支持通过 CORE_DEFINES 手动覆写做 DSE）
`ifndef IBEX_RV32M
  `ifdef CORE_ISA_M
    `define IBEX_RV32M ibex_pkg::RV32MFast
  `else
    `define IBEX_RV32M ibex_pkg::RV32MNone
  `endif
`endif
`ifndef IBEX_BRANCH_TARGET
  `define IBEX_BRANCH_TARGET 1'b0
`endif
`ifndef IBEX_WRITEBACK_STAGE
  `define IBEX_WRITEBACK_STAGE 1'b0
`endif
`ifndef IBEX_BRANCH_PRED
  `define IBEX_BRANCH_PRED 1'b0
`endif

module core_axi_top #(
    parameter ibex_pkg::rv32m_e RV32M           = `IBEX_RV32M,          // 随 MARCH 自动切换 RV32MNone / RV32MFast
    parameter bit               BRANCH_TARGET   = `IBEX_BRANCH_TARGET,
    parameter bit               WRITEBACK_STAGE = `IBEX_WRITEBACK_STAGE, // 0=2 级流水线，1=3 级流水线
    parameter bit               BRANCH_PRED     = `IBEX_BRANCH_PRED      // 0=关分支预测，1=开静态分支预测
) (
    input  logic        clk,
    input  logic        resetn,
    output logic        trap,

    // M_AXI_I（只读指令口，直连 Ibex I-Bus）
    output logic        m_axi_i_arvalid,
    input  logic        m_axi_i_arready,
    output logic [31:0] m_axi_i_araddr,
    output logic [ 2:0] m_axi_i_arprot,
    input  logic        m_axi_i_rvalid,
    output logic        m_axi_i_rready,
    input  logic [31:0] m_axi_i_rdata,
    input  logic [ 1:0] m_axi_i_rresp,

    // M_AXI_D（读写数据口，通过极薄 OBI->AXI4-Lite 桥连 Ibex D-Bus）
    output logic        m_axi_d_awvalid,
    input  logic        m_axi_d_awready,
    output logic [31:0] m_axi_d_awaddr,
    output logic [ 2:0] m_axi_d_awprot,
    output logic        m_axi_d_wvalid,
    input  logic        m_axi_d_wready,
    output logic [31:0] m_axi_d_wdata,
    output logic [ 3:0] m_axi_d_wstrb,
    input  logic        m_axi_d_bvalid,
    output logic        m_axi_d_bready,
    input  logic [ 1:0] m_axi_d_bresp,
    output logic        m_axi_d_arvalid,
    input  logic        m_axi_d_arready,
    output logic [31:0] m_axi_d_araddr,
    output logic [ 2:0] m_axi_d_arprot,
    input  logic        m_axi_d_rvalid,
    output logic        m_axi_d_rready,
    input  logic [31:0] m_axi_d_rdata,
    input  logic [ 1:0] m_axi_d_rresp,

    // 统一性能与瓶颈脉冲
    output logic        perf_instret_inc,
    output logic        perf_stall_inc,
    output logic        perf_flush_inc
);

    // -------------------- Ibex 原生 OBI 双总线信号 --------------------
    logic        instr_req, instr_gnt, instr_rvalid, instr_err;
    logic [31:0] instr_addr, instr_rdata;

    logic        data_req, data_gnt, data_rvalid, data_we, data_err;
    logic [ 3:0] data_be;
    logic [31:0] data_addr, data_wdata, data_rdata;
    logic        double_fault;

    // =========================================================================
    // 1. I-Bus OBI -> M_AXI_I 零延迟直通桥（读指令专用）
    //    OBI 要求 req=1 期间 addr 保持稳定直到 gnt=1，与 AXI ARVALID/ARREADY 100% 等价！
    // =========================================================================
    assign m_axi_i_arvalid = instr_req;
    assign m_axi_i_araddr  = instr_addr;
    assign m_axi_i_arprot  = 3'b100;           // AXI bit[2]=1 表示取指令
    assign instr_gnt       = m_axi_i_arready;

    assign m_axi_i_rready  = 1'b1;             // Ibex 随时可接回传指令
    assign instr_rvalid    = m_axi_i_rvalid;
    assign instr_rdata     = m_axi_i_rdata;
    assign instr_err       = (m_axi_i_rresp != 2'b00);

    // =========================================================================
    // 2. D-Bus OBI -> M_AXI_D 零延迟极薄桥（同时支持 AW/W 同拍或分拍握手）
    // =========================================================================
    logic d_aw_ack;
    logic d_w_ack;

    wire d_is_read  = data_req && !data_we;
    wire d_is_write = data_req &&  data_we;

    // 读通道（AR + R）
    assign m_axi_d_arvalid = d_is_read;
    assign m_axi_d_araddr  = data_addr;
    assign m_axi_d_arprot  = 3'b000;

    // 写通道（AW + W），串上 !d_aw_ack / !d_w_ack 防止半路重发
    assign m_axi_d_awvalid = d_is_write && !d_aw_ack;
    assign m_axi_d_awaddr  = data_addr;
    assign m_axi_d_awprot  = 3'b000;

    assign m_axi_d_wvalid  = d_is_write && !d_w_ack;
    assign m_axi_d_wdata   = data_wdata;
    assign m_axi_d_wstrb   = data_be;

    wire d_aw_done = d_aw_ack || (m_axi_d_awvalid && m_axi_d_awready);
    wire d_w_done  = d_w_ack  || (m_axi_d_wvalid  && m_axi_d_wready);

    // 若 AW 与 W 同拍握手，当拍立刻给 Ibex 回 data_gnt=1（零额外周期损耗！）
    assign data_gnt = d_is_read ? m_axi_d_arready : (d_is_write && d_aw_done && d_w_done);

    always_ff @(posedge clk) begin
        if (!resetn) begin
            d_aw_ack <= 1'b0;
            d_w_ack  <= 1'b0;
        end else if (d_is_write && !data_gnt) begin
            if (m_axi_d_awvalid && m_axi_d_awready) d_aw_ack <= 1'b1;
            if (m_axi_d_wvalid  && m_axi_d_wready)  d_w_ack  <= 1'b1;
        end else begin
            // data_gnt=1 写请求当拍移交完毕，立刻清零迎接下一笔（不晚一拍！）
            d_aw_ack <= 1'b0;
            d_w_ack  <= 1'b0;
        end
    end

    // 响应汇总（R 读数据 / B 写回执 -> Ibex data_rvalid）
    assign m_axi_d_rready = 1'b1;
    assign m_axi_d_bready = 1'b1;
    assign data_rvalid    = m_axi_d_rvalid || m_axi_d_bvalid;
    assign data_rdata     = m_axi_d_rdata;
    assign data_err       = (m_axi_d_rvalid && (m_axi_d_rresp != 2'b00)) ||
                            (m_axi_d_bvalid && (m_axi_d_bresp != 2'b00));

    // =========================================================================
    // 3. 例化官方 lowRISC Ibex 顶层 (无 Cache、统一 boot_addr=0x0 -> 0x80 入口)
    // =========================================================================
    ibex_top #(
        .PMPEnable       (1'b0),
        .MHPMCounterNum  (0),
        .RV32E           (1'b0),
        .RV32M           (RV32M),
        .RV32B           (ibex_pkg::RV32BNone),
        .RegFile         (ibex_pkg::RegFileFF),
        .BranchTargetALU (BRANCH_TARGET),
        .WritebackStage  (WRITEBACK_STAGE),
        .ICache          (1'b0),
        .ICacheECC       (1'b0),
        .BranchPredictor (BRANCH_PRED),
        .DbgTriggerEn    (1'b0),
        .SecureIbex      (1'b0)
    ) u_ibex (
        .clk_i                    (clk),
        .rst_ni                   (resetn),

        .test_en_i                (1'b0),
        .scan_rst_ni              (1'b1),
        .ram_cfg_icache_tag_i     ('{default: prim_ram_1p_pkg::RAM_1P_CFG_REQ_DEFAULT}),
        .ram_cfg_icache_tag_o     (),
        .ram_cfg_icache_data_i    ('{default: prim_ram_1p_pkg::RAM_1P_CFG_REQ_DEFAULT}),
        .ram_cfg_icache_data_o    (),

        .cheriot_enable_i         (ibex_pkg::IbexMuBiOff),
        .cheriot_enable_shadow_i  (ibex_pkg::IbexMuBiOff),
        .cheriot_enable_cmp_i     (ibex_pkg::IbexMuBiOff),

        .hart_id_i                (32'h0000_0000),
        .boot_addr_i              (32'h0000_0000), // 自动从 0x0000_0080 取首条指令（与 start.S 对齐）
        .trvk_heap_base_addr_i    (32'h0000_0000),

        .instr_req_o              (instr_req),
        .instr_gnt_i              (instr_gnt),
        .instr_rvalid_i           (instr_rvalid),
        .instr_addr_o             (instr_addr),
        .instr_rdata_i            (instr_rdata),
        .instr_rdata_intg_i       (7'b0),
        .instr_err_i              (instr_err),

        .data_req_o               (data_req),
        .data_gnt_i               (data_gnt),
        .data_rvalid_i            (data_rvalid),
        .data_we_o                (data_we),
        .data_be_o                (data_be),
        .data_addr_o              (data_addr),
        .data_wdata_o             (data_wdata),
        .data_wdata_intg_o        (),
        .data_tag_o               (),
        .data_rdata_i             (data_rdata),
        .data_rdata_intg_i        (7'b0),
        .data_tag_i               (ibex_pkg::IbexMuBiOff),
        .data_err_i               (data_err),

        .trvk_revbm_req_o         (),
        .trvk_revbm_gnt_i         (1'b0),
        .trvk_revbm_rvalid_i      (1'b0),
        .trvk_revbm_addr_o        (),
        .trvk_revbm_rdata_i       (32'h0),
        .trvk_revbm_rdata_intg_i  (7'b0),
        .trvk_revbm_err_i         (1'b0),

        .irq_software_i           (1'b0),
        .irq_timer_i              (1'b0),
        .irq_external_i           (1'b0),
        .irq_fast_i               (15'b0),
        .irq_nm_i                 (1'b0),

        .scramble_key_valid_i     (1'b0),
        .scramble_key_i           ('0),
        .scramble_nonce_i         ('0),
        .scramble_req_o           (),

        .debug_req_i              (1'b0),
        .crash_dump_o             (),
        .double_fault_seen_o      (double_fault),

        .fetch_enable_i           (ibex_pkg::IbexMuBiOn),
        .mcounteren_writable_i    (ibex_pkg::IbexMuBiOn),
        .alert_minor_o            (),
        .alert_major_internal_o   (),
        .alert_major_bus_o        (),
        .core_sleep_o             (),

        .lockstep_cmp_en_o        (),
        .data_req_shadow_o        (),
        .data_we_shadow_o         (),
        .data_be_shadow_o         (),
        .data_addr_shadow_o       (),
        .data_wdata_shadow_o      (),
        .data_wdata_intg_shadow_o (),
        .instr_req_shadow_o       (),
        .instr_addr_shadow_o      (),
        .trvk_revbm_req_shadow_o  (),
        .trvk_revbm_addr_shadow_o ()
    );

    // 锁存 double_fault_seen_o 单拍脉冲，使 trap 语义与 PicoRV32 一致（触发后保持拉高直到复位）
    logic trap_q;
    always_ff @(posedge clk) begin
        if (!resetn)
            trap_q <= 1'b0;
        else if (double_fault)
            trap_q <= 1'b1;
    end
    assign trap = trap_q || double_fault;

    // =========================================================================
    // 4. 精准引出 Ibex 原生退休指令、流水线停顿与分支冲刷脉冲（零改动上游 RTL）
    // =========================================================================
    assign perf_instret_inc = resetn && u_ibex.u_ibex_core.perf_instr_ret_wb;
    assign perf_stall_inc   = resetn && (u_ibex.u_ibex_core.perf_iside_wait ||
                                         u_ibex.u_ibex_core.perf_dside_wait ||
                                         u_ibex.u_ibex_core.perf_mul_wait   ||
                                         u_ibex.u_ibex_core.perf_div_wait);
    assign perf_flush_inc   = resetn && (u_ibex.u_ibex_core.perf_tbranch ||
                                         u_ibex.u_ibex_core.perf_jump);

endmodule
