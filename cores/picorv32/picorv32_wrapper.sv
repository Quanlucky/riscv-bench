// =============================================================================
// PicoRV32 统一 AXI4-Lite 插槽封装 (cores/picorv32/picorv32_wrapper.sv)
// - 例化官方 picorv32_axi，不修改上游 rtl/picorv32.v 一行代码！
// - PicoRV32 为单总线核：M_AXI_I 闲置拉 0，所有取指与访存走 M_AXI_D
// - 支持通过参数切换 RV32I / RV32IM 及移位器/寄存器堆（直接服务设计空间探索！）
// =============================================================================
`timescale 1 ns / 1 ps

// 根据 Makefile 传入的 MARCH 自动匹配硬件扩展宏（也支持通过 CORE_DEFINES 手动覆写做 DSE）
`ifndef PICORV32_ENABLE_MUL
  `ifdef CORE_ISA_M
    `define PICORV32_ENABLE_MUL 1'b1
  `else
    `define PICORV32_ENABLE_MUL 1'b0
  `endif
`endif
`ifndef PICORV32_ENABLE_FAST_MUL
  `define PICORV32_ENABLE_FAST_MUL 1'b0
`endif
`ifndef PICORV32_ENABLE_DIV
  `ifdef CORE_ISA_M
    `define PICORV32_ENABLE_DIV 1'b1
  `else
    `define PICORV32_ENABLE_DIV 1'b0
  `endif
`endif
`ifndef PICORV32_BARREL_SHIFTER
  `define PICORV32_BARREL_SHIFTER 1'b0
`endif
`ifndef PICORV32_COMPRESSED_ISA
  `ifdef CORE_ISA_C
    `define PICORV32_COMPRESSED_ISA 1'b1
  `else
    `define PICORV32_COMPRESSED_ISA 1'b0
  `endif
`endif
`ifndef PICORV32_ENABLE_REGS_DUALPORT
  `define PICORV32_ENABLE_REGS_DUALPORT 1'b1
`endif

module core_axi_top #(
    parameter bit ENABLE_MUL           = `PICORV32_ENABLE_MUL,           // 随 MARCH 自动切换 0 / 1 (RV32M)
    parameter bit ENABLE_FAST_MUL      = `PICORV32_ENABLE_FAST_MUL,
    parameter bit ENABLE_DIV           = `PICORV32_ENABLE_DIV,           // 随 MARCH 自动切换 0 / 1 (RV32M)
    parameter bit BARREL_SHIFTER       = `PICORV32_BARREL_SHIFTER,
    parameter bit COMPRESSED_ISA       = `PICORV32_COMPRESSED_ISA,       // 随 MARCH 自动切换 0 / 1 (RV32C)
    parameter bit ENABLE_REGS_DUALPORT = `PICORV32_ENABLE_REGS_DUALPORT
) (
    input  logic        clk,
    input  logic        resetn,
    output logic        trap,

    // M_AXI_I（单总线核不用，全部拉 0）
    output logic        m_axi_i_arvalid,
    input  logic        m_axi_i_arready,
    output logic [31:0] m_axi_i_araddr,
    output logic [ 2:0] m_axi_i_arprot,
    input  logic        m_axi_i_rvalid,
    output logic        m_axi_i_rready,
    input  logic [31:0] m_axi_i_rdata,
    input  logic [ 1:0] m_axi_i_rresp,

    // M_AXI_D（直连官方 picorv32_axi 的 5 条 AXI4-Lite 通道）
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

    // M_AXI_I 闲置
    assign m_axi_i_arvalid = 1'b0;
    assign m_axi_i_araddr  = 32'h0000_0000;
    assign m_axi_i_arprot  = 3'b100;
    assign m_axi_i_rready  = 1'b0;

    picorv32_axi #(
        .ENABLE_COUNTERS     (1),
        .ENABLE_COUNTERS64   (1),
        .ENABLE_REGS_16_31   (1),
        .ENABLE_REGS_DUALPORT(ENABLE_REGS_DUALPORT),
        .BARREL_SHIFTER      (BARREL_SHIFTER),
        .COMPRESSED_ISA      (COMPRESSED_ISA),
        .CATCH_MISALIGN      (1),
        .CATCH_ILLINSN       (1),
        .ENABLE_PCPI         (0),
        .ENABLE_MUL          (ENABLE_MUL),
        .ENABLE_FAST_MUL     (ENABLE_FAST_MUL),
        .ENABLE_DIV          (ENABLE_DIV),
        .ENABLE_IRQ          (0),
        .REGS_INIT_ZERO      (1),
        .PROGADDR_RESET      (32'h0000_0000),
        .STACKADDR           (32'h0004_0000)
    ) u_picorv32 (
        .clk             (clk),
        .resetn          (resetn),
        .trap            (trap),

        .mem_axi_awvalid (m_axi_d_awvalid),
        .mem_axi_awready (m_axi_d_awready),
        .mem_axi_awaddr  (m_axi_d_awaddr),
        .mem_axi_awprot  (m_axi_d_awprot),

        .mem_axi_wvalid  (m_axi_d_wvalid),
        .mem_axi_wready  (m_axi_d_wready),
        .mem_axi_wdata   (m_axi_d_wdata),
        .mem_axi_wstrb   (m_axi_d_wstrb),

        .mem_axi_bvalid  (m_axi_d_bvalid),
        .mem_axi_bready  (m_axi_d_bready),

        .mem_axi_arvalid (m_axi_d_arvalid),
        .mem_axi_arready (m_axi_d_arready),
        .mem_axi_araddr  (m_axi_d_araddr),
        .mem_axi_arprot  (m_axi_d_arprot),

        .mem_axi_rvalid  (m_axi_d_rvalid),
        .mem_axi_rready  (m_axi_d_rready),
        .mem_axi_rdata   (m_axi_d_rdata),

        .pcpi_wr         (1'b0),
        .pcpi_rd         (32'h0),
        .pcpi_wait       (1'b0),
        .pcpi_ready      (1'b0),
        .irq             (32'h0),
        .eoi             (),
        .pcpi_valid      (),
        .pcpi_insn       (),
        .pcpi_rs1        (),
        .pcpi_rs2        (),
        .trace_valid     (),
        .trace_data      ()
    );

    // -------------------------------------------------------------------------
    // 仿真性能监测（不修改 picorv32.v，通过检测 count_instr 递增精准捕获退休脉冲）
    // -------------------------------------------------------------------------
    logic prev_instret_lsb;
    always_ff @(posedge clk) begin
        if (!resetn)
            prev_instret_lsb <= 1'b0;
        else
            prev_instret_lsb <= u_picorv32.picorv32_core.count_instr[0];
    end

    assign perf_instret_inc = resetn && (u_picorv32.picorv32_core.count_instr[0] ^ prev_instret_lsb);
    // PicoRV32 为多周期核，统计等待外部总线响应拍数 (mem_valid && !mem_ready) 作为访存等待瓶颈
    assign perf_stall_inc   = resetn && u_picorv32.mem_valid && !u_picorv32.mem_ready;
    assign perf_flush_inc   = 1'b0;

    wire _unused_ok = &{1'b0, m_axi_i_arready, m_axi_i_rvalid, m_axi_i_rdata, m_axi_i_rresp,
                              m_axi_d_bresp, m_axi_d_rresp};

endmodule
