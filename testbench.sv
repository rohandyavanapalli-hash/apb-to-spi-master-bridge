module tb_apb_spi_bridge;

    logic        PCLK = 0;
    logic        PRESETn;
    logic        PSEL;
    logic        PENABLE;
    logic        PWRITE;
    logic [7:0]  PADDR;
    logic [31:0] PWDATA;
    logic [31:0] PRDATA;
    logic        PREADY;
    logic        PSLVERR;

    logic        SCLK;
    logic        MOSI;
    logic        MISO;
    logic        CS_n;

    int pass_count = 0;
    int fail_count = 0;
    logic cfg_cpol, cfg_cpha;

    always #5 PCLK = ~PCLK;

    apb_spi_bridge dut (.*);

 
    logic [7:0] slave_tx_byte = 8'hA5;
    logic [7:0] slave_rx_byte = 8'h00;
    int         slave_edge_cnt = 0;

    always @(negedge CS_n) begin
        slave_edge_cnt = 0;
        slave_rx_byte  = 8'h00;
        if (!cfg_cpha)
            MISO = slave_tx_byte[7];
    end

    always @(posedge SCLK or negedge SCLK) begin
        if (!CS_n) begin
            if (!cfg_cpha) begin
                if (slave_edge_cnt % 2 == 0) begin
                    slave_rx_byte[7 - (slave_edge_cnt / 2)] = MOSI;
                end else begin
                    if ((slave_edge_cnt / 2) < 7)
                        MISO = slave_tx_byte[6 - (slave_edge_cnt / 2)];
                    else
                        MISO = slave_tx_byte[7];
                end
            end else begin
                if (slave_edge_cnt % 2 == 0) begin
                    MISO = slave_tx_byte[7 - (slave_edge_cnt / 2)];
                end else begin
                    slave_rx_byte[7 - (slave_edge_cnt / 2)] = MOSI;
                end
            end

            if (slave_edge_cnt == 15)
                slave_edge_cnt = 0;
            else
                slave_edge_cnt = slave_edge_cnt + 1;
        end
    end

  
    task automatic apb_write(input logic [7:0] addr, input logic [31:0] data);
        @(posedge PCLK);
        PSEL    <= 1'b1;
        PENABLE <= 1'b0;
        PWRITE  <= 1'b1;
        PADDR   <= addr;
        PWDATA  <= data;
        @(posedge PCLK);
        PENABLE <= 1'b1;
        wait (PREADY == 1'b1);
        @(posedge PCLK);
        PSEL    <= 1'b0;
        PENABLE <= 1'b0;
        PWRITE  <= 1'b0;
    endtask

    task automatic apb_read(input logic [7:0] addr, output logic [31:0] data);
        @(posedge PCLK);
        PSEL    <= 1'b1;
        PENABLE <= 1'b0;
        PWRITE  <= 1'b0;
        PADDR   <= addr;
        @(posedge PCLK);
        PENABLE <= 1'b1;
        wait (PREADY == 1'b1);
        #1;
        data = PRDATA;
        @(posedge PCLK);
        PSEL    <= 1'b0;
        PENABLE <= 1'b0;
    endtask

    task automatic run_spi_transaction(
        input logic       cpol,
        input logic       cpha,
        input logic       cs_auto,
        input logic [7:0] tx_val,
        input logic [7:0] expected_rx,
        input string      test_name
    );
        logic [31:0] status_val;
        logic [31:0] rx_val;
        int          timeout;

        cfg_cpol       = cpol;
        cfg_cpha       = cpha;
        slave_tx_byte  = expected_rx;
        slave_edge_cnt = 0;
        slave_rx_byte  = 8'h00;

        apb_write(8'h00, {27'd0, cs_auto, 1'b0, cpha, cpol, 1'b1});
        if (!cpha && !CS_n)
            MISO = expected_rx[7];

        apb_write(8'h08, {24'd0, tx_val});

        apb_write(8'h00, {27'd0, cs_auto, 1'b1, cpha, cpol, 1'b1});

        status_val = 32'd0;
        timeout    = 0;
        while (status_val[1] == 1'b0 && timeout < 500) begin
            apb_read(8'h04, status_val);
            timeout++;
        end

        apb_read(8'h0C, rx_val);

        if (slave_rx_byte == tx_val && rx_val[7:0] == expected_rx) begin
            $display("[PASS] %s | TX=0x%02h, RX=0x%02h", test_name, slave_rx_byte, rx_val[7:0]);
            pass_count++;
        end else begin
            $display("[FAIL] %s | Expected TX=0x%02h (Got 0x%02h), Expected RX=0x%02h (Got 0x%02h)",
                     test_name, tx_val, slave_rx_byte, expected_rx, rx_val[7:0]);
            fail_count++;
        end
    endtask

  
    initial begin
        logic [31:0] rdata;
        $dumpfile("dump.vcd");
        $dumpvars(0, tb_apb_spi_bridge);

        PRESETn  = 0;
        PSEL     = 0;
        PENABLE  = 0;
        PWRITE   = 0;
        PADDR    = 0;
        PWDATA   = 0;
        MISO     = 0;
        cfg_cpol = 0;
        cfg_cpha = 0;

        #30 PRESETn = 1;
        #20;

      $display("\n STARTING APB-TO-SPI VERIFICATION ");

       
        apb_write(8'h10, 32'h0000_0004);
        apb_read(8'h10, rdata);
        if (rdata[15:0] == 16'h0004) begin
            $display("[PASS] Test 1: APB Register R/W (CLK_DIV = 0x%04h)", rdata[15:0]);
            pass_count++;
        end else begin
            $display("[FAIL] Test 1: APB Register R/W");
            fail_count++;
        end

        apb_write(8'h10, 32'd1);
        run_spi_transaction(0, 0, 1, 8'h3C, 8'hA5, "Test 2a: SPI Mode 0 (CPOL=0, CPHA=0)");
        run_spi_transaction(0, 1, 1, 8'h5A, 8'hC3, "Test 2b: SPI Mode 1 (CPOL=0, CPHA=1)");
        run_spi_transaction(1, 0, 1, 8'h96, 8'h7E, "Test 2c: SPI Mode 2 (CPOL=1, CPHA=0)");
        run_spi_transaction(1, 1, 1, 8'hF0, 8'h0F, "Test 2d: SPI Mode 3 (CPOL=1, CPHA=1)");

        apb_write(8'h10, 32'd5);
        run_spi_transaction(0, 0, 1, 8'h81, 8'h42, "Test 3: Clock Divider = 5 Transfer");

        apb_write(8'h10, 32'd1);
        run_spi_transaction(0, 0, 0, 8'h11, 8'hAA, "Test 4a: Burst Byte 1 (CS_n held low)");
        if (CS_n == 1'b0) begin
            $display("[PASS] Test 4b: CS_n stayed asserted between burst bytes");
            pass_count++;
        end else begin
            $display("[FAIL] Test 4b: CS_n deasserted early during burst");
            fail_count++;
        end
        run_spi_transaction(0, 0, 1, 8'h22, 8'h55, "Test 4c: Burst Byte 2 (CS_n released at end)");

        $display("==================================================================");
        $display("SUMMARY: %0d PASSED, %0d FAILED", pass_count, fail_count);
        $display("==================================================================\n");
        $finish;
    end

endmodule
