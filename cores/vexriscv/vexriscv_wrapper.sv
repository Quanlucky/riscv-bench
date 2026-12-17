// =============================================================================
// SpinalHDL VexRiscv 统一双口 AXI4-Lite 插槽封装 (cores/vexriscv/vexriscv_wrapper.sv)
// - 例化由官方 SpinalHDL/VexRiscv (MIT, commit baf7dc82) 生成的纯净单文件 .v
//   （生成配方见 cores/vexriscv/gen/GenRiscvBench.scala，上游核源码零改动！）
// - 经典 5 级有序哈佛双总线流水线（IF / ID / EX / MEM / WB），复位入口 0x0000_0000
// - 内置零额外延迟的 IBusSimple / DBusSimple -> 双口 AXI4-Lite 桥接：
//     * I-Bus (iBus_cmd/rsp) -> M_AXI_I（只读指令口，支持每拍连续流水取指）
//     * D-Bus (dBus_cmd/rsp) -> M_AXI_D（读写数据口，遵循 AXI4-Lite 写后读顺序）
// - 支持按 MARCH 自动选择 VexRiscv_rv32i/im/ic/imc，亦支持 +define+VEXRISCV_MOD=<name>
//   直接切换任意设计空间探索（DSE）变体模块（所有变体端口列表完全一致！）
// =============================================================================
`timescale 1 ns / 1 ps

`ifndef VEXRISCV_MOD
  `ifdef CORE_ISA_M
    `ifdef CORE_ISA_C
      `define VEXRISCV_MOD VexRiscv_rv32imc
    `else
      `define VEXRISCV_MOD VexRiscv_rv32im
    `endif
  `else
    `ifdef CORE_ISA_C
      `define VEXRISCV_MOD VexRiscv_rv32ic
    `else
      `define VEXRISCV_MOD VexRiscv_rv32i
    `endif
  `endif
`endif

module core_axi_top (
    input  logic        clk,
    input  logic        resetn,
    output logic        trap,

    // M_AXI_I（只读指令口，直连 VexRiscv IBusSimple）
    output logic        m_axi_i_arvalid,
    input  logic        m_axi_i_arready,
    output logic [31:0] m_axi_i_araddr,
    output logic [ 2:0] m_axi_i_arprot,
    input  logic        m_axi_i_rvalid,
    output logic        m_axi_i_rready,
    input  logic [31:0] m_axi_i_rdata,
    input  logic [ 1:0] m_axi_i_rresp,

    // M_AXI_D（读写数据口，通过极薄桥连 VexRiscv DBusSimple）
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

    // -------------------- VexRiscv 原生 IBusSimple / DBusSimple 信号 --------------------
    wire        iBus_cmd_valid;
    wire        iBus_cmd_ready;
    wire [31:0] iBus_cmd_payload_pc;
    wire        iBus_rsp_valid;
    wire        iBus_rsp_payload_error;
    wire [31:0] iBus_rsp_payload_inst;

    wire        dBus_cmd_valid;
    wire        dBus_cmd_ready;
    wire        dBus_cmd_payload_wr;
    wire [ 3:0] dBus_cmd_payload_mask;
    wire [31:0] dBus_cmd_payload_address;
    wire [31:0] dBus_cmd_payload_data;
    wire [ 1:0] dBus_cmd_payload_size;
    wire        dBus_rsp_ready;
    wire        dBus_rsp_error;
    wire [31:0] dBus_rsp_data;

    wire        vex_instret_inc;
    wire        vex_stall_inc;
    wire        vex_flush_inc;

    // =========================================================================
    // 1. I-Bus (IBusSimple) -> M_AXI_I 零延迟直通桥
    //    因生成时启用 cmdForkPersistence=true，cmd_payload_pc 在 cmd_ready 前保持稳定，
    //    且内部自带 rsp 低延迟 FIFO，故 m_axi_i_rready 恒拉 1 即可每拍流水取指。
    // =========================================================================
    assign m_axi_i_arvalid        = iBus_cmd_valid;
    assign m_axi_i_araddr         = iBus_cmd_payload_pc;
    assign m_axi_i_arprot         = 3'b100;
    assign iBus_cmd_ready         = m_axi_i_arready;

    assign m_axi_i_rready         = 1'b1;
    assign iBus_rsp_valid         = m_axi_i_rvalid;
    assign iBus_rsp_payload_inst  = m_axi_i_rdata;
    assign iBus_rsp_payload_error = (m_axi_i_rresp != 2'b00);

    // =========================================================================
    // 2. D-Bus (DBusSimple) -> M_AXI_D 极薄桥接（严格遵守 AXI4-Lite 握手与 RAW 顺序）
    //    注意与 Ibex OBI 的一个关键区别：
    //      VexRiscv 的 dBus_rsp_ready **仅用于读响应**（写请求在 dBus_cmd_ready 握手即完成）；
    //      这里用 d_write_pending 跟踪在途写请求的 BVALID 回执：
    //        - 写后读：同拍收到 m_axi_d_bvalid 时即可放行读，零额外惩罚；
    //        - 写后写：待上一笔 BVALID 回执完成再发下一笔，避免 AXI 写通道阻塞。
    // =========================================================================
    logic d_aw_ack;
    logic d_w_ack;
    logic d_write_pending;

    wire d_is_read  = dBus_cmd_valid && !dBus_cmd_payload_wr;
    wire d_is_write = dBus_cmd_valid &&  dBus_cmd_payload_wr;

    wire read_ok  = !d_write_pending || m_axi_d_bvalid;
    wire write_ok = !d_write_pending;

    // 读通道（AR + R）
    assign m_axi_d_arvalid = d_is_read && read_ok;
    assign m_axi_d_araddr  = {dBus_cmd_payload_address[31:2], 2'b00};
    assign m_axi_d_arprot  = 3'b000;

    // 写通道（AW + W + B），支持 AW/W 同拍或分拍握手
    assign m_axi_d_awvalid = d_is_write && write_ok && !d_aw_ack;
    assign m_axi_d_awaddr  = {dBus_cmd_payload_address[31:2], 2'b00};
    assign m_axi_d_awprot  = 3'b000;

    assign m_axi_d_wvalid  = d_is_write && write_ok && !d_w_ack;
    assign m_axi_d_wdata   = dBus_cmd_payload_data;
    assign m_axi_d_wstrb   = dBus_cmd_payload_mask;

    wire d_aw_done    = d_aw_ack || (m_axi_d_awvalid && m_axi_d_awready);
    wire d_w_done     = d_w_ack  || (m_axi_d_wvalid  && m_axi_d_wready);
    wire d_write_fire = d_is_write && write_ok && d_aw_done && d_w_done;
    wire d_read_fire  = m_axi_d_arvalid && m_axi_d_arready;

    assign dBus_cmd_ready = dBus_cmd_payload_wr ? d_write_fire : d_read_fire;

    assign m_axi_d_rready = 1'b1;
    assign m_axi_d_bready = 1'b1;

    assign dBus_rsp_ready = m_axi_d_rvalid;
    assign dBus_rsp_data  = m_axi_d_rdata;
    assign dBus_rsp_error = (m_axi_d_rresp != 2'b00);

    always_ff @(posedge clk) begin
        if (!resetn) begin
            d_aw_ack        <= 1'b0;
            d_w_ack         <= 1'b0;
            d_write_pending <= 1'b0;
        end else begin
            if (d_write_fire) begin
                d_aw_ack <= 1'b0;
                d_w_ack  <= 1'b0;
            end else if (d_is_write && write_ok) begin
                if (m_axi_d_awvalid && m_axi_d_awready) d_aw_ack <= 1'b1;
                if (m_axi_d_wvalid  && m_axi_d_wready)  d_w_ack  <= 1'b1;
            end else begin
                d_aw_ack <= 1'b0;
                d_w_ack  <= 1'b0;
            end

            if (d_write_fire) begin
                d_write_pending <= 1'b1;
            end else if (m_axi_d_bvalid && m_axi_d_bready) begin
                d_write_pending <= 1'b0;
            end
        end
    end

    // =========================================================================
    // 3. 例化 VexRiscv（按 MARCH 或 +define+VEXRISCV_MOD 选择具体变体）
    // =========================================================================
    `VEXRISCV_MOD u_vex (
        .iBus_cmd_valid           (iBus_cmd_valid),
        .iBus_cmd_ready           (iBus_cmd_ready),
        .iBus_cmd_payload_pc      (iBus_cmd_payload_pc),
        .iBus_rsp_valid           (iBus_rsp_valid),
        .iBus_rsp_payload_error   (iBus_rsp_payload_error),
        .iBus_rsp_payload_inst    (iBus_rsp_payload_inst),
        .timerInterrupt           (1'b0),
        .externalInterrupt        (1'b0),
        .softwareInterrupt        (1'b0),
        .dBus_cmd_valid           (dBus_cmd_valid),
        .dBus_cmd_ready           (dBus_cmd_ready),
        .dBus_cmd_payload_wr      (dBus_cmd_payload_wr),
        .dBus_cmd_payload_mask    (dBus_cmd_payload_mask),
        .dBus_cmd_payload_address (dBus_cmd_payload_address),
        .dBus_cmd_payload_data    (dBus_cmd_payload_data),
        .dBus_cmd_payload_size    (dBus_cmd_payload_size),
        .dBus_rsp_ready           (dBus_rsp_ready),
        .dBus_rsp_error           (dBus_rsp_error),
        .dBus_rsp_data            (dBus_rsp_data),
        .perf_instret_inc         (vex_instret_inc),
        .perf_stall_inc           (vex_stall_inc),
        .perf_flush_inc           (vex_flush_inc),
        .clk                      (clk),
        .reset                    (~resetn)
    );

    // 锁存 CsrPlugin 异常脉冲，使 trap 语义与 PicoRV32 / Ibex 一致
    logic trap_q;
    wire  vex_exc = u_vex.CsrPlugin_hadException;
    always_ff @(posedge clk) begin
        if (!resetn)
            trap_q <= 1'b0;
        else if (vex_exc)
            trap_q <= 1'b1;
    end
    assign trap = trap_q || vex_exc;

    // 统一性能与瓶颈脉冲（复位期间强制拉 0）
    assign perf_instret_inc = resetn && vex_instret_inc;
    assign perf_stall_inc   = resetn && vex_stall_inc;
    assign perf_flush_inc   = resetn && vex_flush_inc;

    // 显式消耗未用端口，消除 Verilator UNUSED 告警
    wire _unused_ok = &{1'b0, dBus_cmd_payload_address[1:0], dBus_cmd_payload_size, m_axi_d_bresp};

endmodule
