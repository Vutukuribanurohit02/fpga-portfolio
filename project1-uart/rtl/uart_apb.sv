module uart_apb #(
    parameter int ADDR_WIDTH  = 5,
    parameter int FIFO_DEPTH  = 16,
    parameter int DEFAULT_DIV = 54
)(
    input  logic                  PCLK,
    input  logic                  PRESETn,
    input  logic [ADDR_WIDTH-1:0] PADDR,
    input  logic                  PWRITE,
    input  logic                  PSEL,
    input  logic                  PENABLE,
    input  logic [31:0]           PWDATA,
    output logic [31:0]           PRDATA,
    output logic                  PREADY,
    output logic                  tx,
    input  logic                  rx,
    output logic                  irq
);

    // ---- Register map (v2: 5-bit offsets) ----
    localparam logic [4:0] ADDR_TXDATA  = 5'h00;
    localparam logic [4:0] ADDR_RXDATA  = 5'h04;
    localparam logic [4:0] ADDR_STATUS  = 5'h08;
    localparam logic [4:0] ADDR_BAUDDIV = 5'h0C;
    localparam logic [4:0] ADDR_CTRL    = 5'h10;
    localparam logic [4:0] ADDR_ID      = 5'h14;
    localparam logic [31:0] ID_VALUE    = 32'h5541_0002;   // "UA" v2

    // ---- Internal registers ----
    logic [7:0]  tx_data_reg;
    logic [7:0]  rx_data_reg;
    logic        tx_busy;
    logic        rx_valid;
    logic [15:0] baud_div;
    logic [3:0]  ctrl_lo;        // [0] RX_IE [1] TX_IE [2] ERR_IE [3] LOOPBACK
    logic [4:0]  ctrl_thresh;    // RX_THRESH

    logic        apb_write;
    logic        apb_read;
    logic        start_tx;
    logic        baud_tick;

    assign apb_write = PSEL && PENABLE && PWRITE;
    assign apb_read  = PSEL && PENABLE && !PWRITE;
    assign PREADY    = 1'b1;     // no wait states
    assign irq       = 1'b0;     // Stage 4

    // ---- Write logic ----
    always_ff @(posedge PCLK or negedge PRESETn) begin
        if (!PRESETn) begin
            tx_data_reg <= 8'h0;
            baud_div    <= 16'(DEFAULT_DIV);
            ctrl_lo     <= 4'h0;
            ctrl_thresh <= 5'h0;
            start_tx    <= 1'b0;
        end else begin
            start_tx <= 1'b0;
            if (apb_write) begin
                case (PADDR)
                    ADDR_TXDATA: begin
                        tx_data_reg <= PWDATA[7:0];
                        start_tx    <= 1'b1;       // Stage 2: becomes a TX FIFO push
                    end
                    ADDR_BAUDDIV: baud_div <= PWDATA[15:0];
                    ADDR_CTRL: begin
                        ctrl_lo     <= PWDATA[3:0];
                        ctrl_thresh <= PWDATA[12:8];
                    end
                    default: ;                     // RXDATA, STATUS, ID: no write effect (yet)
                endcase
            end
        end
    end

    // ---- Read logic ----
    always_comb begin
        PRDATA = 32'h0;
        if (apb_read) begin
            case (PADDR)
                ADDR_TXDATA:  PRDATA = 32'h0;
                ADDR_RXDATA:  PRDATA = {24'h0, rx_data_reg};          // Stage 2: FIFO pop
                ADDR_STATUS:  PRDATA = {28'h0, !tx_busy, 1'b0, rx_valid, tx_busy};
                ADDR_BAUDDIV: PRDATA = {16'h0, baud_div};
                ADDR_CTRL:    PRDATA = {19'h0, ctrl_thresh, 4'h0, ctrl_lo};
                ADDR_ID:      PRDATA = ID_VALUE;
                default:      PRDATA = 32'h0;
            endcase
        end
    end

    // ---- Baud rate generator ----
    baud_gen u_baud_gen (
        .clk       (PCLK),
        .rst_n     (PRESETn),
        .div       (baud_div),
        .baud_tick (baud_tick)
    );

    // ---- UART TX core ----
    uart_tx u_uart_tx (
        .clk       (PCLK),
        .rst_n     (PRESETn),
        .baud_tick (baud_tick),
        .tx_data   (tx_data_reg),
        .start_tx  (start_tx),
        .tx        (tx),
        .tx_busy   (tx_busy)
    );

    // ---- UART RX core ----
    uart_rx u_uart_rx (
        .clk       (PCLK),
        .rst_n     (PRESETn),
        .baud_tick (baud_tick),
        .rx        (rx),
        .rx_data   (rx_data_reg),
        .rx_valid  (rx_valid)
    );

endmodule
