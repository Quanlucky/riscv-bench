// =============================================================================
// 通用双口 AXI4-Lite 256 KB 片上 SRAM 与 MMIO 外设模块 (platform/rtl/axi_ram_mmio.sv)
// 适用范围：PicoRV32 / Ibex / VexRiscv 全线统一共用，严格遵守 AXI4-Lite 握手条约
//
// 统一内存映射：
//   - 0x0000_0000 ~ 0x0003_FFFF : 256 KB 双端口 SRAM (65536 x 32-bit)
//   - 0x1000_0004 (写)          : 虚拟串口 TX（写低 8 位立即打印到终端）
//   - 0x1000_0000 (写)          : 程序退出码登记（exit_seen=1, exit_code=wdata）
//   - 0x1000_0008 (写)          : 统一 ROI 计时触发口（写非 0 开启 roi_active，写 0 关闭）
//   - 其他未映射地址            : 拉高 bus_err=1 并回 AXI SLVERR (2'b10)
// =============================================================================
`timescale 1 ns / 1 ps

module axi_ram_mmio #(
    parameter int MEM_WORDS = 65536, // 256 KB (65536 x 4B)
    parameter int ADDR_BITS = 18     // 2^18 = 262144 Bytes = 256 KB
) (
    input  logic        clk,
    input  logic        resetn,

    // -------------------- 端口 A：S_AXI_I（只读指令口，接 SRAM Port A） --------------------
    input  logic        s_axi_i_arvalid,
    output logic        s_axi_i_arready,
    input  logic [31:0] s_axi_i_araddr,
    input  logic [ 2:0] s_axi_i_arprot,

    output logic        s_axi_i_rvalid,
    input  logic        s_axi_i_rready,
    output logic [31:0] s_axi_i_rdata,
    output logic [ 1:0] s_axi_i_rresp,

    // -------------------- 端口 B：S_AXI_D（读写数据 + MMIO 口，接 SRAM Port B） ------------
    input  logic        s_axi_d_awvalid,
    output logic        s_axi_d_awready,
    input  logic [31:0] s_axi_d_awaddr,
    input  logic [ 2:0] s_axi_d_awprot,

    input  logic        s_axi_d_wvalid,
    output logic        s_axi_d_wready,
    input  logic [31:0] s_axi_d_wdata,
    input  logic [ 3:0] s_axi_d_wstrb,

    output logic        s_axi_d_bvalid,
    input  logic        s_axi_d_bready,
    output logic [ 1:0] s_axi_d_bresp,

    input  logic        s_axi_d_arvalid,
    output logic        s_axi_d_arready,
    input  logic [31:0] s_axi_d_araddr,
    input  logic [ 2:0] s_axi_d_arprot,

    output logic        s_axi_d_rvalid,
    input  logic        s_axi_d_rready,
    output logic [31:0] s_axi_d_rdata,
    output logic [ 1:0] s_axi_d_rresp,

    // -------------------- 评测停机与错误状态 -----------------------------------------------
    output logic        exit_seen,
    output logic [31:0] exit_code,
    output logic        roi_active,
    output logic        bus_err,
    output logic [31:0] bus_err_addr,

    // -------------------- 统一总线行为统计脉冲（供 C++ 顶层累计） --------------------------
    output logic        stat_i_read_fire,
    output logic        stat_d_read_fire,
    output logic        stat_d_write_fire,
    output logic        stat_bus_wait_cycle
);

    localparam int MEM_BYTES = MEM_WORDS * 4;

    // 片上双端口 SRAM 阵列
    logic [31:0] memory [0:MEM_WORDS-1];

    // 通过 +HEX=<path> 动态加载固件（免重新编译 Verilator！）
    string hex_path;
    initial begin
        for (int idx = 0; idx < MEM_WORDS; idx++) begin
            memory[idx] = 32'h0000_0000;
        end
        if ($value$plusargs("HEX=%s", hex_path)) begin
            $readmemh(hex_path, memory);
        end else begin
            $readmemh("firmware.hex", memory);
        end
    end

    // =========================================================================
    // 1. S_AXI_I 只读指令通道（1 拍固定延迟，支持流水化每拍连续取指）
    // =========================================================================
    assign s_axi_i_arready = resetn && (!s_axi_i_rvalid || s_axi_i_rready);

    wire i_ar_fire = s_axi_i_arvalid && s_axi_i_arready;
    assign stat_i_read_fire = s_axi_i_rvalid && s_axi_i_rready;

    logic        i_err_pulse;
    logic [31:0] i_err_addr;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            s_axi_i_rvalid <= 1'b0;
            s_axi_i_rdata  <= 32'h0000_0000;
            s_axi_i_rresp  <= 2'b00;
            i_err_pulse    <= 1'b0;
            i_err_addr     <= 32'h0000_0000;
        end else begin
            i_err_pulse <= 1'b0;
            if (i_ar_fire) begin
                s_axi_i_rvalid <= 1'b1;
                if (s_axi_i_araddr < MEM_BYTES) begin
                    s_axi_i_rdata <= memory[s_axi_i_araddr[ADDR_BITS-1:2]];
                    s_axi_i_rresp <= 2'b00; // OKAY
                end else begin
                    s_axi_i_rdata <= 32'h0000_0000;
                    s_axi_i_rresp <= 2'b10; // SLVERR
                    i_err_pulse   <= 1'b1;
                    i_err_addr    <= s_axi_i_araddr;
                end
            end else if (s_axi_i_rvalid && s_axi_i_rready) begin
                s_axi_i_rvalid <= 1'b0;
            end
        end
    end

    // =========================================================================
    // 2. S_AXI_D 读通道（AR + R，1 拍固定延迟）
    // =========================================================================
    assign s_axi_d_arready = resetn && (!s_axi_d_rvalid || s_axi_d_rready);

    wire d_ar_fire = s_axi_d_arvalid && s_axi_d_arready;
    assign stat_d_read_fire = s_axi_d_rvalid && s_axi_d_rready;

    logic        d_rerr_pulse;
    logic [31:0] d_rerr_addr;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            s_axi_d_rvalid <= 1'b0;
            s_axi_d_rdata  <= 32'h0000_0000;
            s_axi_d_rresp  <= 2'b00;
            d_rerr_pulse   <= 1'b0;
            d_rerr_addr    <= 32'h0000_0000;
        end else begin
            d_rerr_pulse <= 1'b0;
            if (d_ar_fire) begin
                s_axi_d_rvalid <= 1'b1;
                if (s_axi_d_araddr < MEM_BYTES) begin
                    s_axi_d_rdata <= memory[s_axi_d_araddr[ADDR_BITS-1:2]];
                    s_axi_d_rresp <= 2'b00; // OKAY
                end else begin
                    s_axi_d_rdata <= 32'h0000_0000;
                    s_axi_d_rresp <= 2'b10; // SLVERR
                    d_rerr_pulse  <= 1'b1;
                    d_rerr_addr   <= s_axi_d_araddr;
                end
            end else if (s_axi_d_rvalid && s_axi_d_rready) begin
                s_axi_d_rvalid <= 1'b0;
            end
        end
    end

    // =========================================================================
    // 3. S_AXI_D 写通道（AW + W + B，同时兼容 AW/W 同拍或分拍到达）
    // =========================================================================
    logic        aw_held;
    logic [31:0] aw_addr_buf;
    logic        w_held;
    logic [31:0] w_data_buf;
    logic [ 3:0] w_strb_buf;

    // 严格遵守防死锁红线：awready / wready 绝不组合依赖 awvalid / wvalid
    assign s_axi_d_awready = resetn && !aw_held && !s_axi_d_bvalid;
    assign s_axi_d_wready  = resetn && !w_held  && !s_axi_d_bvalid;

    wire aw_fire = s_axi_d_awvalid && s_axi_d_awready;
    wire w_fire  = s_axi_d_wvalid  && s_axi_d_wready;

    wire        have_aw   = aw_held || aw_fire;
    wire        have_w    = w_held  || w_fire;
    wire [31:0] eff_waddr = aw_held ? aw_addr_buf : s_axi_d_awaddr;
    wire [31:0] eff_wdata = w_held  ? w_data_buf  : s_axi_d_wdata;
    wire [ 3:0] eff_wstrb = w_held  ? w_strb_buf  : s_axi_d_wstrb;

    assign stat_d_write_fire = s_axi_d_bvalid && s_axi_d_bready;

    logic        d_werr_pulse;
    logic [31:0] d_werr_addr;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            aw_held        <= 1'b0;
            aw_addr_buf    <= 32'h0000_0000;
            w_held         <= 1'b0;
            w_data_buf     <= 32'h0000_0000;
            w_strb_buf     <= 4'b0000;
            s_axi_d_bvalid <= 1'b0;
            s_axi_d_bresp  <= 2'b00;
            exit_seen      <= 1'b0;
            exit_code      <= 32'h0000_0000;
            roi_active     <= 1'b0;
            d_werr_pulse   <= 1'b0;
            d_werr_addr    <= 32'h0000_0000;
        end else begin
            d_werr_pulse <= 1'b0;

            if (s_axi_d_bvalid && s_axi_d_bready) begin
                s_axi_d_bvalid <= 1'b0;
            end

            if (have_aw && have_w && !s_axi_d_bvalid) begin
                aw_held        <= 1'b0;
                w_held         <= 1'b0;
                s_axi_d_bvalid <= 1'b1;

                if (eff_waddr < MEM_BYTES) begin
                    if (eff_wstrb[0]) memory[eff_waddr[ADDR_BITS-1:2]][ 7: 0] <= eff_wdata[ 7: 0];
                    if (eff_wstrb[1]) memory[eff_waddr[ADDR_BITS-1:2]][15: 8] <= eff_wdata[15: 8];
                    if (eff_wstrb[2]) memory[eff_waddr[ADDR_BITS-1:2]][23:16] <= eff_wdata[23:16];
                    if (eff_wstrb[3]) memory[eff_waddr[ADDR_BITS-1:2]][31:24] <= eff_wdata[31:24];
                    s_axi_d_bresp <= 2'b00;
                end else if (eff_waddr == 32'h1000_0004 && |eff_wstrb) begin
                    $write("%c", eff_wdata[7:0]);
                    $fflush();
                    s_axi_d_bresp <= 2'b00;
                end else if (eff_waddr == 32'h1000_0000 && |eff_wstrb) begin
                    exit_seen     <= 1'b1;
                    exit_code     <= eff_wdata;
                    s_axi_d_bresp <= 2'b00;
                end else if (eff_waddr == 32'h1000_0008 && |eff_wstrb) begin
                    roi_active    <= (eff_wdata != 32'h0000_0000);
                    s_axi_d_bresp <= 2'b00;
                end else begin
                    s_axi_d_bresp <= 2'b10; // SLVERR
                    d_werr_pulse  <= 1'b1;
                    d_werr_addr   <= eff_waddr;
                end
            end else begin
                if (aw_fire) begin
                    aw_held     <= 1'b1;
                    aw_addr_buf <= s_axi_d_awaddr;
                end
                if (w_fire) begin
                    w_held     <= 1'b1;
                    w_data_buf <= s_axi_d_wdata;
                    w_strb_buf <= s_axi_d_wstrb;
                end
            end
        end
    end

    // =========================================================================
    // 4. 越界错误汇总锁存 + 统一总线等待周期统计
    // =========================================================================
    always_ff @(posedge clk) begin
        if (!resetn) begin
            bus_err      <= 1'b0;
            bus_err_addr <= 32'h0000_0000;
        end else if (!bus_err) begin
            if (i_err_pulse) begin
                bus_err      <= 1'b1;
                bus_err_addr <= i_err_addr;
            end else if (d_rerr_pulse) begin
                bus_err      <= 1'b1;
                bus_err_addr <= d_rerr_addr;
            end else if (d_werr_pulse) begin
                bus_err      <= 1'b1;
                bus_err_addr <= d_werr_addr;
            end
        end
    end

    // 任意通道出现 valid && !ready（发方等待收方握手）时记为 1 拍总线等待
    assign stat_bus_wait_cycle =
        (s_axi_i_arvalid && !s_axi_i_arready) ||
        (s_axi_d_arvalid && !s_axi_d_arready) ||
        (s_axi_d_awvalid && !s_axi_d_awready) ||
        (s_axi_d_wvalid  && !s_axi_d_wready)  ||
        (s_axi_i_rvalid  && !s_axi_i_rready)  ||
        (s_axi_d_rvalid  && !s_axi_d_rready)  ||
        (s_axi_d_bvalid  && !s_axi_d_bready);

    // 显式使用未接保护信号，消除 Verilator UNUSED 告警
    wire _unused_ok = &{1'b0, s_axi_i_arprot, s_axi_d_awprot, s_axi_d_arprot};

endmodule
