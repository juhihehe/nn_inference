
module weight_memory #(
    parameter DEPTH = 2048,
    parameter ADDR_WIDTH = 11,
    parameter INIT_FILE = "w1_10.mem"
)(
    input  wire                  clk,
    input  wire [ADDR_WIDTH-1:0]  address,
    output reg  signed [15:0]    data
);

    reg signed [15:0] mem [0:DEPTH-1];

    initial begin
        $readmemh(INIT_FILE, mem);
    end

    always @(posedge clk) begin
        data <= mem[address];
    end

endmodule
