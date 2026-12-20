
module nn_infer (
    input  wire          clk,
    input  wire          reset,
    input  wire          start,

    input  wire [1023:0] image_pixels,

    output reg  [3:0]    prediction,
    output reg           done,
    output wire          busy
);

    // ------------------------------------------------
    // FSM states
    // ------------------------------------------------

    localparam IDLE          = 4'd0;
    localparam L1_BIAS_REQ   = 4'd1;
    localparam L1_BIAS_WAIT  = 4'd2;
    localparam L1_MAC_REQ    = 4'd3;
    localparam L1_MAC_WAIT   = 4'd4;
    localparam L1_FINISH     = 4'd5;
    localparam L2_BIAS_REQ   = 4'd6;
    localparam L2_BIAS_WAIT  = 4'd7;
    localparam L2_MAC_REQ    = 4'd8;
    localparam L2_MAC_WAIT   = 4'd9;
    localparam L2_FINISH     = 4'd10;
    localparam ARGMAX_STATE  = 4'd11;

    reg [3:0] state;

    // ------------------------------------------------
    // Counters
    // ------------------------------------------------

    reg [4:0] hidden_idx;
    reg [3:0] output_idx;
    reg [5:0] input_idx;

    // ------------------------------------------------
    // Memories
    // ------------------------------------------------

    reg [10:0] w1_addr;
    reg [4:0]  b1_addr;

    reg [8:0]  w2_addr;
    reg [3:0]  b2_addr;

    wire signed [15:0] w1_data;
    wire signed [15:0] b1_data;
    wire signed [15:0] w2_data;
    wire signed [15:0] b2_data;

    weight_memory #(
        .DEPTH(2048),
        .ADDR_WIDTH(11),
        .INIT_FILE("/home/ziggbee/neuro_inference/w1_10.mem")
    ) W1 (
        .clk(clk),
        .address(w1_addr),
        .data(w1_data)
    );

    bias_memory #(
        .DEPTH(32),
        .ADDR_WIDTH(5),
        .INIT_FILE("/home/ziggbee/neuro_inference/b1_10.mem")
    ) B1 (
        .clk(clk),
        .address(b1_addr),
        .data(b1_data)
    );

    weight_memory #(
        .DEPTH(320),
        .ADDR_WIDTH(9),
        .INIT_FILE("/home/ziggbee/neuro_inference/w2_10.mem")
    ) W2 (
        .clk(clk),
        .address(w2_addr),
        .data(w2_data)
    );

    bias_memory #(
        .DEPTH(10),
        .ADDR_WIDTH(4),
        .INIT_FILE("/home/ziggbee/neuro_inference/b2_10.mem")
    ) B2 (
        .clk(clk),
        .address(b2_addr),
        .data(b2_data)
    );

    // ------------------------------------------------
    // Input buffer
    // ------------------------------------------------

    wire [15:0] pixel_data;

    input_buffer INPUTS (
        .pixels(image_pixels),
        .address(input_idx),
        .pixel(pixel_data)
    );

    // ------------------------------------------------
    // Hidden layer storage
    // ------------------------------------------------

    reg signed [15:0] hidden [0:31];

    // Output layer scores
    reg signed [15:0] output_scores [0:9];

    // ------------------------------------------------
    // MAC unit
    // ------------------------------------------------

    reg signed [15:0] mac_a;
    reg signed [15:0] mac_b;

    wire signed [31:0] product;

    mac_unit MAC (
        .a(mac_a),
        .b(mac_b),
        .product(product)
    );

    reg signed [31:0] accumulator;

    // ------------------------------------------------
    // Saturation function
    // ------------------------------------------------

    function [15:0] saturate;
        input signed [31:0] value;

        reg signed [31:0] shifted;

        begin
            shifted = value >>> 8;

            if (shifted > 32767)
                saturate = 16'h7FFF;

            else if (shifted < -32768)
                saturate = 16'h8000;

            else
                saturate = shifted[15:0];
        end
    endfunction

    // ------------------------------------------------
    // MAC operand selection
    // ------------------------------------------------

    always @(*) begin

        mac_a = 16'sd0;
        mac_b = 16'sd0;

        if (state == L1_MAC_WAIT) begin
            mac_a = w1_data;
            mac_b = pixel_data;
        end

        else if (state == L2_MAC_WAIT) begin
            mac_a = w2_data;
            mac_b = hidden[input_idx[4:0]];
        end

    end

    // ------------------------------------------------
    // Memory address generation
    // ------------------------------------------------

    always @(*) begin

        w1_addr = 11'd0;
        b1_addr = 5'd0;

        w2_addr = 9'd0;
        b2_addr = 4'd0;

        case (state)

            L1_BIAS_REQ: begin
                b1_addr = hidden_idx;
            end

            L1_MAC_REQ: begin
                w1_addr = ({6'b0, hidden_idx} << 6)
                          + input_idx;
            end

            L2_BIAS_REQ: begin
                b2_addr = output_idx;
            end

            L2_MAC_REQ: begin
                w2_addr = ({5'b0, output_idx} << 5)
                          + input_idx[4:0];
            end

        endcase

    end

    // ------------------------------------------------
    // Argmax
    // ------------------------------------------------

    reg [159:0] scores_bus;

    integer j;

    always @(*) begin

        scores_bus = 160'd0;

        for (j = 0; j < 10; j = j + 1)
            scores_bus[j*16 +: 16] = output_scores[j];

    end

    wire [3:0] max_index;

    argmax ARGMAX (
        .scores(scores_bus),
        .max_index(max_index)
    );

    assign busy = (state != IDLE);

    // ------------------------------------------------
    // Main FSM
    // ------------------------------------------------

    integer k;

    always @(posedge clk) begin

        if (reset) begin

            state        <= IDLE;
            hidden_idx   <= 0;
            output_idx   <= 0;
            input_idx    <= 0;
            accumulator  <= 0;
            prediction   <= 0;
            done         <= 0;

            for (k = 0; k < 32; k = k + 1)
                hidden[k] <= 0;

            for (k = 0; k < 10; k = k + 1)
                output_scores[k] <= 0;

        end

        else begin

            done <= 0;

            case (state)

                // ------------------------------------
                // Wait for start
                // ------------------------------------

                IDLE: begin

                    if (start) begin

                        hidden_idx <= 0;
                        output_idx <= 0;
                        input_idx  <= 0;

                        state <= L1_BIAS_REQ;

                    end

                end

                // ------------------------------------
                // First layer: read bias
                // ------------------------------------

                L1_BIAS_REQ: begin
                    state <= L1_BIAS_WAIT;
                end

                L1_BIAS_WAIT: begin

                    accumulator <=
                        {{8{b1_data[15]}}, b1_data, 8'b0};

                    input_idx <= 0;

                    state <= L1_MAC_REQ;

                end

                // ------------------------------------
                // First layer: multiply and accumulate
                // ------------------------------------

                L1_MAC_REQ: begin
                    state <= L1_MAC_WAIT;
                end

                L1_MAC_WAIT: begin

                    accumulator <= accumulator + product;

                    if (input_idx == 6'd63)
                        state <= L1_FINISH;

                    else begin
                        input_idx <= input_idx + 1'b1;
                        state <= L1_MAC_REQ;
                    end

                end

                // ------------------------------------
                // First layer: shift, saturate, ReLU
                // ------------------------------------

                L1_FINISH: begin

                    if (accumulator[31])
                        hidden[hidden_idx] <= 16'd0;

                    else
                        hidden[hidden_idx] <= saturate(accumulator);

                    if (hidden_idx == 5'd31) begin

                        hidden_idx <= 0;
                        output_idx <= 0;

                        state <= L2_BIAS_REQ;

                    end

                    else begin

                        hidden_idx <= hidden_idx + 1'b1;

                        state <= L1_BIAS_REQ;

                    end

                end

                // ------------------------------------
                // Second layer: read bias
                // ------------------------------------

                L2_BIAS_REQ: begin
                    state <= L2_BIAS_WAIT;
                end

                L2_BIAS_WAIT: begin

                    accumulator <=
                        {{8{b2_data[15]}}, b2_data, 8'b0};

                    input_idx <= 0;

                    state <= L2_MAC_REQ;

                end

                // ------------------------------------
                // Second layer: multiply and accumulate
                // ------------------------------------

                L2_MAC_REQ: begin
                    state <= L2_MAC_WAIT;
                end

                L2_MAC_WAIT: begin

                    accumulator <= accumulator + product;

                    if (input_idx == 6'd31)
                        state <= L2_FINISH;

                    else begin
                        input_idx <= input_idx + 1'b1;
                        state <= L2_MAC_REQ;
                    end

                end

                // ------------------------------------
                // Second layer: store output score
                // ------------------------------------

                L2_FINISH: begin

                    output_scores[output_idx] <=
                        saturate(accumulator);

                    if (output_idx == 4'd9)
                        state <= ARGMAX_STATE;

                    else begin

                        output_idx <= output_idx + 1'b1;

                        state <= L2_BIAS_REQ;

                    end

                end

                // ------------------------------------
                // Final prediction
                // ------------------------------------

                ARGMAX_STATE: begin

                    prediction <= max_index;
                    done <= 1'b1;

                    state <= IDLE;

                end

                default: begin
                    state <= IDLE;
                end

            endcase

        end

    end

endmodule
