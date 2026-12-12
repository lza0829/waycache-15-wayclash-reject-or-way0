`include "waycache_defs.vh"

// 双路并行比对与读出选通器：输出命中标志、命中路号、双路重名冲突与选中数据字
//
// 双路同组同时命中属于异常配置。读出旁路受冲突处置策略控制：
//   wayclash_reject（wayclash_reject=1）：冲突当拍压掉成品数据字，读出旁路不交付；
//   wayclash_way0  （wayclash_reject=0）：冲突当拍仍按路零数据字向外交付。
// 仅有一路正常命中时，读出旁路与原有口径完全一致（命中路一才取路一数据）。
module hit_arbiter (
    input  wire [`WC_TAG_W-1:0]  req_tag,
    input  wire [`WC_TAG_W-1:0]  way0_tag,
    input  wire                  way0_valid,
    input  wire [`WC_DATA_W-1:0] way0_data,
    input  wire [`WC_TAG_W-1:0]  way1_tag,
    input  wire                  way1_valid,
    input  wire [`WC_DATA_W-1:0] way1_data,
    input  wire                  wayclash_reject,

    output wire                  hit_any,
    output wire                  hit_way,
    output wire                  dual_conflict,
    output wire                  conflict_deliver,
    output reg  [`WC_DATA_W-1:0] hit_rdata
);
    wire hit0;
    wire hit1;

    assign hit0          = way0_valid && (way0_tag == req_tag);
    assign hit1          = way1_valid && (way1_tag == req_tag);
    assign hit_any       = hit0 || hit1;
    assign hit_way       = hit1 && !hit0;
    assign dual_conflict = hit0 && hit1;

    // 冲突旁路钩：拒交策略下冲突不交付，听路零策略下冲突仍交付路零数据字
    assign conflict_deliver = !(dual_conflict && wayclash_reject);

    always @(*) begin
        hit_rdata = {`WC_DATA_W{1'b0}};
        if (dual_conflict && wayclash_reject) begin
            // 冲突拒交：不得向外吐出冲突字面
            hit_rdata = {`WC_DATA_W{1'b0}};
        end else if (hit0) begin
            // 单路命中或冲突听路零：一律以路零所存数据字为准
            hit_rdata = way0_data;
        end else if (hit1) begin
            hit_rdata = way1_data;
        end
    end
endmodule
