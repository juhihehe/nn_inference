
module argmax (
    input  wire [159:0] scores,
    output reg  [3:0]   max_index
);

    integer i;
    reg signed [15:0] best_score;

    always @(*) begin

        best_score = $signed(scores[15:0]);
        max_index  = 4'd0;

        for (i = 1; i < 10; i = i + 1) begin

            if ($signed(scores[i*16 +: 16]) > best_score) begin

                best_score = $signed(scores[i*16 +: 16]);
                max_index  = i;

            end

        end

    end

endmodule
