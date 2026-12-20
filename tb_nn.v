`timescale 1ns / 1ps

module tb_nn;

    // -----------------------------------------
    // Test configuration
    // -----------------------------------------

    parameter NUM_TESTS = 32;
    parameter IMAGE_SIZE = 64;
    parameter TIMEOUT_CYCLES = 10000;

    // -----------------------------------------
    // DUT signals
    // -----------------------------------------

    reg clk;
    reg reset;
    reg start;

    reg [1023:0] image_pixels;

    wire [3:0] prediction;
    wire done;
    wire busy;

    // -----------------------------------------
    // Test data memories
    // -----------------------------------------

    reg [15:0] test_pixels [0:NUM_TESTS*IMAGE_SIZE-1];
    reg [15:0] test_labels [0:NUM_TESTS-1];

    integer image_idx;
    integer pixel_idx;
    integer pass_count;
    integer fail_count;
    integer timeout_count;

    // -----------------------------------------
    // Instantiate neural network
    // -----------------------------------------

    nn_infer DUT (
        .clk(clk),
        .reset(reset),
        .start(start),
        .image_pixels(image_pixels),
        .prediction(prediction),
        .done(done),
        .busy(busy)
    );

    // -----------------------------------------
    // Clock generation: 100 MHz
    // Period = 10 ns
    // -----------------------------------------

    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // -----------------------------------------
    // Load test data
    // -----------------------------------------

    initial begin

        $display("------------------------------------");
        $display("       NeuroFPGA Testbench");
        $display("------------------------------------");

        $readmemh("/home/ziggbee/neuro_inference/test_inputs_10.mem", test_pixels);
        $readmemh("/home/ziggbee/neuro_inference/test_labels_10.mem", test_labels);

        pass_count = 0;
        fail_count = 0;

        reset = 1'b1;
        start = 1'b0;
        image_pixels = 1024'd0;

        // Hold reset for a few clock cycles
        repeat (5) @(posedge clk);

        @(negedge clk);
        reset = 1'b0;

        repeat (2) @(posedge clk);

        // -------------------------------------
        // Test all 32 images
        // -------------------------------------

        for (image_idx = 0;
             image_idx < NUM_TESTS;
             image_idx = image_idx + 1) begin

            // Pack the selected image.
            // Pixel 0 occupies bits [15:0].
            // Pixel 63 occupies bits [1023:1008].

            @(negedge clk);

            for (pixel_idx = 0;
                 pixel_idx < IMAGE_SIZE;
                 pixel_idx = pixel_idx + 1) begin

                image_pixels[pixel_idx*16 +: 16] =
                    test_pixels[image_idx*IMAGE_SIZE + pixel_idx];

            end

            // Start inference (one-cycle pulse)
            start = 1'b1;

            @(negedge clk);
            start = 1'b0;

            // ---------------------------------
            // Wait for completion with timeout.
            //
            // done is a ONE-cycle pulse that rises at a posedge and
            // falls at the next posedge. Sampling at negedge lands in
            // the middle of that pulse, so done is stable and cannot
            // be missed. prediction only changes in ARGMAX_STATE, so
            // it is also valid at this point. No #1 delay is needed
            // (a #1 after the posedge would sample done AFTER it has
            // already dropped back to 0).
            // ---------------------------------

            timeout_count = 0;

            @(negedge clk);

            while ((done !== 1'b1) &&
                   (timeout_count < TIMEOUT_CYCLES)) begin

                @(negedge clk);
                timeout_count = timeout_count + 1;

            end

            // ---------------------------------
            // Compare actual and expected result
            // ---------------------------------

            if (done !== 1'b1) begin

                $display(
                    "TIMEOUT: Image %0d did not finish",
                    image_idx
                );

                fail_count = fail_count + 1;

            end

            else if (prediction === test_labels[image_idx][3:0]) begin

                $display(
                    "PASS: Image %0d | Expected = %0d | Predicted = %0d | Cycles = %0d",
                    image_idx,
                    test_labels[image_idx],
                    prediction,
                    timeout_count
                );

                pass_count = pass_count + 1;

            end

            else begin

                $display(
                    "FAIL: Image %0d | Expected = %0d | Predicted = %0d | Cycles = %0d",
                    image_idx,
                    test_labels[image_idx],
                    prediction,
                    timeout_count
                );

                fail_count = fail_count + 1;

            end

            // Allow the DUT to return to IDLE
            @(negedge clk);

        end

        // -------------------------------------
        // Final report
        // -------------------------------------

        $display("");
        $display("------------------------------------");
        $display("          TEST SUMMARY");
        $display("------------------------------------");

        $display("Total images : %0d", NUM_TESTS);
        $display("Passed       : %0d", pass_count);
        $display("Failed       : %0d", fail_count);

        if (fail_count == 0)
            $display("RESULT: ALL TESTS PASSED");

        else
            $display("RESULT: SOME TESTS FAILED");

        $display("------------------------------------");

        $finish;

    end

endmodule
