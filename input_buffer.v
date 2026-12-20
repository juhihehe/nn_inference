
module input_buffer (
    input  wire [1023:0] pixels,
    input  wire [5:0]    address,
    output reg  [15:0]   pixel
);

    always @(*) begin
        pixel = pixels[address * 16 +: 16];
    end

endmodule
