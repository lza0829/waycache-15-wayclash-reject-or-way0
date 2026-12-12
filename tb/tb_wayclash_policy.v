`timescale 1ns/1ps
`include "waycache_defs.vh"

// 双路同组同时命中冲突处置验证激励
//
// 覆盖四档样本：
//   1) 靠前组号（第 0 组）双命中冲突
//   2) 居中组号（第 7 组）双命中冲突
//   3) 同组两路皆脏的双命中冲突
//   4) 常规单路命中对照（必须维持绿灯，交付口径不许改动）
//
// 冲突处置由编译期策略宏选择（WC_WAYCLASH_WAY0 或默认拒交）：
//   冲突拒交：冲突当拍点亮告警灯且不交付任何成品数据字；
//   冲突听路零：冲突当拍点亮告警灯并按路零数据字正常交付。
// 黄金主存对读亦按同一策略核对：听路零核对路零数据字，拒交不得出现成品字。
module tb_wayclash_policy;
    // 策略取自编译期宏，供测试台与 RTL 参数保持一致
`ifdef WC_WAYCLASH_WAY0
    localparam EXPECT_REJECT = 1'b0;
`else
    localparam EXPECT_REJECT = 1'b1;
`endif

    reg clk;
    reg rst_n;

    reg                  req_valid;
    wire                 req_ready;
    reg  [1:0]           req_op;
    reg  [`WC_ADDR_W-1:0] req_addr;
    reg  [`WC_DATA_W-1:0] req_wdata;
    reg  [`WC_STRB_W-1:0] req_wstrb;
    wire                 rsp_valid;
    wire [`WC_DATA_W-1:0] rsp_rdata;
    wire                 rsp_hit;
    wire                 rsp_err;

    wire                 mem_req_valid;
    wire                 mem_req_write;
    wire [`WC_ADDR_W-1:0] mem_req_addr;
    wire [`WC_DATA_W-1:0] mem_req_wdata;
    reg                  mem_req_ready;
    reg                  mem_rsp_valid;
    reg  [`WC_DATA_W-1:0] mem_rsp_rdata;
    reg                  mem_rsp_err;

    wire [15:0] cnt_req, cnt_rd_hit, cnt_wr_hit, cnt_miss, cnt_wb, cnt_maint, cnt_way_conflict;
    wire [3:0]  dbg_state;
    wire        dbg_victim_way, dbg_hit_way;
    wire [3:0]  dbg_byte_parity;
    wire        err_sticky, err_timeout;
    wire [15:0] err_count;
    wire        conflict_lamp;
    wire        conflict_policy_reject;
    wire        conflict_delivered;
    wire        dbg_conflict;

    // 慢存与黄金参考主存（覆盖前 1024 字地址空间）
    reg [31:0] slow_mem   [0:1023];
    reg [31:0] golden_mem [0:1023];

    reg        mem_busy;
    reg        mem_is_wr;
    reg [13:0] mem_lat_addr;
    reg [31:0] mem_lat_wdata;
    integer    errors;

    // 冲突样本的期望值
    reg [31:0] way0_word;
    reg [31:0] way1_word;
    reg [31:0] sample_addr;

    waycache_top dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .req_valid          (req_valid),
        .req_ready          (req_ready),
        .req_op             (req_op),
        .req_addr           (req_addr),
        .req_wdata          (req_wdata),
        .req_wstrb          (req_wstrb),
        .rsp_valid          (rsp_valid),
        .rsp_rdata          (rsp_rdata),
        .rsp_hit            (rsp_hit),
        .rsp_err            (rsp_err),
        .conflict_lamp      (conflict_lamp),
        .conflict_policy_reject (conflict_policy_reject),
        .conflict_delivered (conflict_delivered),
        .dbg_conflict       (dbg_conflict),
        .mem_req_valid      (mem_req_valid),
        .mem_req_write      (mem_req_write),
        .mem_req_addr       (mem_req_addr),
        .mem_req_wdata      (mem_req_wdata),
        .mem_req_ready      (mem_req_ready),
        .mem_rsp_valid      (mem_rsp_valid),
        .mem_rsp_rdata      (mem_rsp_rdata),
        .mem_rsp_err        (mem_rsp_err),
        .err_clear          (1'b0),
        .watchdog_limit     (16'd64),
        .err_sticky         (err_sticky),
        .err_timeout        (err_timeout),
        .err_count          (err_count),
        .cnt_req            (cnt_req),
        .cnt_rd_hit         (cnt_rd_hit),
        .cnt_wr_hit         (cnt_wr_hit),
        .cnt_miss           (cnt_miss),
        .cnt_wb             (cnt_wb),
        .cnt_maint          (cnt_maint),
        .cnt_way_conflict   (cnt_way_conflict),
        .dbg_state          (dbg_state),
        .dbg_victim_way     (dbg_victim_way),
        .dbg_hit_way        (dbg_hit_way),
        .dbg_byte_parity    (dbg_byte_parity)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 采样前 96 拍波形供时序采样页复查（含冲突告警灯与冲突命中指示）
    integer cyc;
    initial cyc = 0;
    always @(posedge clk) begin
        if (cyc < 96) begin
            $display("WAVE cyc=%0d state=%0d req=%0d rsp=%0d hit=%0d mem_v=%0d mem_w=%0d lamp=%0d clash=%0d",
                     cyc, dbg_state, req_valid, rsp_valid, rsp_hit, mem_req_valid, mem_req_write,
                     conflict_lamp, dbg_conflict);
            cyc <= cyc + 1;
        end
    end

    // 慢存握手模型（2 拍延迟）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_req_ready <= 1'b1;
            mem_rsp_valid <= 1'b0;
            mem_rsp_rdata <= 32'd0;
            mem_rsp_err   <= 1'b0;
            mem_busy      <= 1'b0;
            mem_is_wr     <= 1'b0;
            mem_lat_addr  <= 14'd0;
            mem_lat_wdata <= 32'd0;
        end else begin
            mem_rsp_valid <= 1'b0;
            mem_rsp_err   <= 1'b0;
            if (!mem_busy) begin
                mem_req_ready <= 1'b1;
                if (mem_req_valid && mem_req_ready) begin
                    mem_busy      <= 1'b1;
                    mem_req_ready <= 1'b0;
                    mem_is_wr     <= mem_req_write;
                    mem_lat_addr  <= mem_req_addr;
                    mem_lat_wdata <= mem_req_wdata;
                end
            end else begin
                mem_busy      <= 1'b0;
                mem_req_ready <= 1'b1;
                mem_rsp_valid <= 1'b1;
                if (mem_is_wr) begin
                    slow_mem[mem_lat_addr[9:0]] <= mem_lat_wdata;
                    mem_rsp_rdata <= 32'd0;
                end else begin
                    mem_rsp_rdata <= slow_mem[mem_lat_addr[9:0]];
                end
            end
        end
    end

    // 直接布设同组双路：两路均打入同一标记且均为有效，构造双命中冲突样本
    task automatic plant_dual(input [`WC_IDX_W-1:0] set_idx,
                              input [`WC_TAG_W-1:0] tag,
                              input [`WC_OFF_W-1:0] off,
                              input               both_dirty,
                              input [31:0]        w0,
                              input [31:0]        w1);
        begin
            @(negedge clk);
            dut.u_tag_array.tag_w0[set_idx]   = tag;
            dut.u_tag_array.valid_w0[set_idx] = 1'b1;
            dut.u_tag_array.dirty_w0[set_idx] = both_dirty;
            dut.u_tag_array.tag_w1[set_idx]   = tag;
            dut.u_tag_array.valid_w1[set_idx] = 1'b1;
            dut.u_tag_array.dirty_w1[set_idx] = both_dirty;
            dut.u_data_array.bank0[{set_idx, off}] = w0;
            dut.u_data_array.bank1[{set_idx, off}] = w1;
            way0_word   = w0;
            way1_word   = w1;
            sample_addr = {tag, set_idx, off};
            // 黄金主存对读钩：真值应与路零所存数据字一致
            golden_mem[sample_addr[9:0]] = w0;
            @(negedge clk);
        end
    endtask

    // 布设单路命中：仅路零有效
    task automatic plant_single(input [`WC_IDX_W-1:0] set_idx,
                                input [`WC_TAG_W-1:0] tag,
                                input [`WC_OFF_W-1:0] off,
                                input [31:0] w0);
        begin
            @(negedge clk);
            dut.u_tag_array.tag_w0[set_idx]   = tag;
            dut.u_tag_array.valid_w0[set_idx] = 1'b1;
            dut.u_tag_array.dirty_w0[set_idx] = 1'b0;
            dut.u_tag_array.valid_w1[set_idx] = 1'b0;
            dut.u_data_array.bank0[{set_idx, off}] = w0;
            way0_word   = w0;
            sample_addr = {tag, set_idx, off};
            @(negedge clk);
        end
    endtask

    task automatic do_read(input [13:0] addr);
        begin
            @(negedge clk);
            while (!req_ready) @(negedge clk);
            req_valid = 1'b1;
            req_op    = `WC_OP_READ;
            req_addr  = addr;
            req_wdata = 32'd0;
            req_wstrb = 4'b0000;
            @(negedge clk);
            req_valid = 1'b0;
            while (!rsp_valid) @(posedge clk);
        end
    endtask

    // 冲突样本核验：告警灯、成品字有无、黄金主存对读必须同处一条规则
    task automatic check_conflict(input [8*24-1:0] label,
                                  input [13:0] addr,
                                  input [15:0] exp_conf_before);
        reg delivered;
        begin
            do_read(addr);
            delivered = (rsp_rdata !== 32'd0) && rsp_hit;
            $display("CLASH label=%0s addr=0x%04x set=%0d hit=%0d err=%0d lamp=%0d delivered=%0d rdata=0x%08x confcnt=%0d",
                     label, addr, addr[5:2], rsp_hit, rsp_err, conflict_lamp, conflict_delivered,
                     rsp_rdata, cnt_way_conflict);
            if (!rsp_hit || rsp_err) begin
                $display("FAIL_CLASH %0s 期望命中但得到 hit=%0d err=%0d", label, rsp_hit, rsp_err);
                errors = errors + 1;
            end
            if (!conflict_lamp) begin
                $display("FAIL_CLASH %0s 双路冲突告警灯未点亮", label);
                errors = errors + 1;
            end
            if (cnt_way_conflict != exp_conf_before + 16'd1) begin
                $display("FAIL_CLASH %0s 冲突计数未按预期累加 got=%0d want=%0d",
                         label, cnt_way_conflict, exp_conf_before + 16'd1);
                errors = errors + 1;
            end
            if (EXPECT_REJECT) begin
                // 冲突拒交：不得吐出任何成品数据字，黄金主存对读不得接收冲突字面
                if (rsp_rdata !== 32'd0 || conflict_delivered) begin
                    $display("FAIL_CLASH %0s 拒交策略却交付了成品字 rdata=0x%08x delivered=%0d",
                             label, rsp_rdata, conflict_delivered);
                    errors = errors + 1;
                end
                if (rsp_rdata === way0_word || rsp_rdata === way1_word) begin
                    $display("FAIL_CLASH %0s 拒交策略错误接收了冲突字面", label);
                    errors = errors + 1;
                end
            end else begin
                // 冲突听路零：必须按路零数据字正常交付，黄金主存对读核对路零那一路
                if (!conflict_delivered || rsp_rdata !== way0_word) begin
                    $display("FAIL_CLASH %0s 听路零策略应交付路零字 want=0x%08x got=0x%08x delivered=%0d",
                             label, way0_word, rsp_rdata, conflict_delivered);
                    errors = errors + 1;
                end
                if (rsp_rdata === way1_word && way0_word !== way1_word) begin
                    $display("FAIL_CLASH %0s 听路零策略错取了路一数据字", label);
                    errors = errors + 1;
                end
            end
        end
    endtask

    initial begin
        errors    = 0;
        req_valid = 1'b0;
        req_op    = 2'b00;
        req_addr  = 14'd0;
        req_wdata = 32'd0;
        req_wstrb = 4'b0000;
        way0_word = 32'd0;
        way1_word = 32'd0;
        for (integer i = 0; i < 1024; i = i + 1) begin
            slow_mem[i]   = 32'h5A00_0000 | i;
            golden_mem[i] = 32'h5A00_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        $display("POLICY reject=%0d wayclash_hook=%0d", conflict_policy_reject, EXPECT_REJECT);

        // 1) 靠前组号：第 0 组，标记 0x00，字偏移 2，双路同标记
        plant_dual(4'd0, 8'h00, 2'd2, 1'b0, 32'hA0A0_0008, 32'hB0B0_0008);
        check_conflict("front_set0", 14'h0002, 16'd0);

        // 2) 居中组号：第 7 组，标记 0x01，字偏移 1
        plant_dual(4'd7, 8'h01, 2'd1, 1'b0, 32'hA0A0_0075, 32'hB0B0_0075);
        check_conflict("middle_set7", 14'h005D, 16'd1);

        // 3) 同组两路皆脏的双命中冲突：第 12 组，标记 0x02，字偏移 0
        plant_dual(4'd12, 8'h02, 2'd0, 1'b1, 32'hA0A0_0300, 32'hB0B0_0300);
        check_conflict("both_dirty_set12", 14'h00B0, 16'd2);

        // 4) 常规单路命中对照：第 5 组仅路零有效，必须绿灯且正常交付
        begin
            plant_single(4'd5, 8'h03, 2'd3, 32'hC0DE_00D7);
            do_read(14'h00D7);
            $display("SINGLE label=normal_single set=5 hit=%0d lamp=%0d rdata=0x%08x delivered=%0d confcnt=%0d",
                     rsp_hit, conflict_lamp, rsp_rdata, conflict_delivered, cnt_way_conflict);
            if (!rsp_hit || rsp_err || conflict_lamp || !conflict_delivered) begin
                $display("FAIL_SINGLE 单路命中对照失手 hit=%0d err=%0d lamp=%0d delivered=%0d",
                         rsp_hit, rsp_err, conflict_lamp, conflict_delivered);
                errors = errors + 1;
            end
            if (rsp_rdata !== 32'hC0DE_00D7) begin
                $display("FAIL_SINGLE 单路命中数据口径被改动 got=0x%08x want=0x000000d7", rsp_rdata);
                errors = errors + 1;
            end
            if (cnt_way_conflict != 16'd3) begin
                $display("FAIL_SINGLE 单路命中不应累加冲突计数 got=%0d", cnt_way_conflict);
                errors = errors + 1;
            end
        end

        // 汇总：三档冲突样本各自告警灯点亮、处置一致；单路对照维持绿灯
        $display("SUMMARY policy_reject=%0d conflicts=%0d lamp_seen=%0d delivered_flag=%0d errors=%0d",
                 conflict_policy_reject, cnt_way_conflict, conflict_lamp, conflict_delivered, errors);

        if (errors == 0) begin
            if (EXPECT_REJECT) begin
                $display("SIM_PASS wayclash_reject");
            end else begin
                $display("SIM_PASS wayclash_way0");
            end
        end else begin
            $display("SIM_FAIL wayclash_policy errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule
