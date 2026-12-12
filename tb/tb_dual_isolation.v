`timescale 1ns/1ps
`include "waycache_defs.vh"

// 双通道隔离并跑验证激励：通道甲与通道乙访问同组号不同数据时互不污染
module tb_dual_isolation;
    reg clk;
    reg rst_n;

    reg a_req_valid, b_req_valid;
    wire a_req_ready, b_req_ready;
    reg [1:0] a_req_op, b_req_op;
    reg [13:0] a_req_addr, b_req_addr;
    reg [31:0] a_req_wdata, b_req_wdata;
    reg [3:0]  a_req_wstrb, b_req_wstrb;
    wire a_rsp_valid, b_rsp_valid;
    wire [31:0] a_rsp_rdata, b_rsp_rdata;
    wire a_rsp_hit, b_rsp_hit, a_rsp_err, b_rsp_err;

    wire a_mem_req_valid, a_mem_req_write, b_mem_req_valid, b_mem_req_write;
    wire [13:0] a_mem_req_addr, b_mem_req_addr;
    wire [31:0] a_mem_req_wdata, b_mem_req_wdata;
    reg a_mem_req_ready, a_mem_rsp_valid, b_mem_req_ready, b_mem_rsp_valid;
    reg [31:0] a_mem_rsp_rdata, b_mem_rsp_rdata;
    wire [15:0] a_cnt_miss, a_cnt_wb, b_cnt_miss, b_cnt_wb;
    wire        a_conflict_lamp, a_conflict_delivered;
    wire        b_conflict_lamp, b_conflict_delivered;
    wire [15:0] a_cnt_way_conflict, b_cnt_way_conflict;

    reg [31:0] mem_a [0:1023];
    reg [31:0] mem_b [0:1023];
    integer i;
    integer errors;

    dual_bank_guard dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .a_req_valid     (a_req_valid),
        .a_req_ready     (a_req_ready),
        .a_req_op        (a_req_op),
        .a_req_addr      (a_req_addr),
        .a_req_wdata     (a_req_wdata),
        .a_req_wstrb     (a_req_wstrb),
        .a_rsp_valid     (a_rsp_valid),
        .a_rsp_rdata     (a_rsp_rdata),
        .a_rsp_hit       (a_rsp_hit),
        .a_rsp_err       (a_rsp_err),
        .a_mem_req_valid (a_mem_req_valid),
        .a_mem_req_write (a_mem_req_write),
        .a_mem_req_addr  (a_mem_req_addr),
        .a_mem_req_wdata (a_mem_req_wdata),
        .a_mem_req_ready (a_mem_req_ready),
        .a_mem_rsp_valid (a_mem_rsp_valid),
        .a_mem_rsp_rdata (a_mem_rsp_rdata),
        .a_mem_rsp_err   (1'b0),
        .a_cnt_miss      (a_cnt_miss),
        .a_cnt_wb        (a_cnt_wb),
        .a_conflict_lamp (a_conflict_lamp),
        .a_cnt_way_conflict (a_cnt_way_conflict),
        .a_conflict_delivered (a_conflict_delivered),
        .b_req_valid     (b_req_valid),
        .b_req_ready     (b_req_ready),
        .b_req_op        (b_req_op),
        .b_req_addr      (b_req_addr),
        .b_req_wdata     (b_req_wdata),
        .b_req_wstrb     (b_req_wstrb),
        .b_rsp_valid     (b_rsp_valid),
        .b_rsp_rdata     (b_rsp_rdata),
        .b_rsp_hit       (b_rsp_hit),
        .b_rsp_err       (b_rsp_err),
        .b_mem_req_valid (b_mem_req_valid),
        .b_mem_req_write (b_mem_req_write),
        .b_mem_req_addr  (b_mem_req_addr),
        .b_mem_req_wdata (b_mem_req_wdata),
        .b_mem_req_ready (b_mem_req_ready),
        .b_mem_rsp_valid (b_mem_rsp_valid),
        .b_mem_rsp_rdata (b_mem_rsp_rdata),
        .b_mem_rsp_err   (1'b0),
        .b_cnt_miss      (b_cnt_miss),
        .b_cnt_wb        (b_cnt_wb),
        .b_conflict_lamp (b_conflict_lamp),
        .b_cnt_way_conflict (b_cnt_way_conflict),
        .b_conflict_delivered (b_conflict_delivered)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // 独立 1 拍响应慢存甲与乙
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            a_mem_req_ready <= 1'b1;
            a_mem_rsp_valid <= 1'b0;
            a_mem_rsp_rdata <= 32'd0;
            b_mem_req_ready <= 1'b1;
            b_mem_rsp_valid <= 1'b0;
            b_mem_rsp_rdata <= 32'd0;
        end else begin
            a_mem_rsp_valid <= 1'b0;
            if (a_mem_req_valid && a_mem_req_ready) begin
                a_mem_rsp_valid <= 1'b1;
                if (a_mem_req_write) mem_a[a_mem_req_addr[9:0]] <= a_mem_req_wdata;
                else a_mem_rsp_rdata <= mem_a[a_mem_req_addr[9:0]];
            end
            b_mem_rsp_valid <= 1'b0;
            if (b_mem_req_valid && b_mem_req_ready) begin
                b_mem_rsp_valid <= 1'b1;
                if (b_mem_req_write) mem_b[b_mem_req_addr[9:0]] <= b_mem_req_wdata;
                else b_mem_rsp_rdata <= mem_b[b_mem_req_addr[9:0]];
            end
        end
    end

    task automatic run_a(input [1:0] op, input [13:0] addr, input [31:0] wdata);
        begin
            @(negedge clk); while (!a_req_ready) @(negedge clk);
            a_req_valid = 1'b1; a_req_op = op; a_req_addr = addr; a_req_wdata = wdata; a_req_wstrb = 4'b1111;
            @(negedge clk); a_req_valid = 1'b0;
            while (!a_rsp_valid) @(posedge clk);
            $display("BANK_A op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, a_rsp_hit, a_rsp_rdata);
        end
    endtask

    task automatic run_b(input [1:0] op, input [13:0] addr, input [31:0] wdata);
        begin
            @(negedge clk); while (!b_req_ready) @(negedge clk);
            b_req_valid = 1'b1; b_req_op = op; b_req_addr = addr; b_req_wdata = wdata; b_req_wstrb = 4'b1111;
            @(negedge clk); b_req_valid = 1'b0;
            while (!b_rsp_valid) @(posedge clk);
            $display("BANK_B op=%0d addr=0x%04x hit=%0d rdata=0x%08x", op, addr, b_rsp_hit, b_rsp_rdata);
        end
    endtask

    initial begin
        errors = 0;
        a_req_valid = 1'b0; b_req_valid = 1'b0;
        a_req_op = 2'd0; b_req_op = 2'd0;
        a_req_addr = 14'd0; b_req_addr = 14'd0;
        a_req_wdata = 32'd0; b_req_wdata = 32'd0;
        a_req_wstrb = 4'b1111; b_req_wstrb = 4'b1111;
        for (i = 0; i < 1024; i = i + 1) begin
            mem_a[i] = 32'hAA00_0000 | i;
            mem_b[i] = 32'hBB00_0000 | i;
        end

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // 甲乙同时访问相同字地址 0x0010（组 4），写入截然不同的数据
        run_a(`WC_OP_WRITE, 14'h0010, 32'hA1A1_0010);
        run_b(`WC_OP_WRITE, 14'h0010, 32'hB2B2_0010);

        // 甲触发组 4 三路冲突替换写回，不应影响乙的命中与数据
        run_a(`WC_OP_WRITE, 14'h0050, 32'hA1A1_0050);
        run_a(`WC_OP_WRITE, 14'h0090, 32'hA1A1_0090);

        run_b(`WC_OP_READ,  14'h0010, 32'd0);
        if (!b_rsp_hit || b_rsp_rdata !== 32'hB2B2_0010 || b_cnt_wb !== 16'd0) errors = errors + 1;

        run_a(`WC_OP_READ,  14'h0010, 32'd0);
        if (a_rsp_rdata !== 32'hA1A1_0010 || a_cnt_wb < 16'd1) errors = errors + 1;

        // 核心隔离核验：向通道甲直接布设同组双命中冲突，通道乙保持常态单路命中。
        // 双线程并行对照：甲冲突告警灯点亮（私有读数），乙告警灯不得被串改，
        // 且甲的冲突处置（拒交/听路零）与乙的单路命中口径彼此独立。
        begin : clash_isolation
            integer guard;
`ifdef WC_WAYCLASH_WAY0
            // 听路零：甲应交付路零冲突字
            @(negedge clk);
            dut.u_bank_alpha.u_tag_array.tag_w0[4]   = 8'h00;
            dut.u_bank_alpha.u_tag_array.valid_w0[4] = 1'b1;
            dut.u_bank_alpha.u_tag_array.tag_w1[4]   = 8'h00;
            dut.u_bank_alpha.u_tag_array.valid_w1[4] = 1'b1;
            dut.u_bank_alpha.u_data_array.bank0[{4'd4, 2'd0}] = 32'hA1A1_0010;
            dut.u_bank_alpha.u_data_array.bank1[{4'd4, 2'd0}] = 32'hA1A1_DEAD;
`else
            @(negedge clk);
            dut.u_bank_alpha.u_tag_array.tag_w0[4]   = 8'h00;
            dut.u_bank_alpha.u_tag_array.valid_w0[4] = 1'b1;
            dut.u_bank_alpha.u_tag_array.tag_w1[4]   = 8'h00;
            dut.u_bank_alpha.u_tag_array.valid_w1[4] = 1'b1;
            dut.u_bank_alpha.u_data_array.bank0[{4'd4, 2'd0}] = 32'hA1A1_0010;
            dut.u_bank_alpha.u_data_array.bank1[{4'd4, 2'd0}] = 32'hA1A1_DEAD;
`endif
            @(negedge clk);

            // 双线程并行对照：同拍发起甲乙两路读请求
            fork
                run_a(`WC_OP_READ, 14'h0010, 32'd0);
                run_b(`WC_OP_READ, 14'h0010, 32'd0);
            join

            $display("CLASH_ISO a_lamp=%0d a_conf=%0d a_del=%0d b_lamp=%0d b_conf=%0d b_del=%0d a_rdata=0x%08x b_rdata=0x%08x",
                     a_conflict_lamp, a_cnt_way_conflict, a_conflict_delivered,
                     b_conflict_lamp, b_cnt_way_conflict, b_conflict_delivered,
                     a_rsp_rdata, b_rsp_rdata);

            // 甲侧冲突告警灯私有读数必须点亮，且冲突计数累加一次
            if (!a_conflict_lamp || a_cnt_way_conflict !== 16'd1) begin
                $display("FAIL_ISO 通道甲冲突告警灯私有读数异常 lamp=%0d cnt=%0d", a_conflict_lamp, a_cnt_way_conflict);
                errors = errors + 1;
            end
            // 乙侧单路命中：告警灯必须保持熄灭，冲突计数不得被甲串改
            if (b_conflict_lamp || b_cnt_way_conflict !== 16'd0) begin
                $display("FAIL_ISO 通道乙冲突告警被串改 lamp=%0d cnt=%0d", b_conflict_lamp, b_cnt_way_conflict);
                errors = errors + 1;
            end
`ifdef WC_WAYCLASH_WAY0
            if (!a_conflict_delivered || a_rsp_rdata !== 32'hA1A1_0010) begin
                $display("FAIL_ISO 甲听路零应交付冲突路零字 got=0x%08x del=%0d", a_rsp_rdata, a_conflict_delivered);
                errors = errors + 1;
            end
`else
            if (a_conflict_delivered || a_rsp_rdata !== 32'd0) begin
                $display("FAIL_ISO 甲拒交不应交付成品字 got=0x%08x del=%0d", a_rsp_rdata, a_conflict_delivered);
                errors = errors + 1;
            end
`endif
            // 乙侧单路命中数据口径不许改动
            if (!b_rsp_hit || b_rsp_rdata !== 32'hB2B2_0010 || b_conflict_delivered === 1'b0) begin
                $display("FAIL_ISO 乙单路命中的数据交付口径被改动 hit=%0d rdata=0x%08x del=%0d",
                         b_rsp_hit, b_rsp_rdata, b_conflict_delivered);
                errors = errors + 1;
            end
        end

        $display("SUMMARY a_miss=%0d a_wb=%0d b_miss=%0d b_wb=%0d a_conf=%0d b_conf=%0d errors=%0d",
                 a_cnt_miss, a_cnt_wb, b_cnt_miss, b_cnt_wb, a_cnt_way_conflict, b_cnt_way_conflict, errors);
        if (errors == 0) begin
            $display("SIM_PASS dual_isolation");
        end else begin
            $display("SIM_FAIL dual_isolation errors=%0d", errors);
            $fatal(1);
        end
        $finish;
    end
endmodule
