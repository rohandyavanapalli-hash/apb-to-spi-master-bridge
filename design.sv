module spi_master_core (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,       
    input  logic        cpol,        
    input  logic        cpha,        
    input  logic        cs_auto,      
    input  logic [15:0] clk_div,       
    input  logic [7:0]  tx_data,     
    output logic [7:0]  rx_data,     
    output logic        busy,        
    output logic        done,        
    output logic        sclk,        
    output logic        mosi,        
    input  logic        miso,        
    output logic        cs_n         
);

    typedef enum logic [1:0] {IDLE, TRANSFER, FINISH} state_t;
    state_t state;

    logic [15:0] div_cnt;
    logic [4:0]  half_bit_cnt;
    logic [7:0]  tx_shift;
    logic [7:0]  rx_shift;
    logic        sclk_reg;

    assign sclk = sclk_reg;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= IDLE;
            div_cnt      <= 16'd0;
            half_bit_cnt <= 5'd0;
            tx_shift     <= 8'd0;
            rx_shift     <= 8'd0;
            rx_data      <= 8'd0;
            busy         <= 1'b0;
            done         <= 1'b0;
            sclk_reg     <= 1'b0;
            mosi         <= 1'b0;
            cs_n         <= 1'b1;
        end else begin
            done <= 1'b0;

            case (state)
                IDLE: begin
                    sclk_reg <= cpol;
                    busy     <= 1'b0;
                    if (cs_auto)
                        cs_n <= 1'b1;

                    if (start) begin
                        tx_shift     <= tx_data;
                        rx_shift     <= 8'd0;
                        div_cnt      <= 16'd0;
                        half_bit_cnt <= 5'd0;
                        cs_n         <= 1'b0; 
                        busy         <= 1'b1;
                        if (!cpha) begin
                            mosi     <= tx_data[7];
                            tx_shift <= {tx_data[6:0], 1'b0};
                        end
                        state <= TRANSFER;
                    end
                end

                TRANSFER: begin
                    if (div_cnt < clk_div) begin
                        div_cnt <= div_cnt + 16'd1;
                    end else begin
                        div_cnt <= 16'd0;
                        if (half_bit_cnt < 5'd16) begin
                            sclk_reg <= ~sclk_reg;

                            if (half_bit_cnt[0] == 1'b0) begin
                                // LEADING EDGE
                                if (!cpha) begin
                                    rx_shift <= {rx_shift[6:0], miso};
                                end else begin
                                    mosi     <= tx_shift[7];
                                    tx_shift <= {tx_shift[6:0], 1'b0};
                                end
                            end else begin
                                
                                if (!cpha) begin
                                    if (half_bit_cnt < 5'd15) begin
                                        mosi     <= tx_shift[7];
                                        tx_shift <= {tx_shift[6:0], 1'b0};
                                    end
                                end else begin
                                    rx_shift <= {rx_shift[6:0], miso};
                                end
                            end
                            half_bit_cnt <= half_bit_cnt + 5'd1;
                        end else begin
                            state <= FINISH;
                        end
                    end
                end

                FINISH: begin
                    sclk_reg <= cpol;
                    if (cs_auto)
                        cs_n <= 1'b1;
                    busy     <= 1'b0;
                    done     <= 1'b1;
                    rx_data  <= rx_shift;
                    state    <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end
endmodule


module apb_spi_bridge (
    // APB Slave Interface
    input  logic        PCLK,
    input  logic        PRESETn,
    input  logic        PSEL,
    input  logic        PENABLE,
    input  logic        PWRITE,
    input  logic [7:0]  PADDR,
    input  logic [31:0] PWDATA,
    output logic [31:0] PRDATA,
    output logic        PREADY,
    output logic        PSLVERR,

    
    output logic        SCLK,
    output logic        MOSI,
    input  logic        MISO,
    output logic        CS_n
);

   
    assign PREADY  = 1'b1;
    assign PSLVERR = 1'b0;

   
    logic        reg_en;
    logic        reg_cpol;
    logic        reg_cpha;
    logic        reg_start;
    logic        reg_cs_auto;
    logic        reg_done_sticky;
    logic [7:0]  reg_tx_data;
    logic [15:0] reg_clk_div;

   
    logic [7:0]  core_rx_data;
    logic        core_busy;
    logic        core_done;

    wire apb_write_en = PSEL && PENABLE && PWRITE;
    wire apb_read_en  = PSEL && PENABLE && !PWRITE;

   
    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            reg_en          <= 1'b0;
            reg_cpol        <= 1'b0;
            reg_cpha        <= 1'b0;
            reg_start       <= 1'b0;
            reg_cs_auto     <= 1'b1;
            reg_done_sticky <= 1'b0;
            reg_tx_data     <= 8'd0;
            reg_clk_div     <= 16'd2;
        end else begin
            reg_start <= 1'b0; 

            if (core_done)
                reg_done_sticky <= 1'b1;

           
            if (apb_read_en && (PADDR == 8'h04))
                reg_done_sticky <= 1'b0;

            if (apb_write_en) begin
                case (PADDR)
                    8'h00: begin
                        reg_en      <= PWDATA[0];
                        reg_cpol    <= PWDATA[1];
                        reg_cpha    <= PWDATA[2];
                        reg_cs_auto <= PWDATA[4];
                        if (PWDATA[3] && PWDATA[0] && !core_busy) begin
                            reg_start       <= 1'b1;
                            reg_done_sticky <= 1'b0;
                        end
                    end
                    8'h08: reg_tx_data <= PWDATA[7:0];
                    8'h10: reg_clk_div <= PWDATA[15:0];
                    default: ;
                endcase
            end
        end
    end

    always_comb begin
        PRDATA = 32'd0;
        if (PSEL && !PWRITE) begin
            case (PADDR)
                8'h00: PRDATA = {27'd0, reg_cs_auto, 1'b0, reg_cpha, reg_cpol, reg_en};
                8'h04: PRDATA = {30'd0, reg_done_sticky, core_busy};
                8'h08: PRDATA = {24'd0, reg_tx_data};
                8'h0C: PRDATA = {24'd0, core_rx_data};
                8'h10: PRDATA = {16'd0, reg_clk_div};
                default: PRDATA = 32'd0;
            endcase
        end
    end

    
    spi_master_core u_spi_core (
        .clk     (PCLK),
        .rst_n   (PRESETn),
        .start   (reg_start),
        .cpol    (reg_cpol),
        .cpha    (reg_cpha),
        .cs_auto (reg_cs_auto),
        .clk_div (reg_clk_div),
        .tx_data (reg_tx_data),
        .rx_data (core_rx_data),
        .busy    (core_busy),
        .done    (core_done),
        .sclk    (SCLK),
        .mosi    (MOSI),
        .miso    (MISO),
        .cs_n    (CS_n)
    );

endmodule
