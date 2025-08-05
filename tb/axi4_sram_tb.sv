`timescale 1ns / 1ps

`include "sram_define.sv"
`include "axi4_define.svh"

// `define TEST_BPL
`define TEST_FSM

module sram_tb_simple;

  // --- 时钟和复位 ---
  parameter CLK_PERIOD = 10;
  logic aclk;
  logic aresetn;

  // 时钟生成
  initial begin
    aclk = 0;
    forever #(CLK_PERIOD / 2) aclk = ~aclk;
  end

  // 复位生成
  initial begin
    aresetn = 0;
    repeat(5) @(posedge aclk);
    aresetn = 1;
    $display("INFO: Reset released at time %0t", $time);
  end

  // --- 接口例化 ---
  axi4_if axi4_bus(aclk, aresetn);

  // --- DUT 例化 ---
`ifdef TEST_BPL
  `include "axi4_sram_bpl.sv"
  `include "mem_ctrl.sv"
  // `include "addr_ctrl.sv"

  axi4_sram_bpl dut (
    .axi4(axi4_bus.slave)
  );
  initial $display("INFO: Testing axi4_sram_bpl");
`elsif TEST_FSM
  `include "axi4_sram_fsm.sv"
  `include "addr_gen.sv"

  axi4_sram_fsm dut (
    .axi4(axi4_bus.slave)
  );
  initial $display("INFO: Testing axi4_sram_fsm");
`endif

  // --- AXI 读写 ---
  task reset_bus();
    @(posedge aclk);
    axi4_bus.awvalid <= 0;
    axi4_bus.awaddr  <= '0;
    axi4_bus.awlen   <= '0;
    axi4_bus.awsize  <= '0;
    axi4_bus.awburst <= '0;
    axi4_bus.wvalid  <= 0;
    axi4_bus.wdata   <= '0;
    axi4_bus.wstrb   <= '0;
    axi4_bus.wlast   <= 0;
    axi4_bus.arvalid <= 0;
    axi4_bus.araddr  <= '0;
    axi4_bus.arlen   <= '0;
    axi4_bus.arsize  <= '0;
    axi4_bus.arburst <= '0;
    axi4_bus.rready  <= 0;
    axi4_bus.bready  <= 0;
    $display("INFO: AXI Master signals have been reset.");
  endtask

  task write_single_32bit(input [`AXI4_ADDR_WIDTH-1:0] addr, input [`AXI4_DATA_WIDTH-1:0] data);
    begin
      $display("INFO: Starting single write to Addr=0x%h, Data=0x%h", addr, data);

      // --- 写地址通道 (AW Channel) ---
      @(posedge aclk);
      axi4_bus.awvalid <= 1;
      axi4_bus.awaddr  <= addr;
      axi4_bus.awlen   <= 0;          // 单次传输
      axi4_bus.awsize  <= 3'b010;     // 4字节
      axi4_bus.awburst <= 2'b01;     // INCR

      do @(posedge aclk); while (!axi4_bus.awready);
      axi4_bus.awvalid <= 0;

      // --- 写数据通道 (W Channel) ---
      axi4_bus.wvalid <= 1;
      axi4_bus.wdata  <= addr[2] == 1'b0 ? data[31:0] : {data[31:0], 32'h0};
      axi4_bus.wstrb  <= addr[2] == 1'b0 ? 8'h0f : 8'hf0;
      axi4_bus.wlast  <= 1;

      // 等待从机在时钟上升沿接收数据 (wready=1)
      do @(posedge aclk); while (!axi4_bus.wready);
      axi4_bus.wvalid <= 0;

      // --- 写响应通道 (B Channel) ---
      axi4_bus.bready <= 1;

      // 等待从机发出写响应 (bvalid=1)
      do @(posedge aclk); while (!axi4_bus.bvalid);

      assert(axi4_bus.bresp == 2'b00) else $error("Write failed with Bresp = %b", axi4_bus.bresp);

      axi4_bus.bready <= 0;
    end
  endtask

  task read_single_32bit(input [`AXI4_ADDR_WIDTH-1:0] addr, output logic [`AXI4_DATA_WIDTH-1:0] read_data);
    begin
      $display("INFO: Starting single read from Addr=0x%h", addr);

      // --- 读地址通道 (AR Channel) ---
      @(posedge aclk);
      axi4_bus.arvalid <= 1;
      axi4_bus.araddr  <= addr;
      axi4_bus.arlen   <= 0;
      axi4_bus.arsize  <= 3'b010;
      axi4_bus.arburst <= 2'b01;

      // 等待从机在时钟上升沿接收地址 (arready=1)
      do @(posedge aclk); while (!axi4_bus.arready);
      axi4_bus.arvalid <= 0;

      // --- 读数据通道 (R Channel) ---
      axi4_bus.rready <= 1;
      do @(posedge aclk); while (!axi4_bus.rvalid);

      read_data = axi4_bus.rdata;

      $display("INFO: Read from Addr=0x%h, Got Data=0x%h", addr, read_data);
      assert(axi4_bus.rresp == 2'b00) else $error("Read failed with Rresp = %b", axi4_bus.rresp);

      axi4_bus.rready <= 0;

      read_data = (addr[2] == 1'b0) ? read_data[31:0] : read_data[63:32];
    end
  endtask

  task read_burst_32bit(
    input  [`AXI4_ADDR_WIDTH-1:0]        addr,
    output logic [`AXI4_DATA_WIDTH-1:0] read_data [0:3]
  );
    localparam BURST_LEN = 4;
    begin
      $display("INFO: Starting AXI burst read from 0x%h, length=%0d.", addr, BURST_LEN);

      // --- 读地址通道 (AR Channel) ---
      @(posedge aclk);
      axi4_bus.arvalid <= 1;
      axi4_bus.araddr  <= addr;
      axi4_bus.arlen   <= BURST_LEN - 1; // arlen = 突发长度 - 1
      axi4_bus.arsize  <= 3'b010;        // 4 字节
      axi4_bus.arburst <= 2'b01;         // INCR

      do @(posedge aclk); while (!axi4_bus.arready);
      axi4_bus.arvalid <= 0;

      // --- 读数据通道 (R Channel) ---
      axi4_bus.rready <= 1; // 准备好接收所有数据

      for (int i = 0; i < BURST_LEN; i++) begin
        do @(posedge aclk); while (!axi4_bus.rvalid);

        read_data[i] = axi4_bus.rdata;
        $display("INFO: Burst Read [%0d/%0d]: Addr=0x%h, Data=0x%h", i+1, BURST_LEN, addr + i*4, axi4_bus.rdata);
        read_data[i] = (i[0] == 1'b0) ? read_data[i][31:0] : read_data[i][63:32];

        // 检查响应
        assert(axi4_bus.rresp == 2'b00) else $error("Read failed on beat %0d with Rresp = %b", i, axi4_bus.rresp);

        // 检查 rlast
        if (i == BURST_LEN - 1) begin
          assert(axi4_bus.rlast) else $error("RLAST was not asserted on the last beat!");
        end
      end

      axi4_bus.rready <= 0;
    end
  endtask

  // --- 测试序列 ---
  initial begin
    reg [`AXI4_DATA_WIDTH-1:0] read_data;          // 用于存放单次读取的数据
    reg [`AXI4_DATA_WIDTH-1:0] burst_data_expected [0:3]; // 存放突发写入的期望数据
    reg [`AXI4_DATA_WIDTH-1:0] burst_data_read [0:3];     // 存放突发读出的数据
    integer error_count = 0;
    integer i;

    $display("INFO: Test starting...");
    wait(aresetn === 1);
    reset_bus();
    @(posedge aclk);

    $display("INFO: --- Running Single Read/Write Test ---");
    $display("INFO: Writing 0xCAFEBABE to address 0x00002000");
    write_single_32bit(32'h0000_1000, 32'hCAFE_BABE);
    $display("INFO: Reading from address 0x00002000");
    read_single_32bit(32'h0000_1000, read_data);
    if (read_data == 32'hCAFE_BABE) begin
      $display("SUCCESS: Single read data matches expected value (0x%h).", read_data);
    end else begin
      $error("FAILURE: Single read data mismatch! Expected: 0x%h, Got: 0x%h", 32'hCAFE_BABE, read_data);
      error_count = error_count + 1;
    end

    repeat(5) @(posedge aclk);

    $display("INFO: --- Running Burst Read/Write Test ---");
    burst_data_expected[0] = 32'h1111_AAAA;
    burst_data_expected[1] = 32'h2222_BBBB;
    burst_data_expected[2] = 32'h3333_CCCC;
    burst_data_expected[3] = 32'h4444_DDDD;

    for (i = 0; i < 4; i = i + 1) begin
      $display("INFO: Writing 0x%h to address 0x%h", burst_data_expected[i], 32'h0000_8000 + i*4);
      write_single_32bit(32'h0000_2000 + i*4, burst_data_expected[i]);
    end

    $display("INFO: Performing burst read from address 0x00008000");
    read_burst_32bit(32'h0000_2000, burst_data_read);

    for (i = 0; i < 4; i = i + 1) begin
      if (burst_data_read[i] == burst_data_expected[i]) begin
        $display("SUCCESS: Burst data[%0d] matches (0x%h).", i, burst_data_read[i]);
      end else begin
        $error("FAILURE: Burst data[%0d] mismatch! Expected: 0x%h, Got: 0x%h", i, burst_data_expected[i], burst_data_read[i]);
        error_count = error_count + 1;
      end
    end

    repeat(5) @(posedge aclk);

    $display("INFO: --- Running Address Boundary/Decoding Test ---");
    $display("INFO: Writing to three distinct memory blocks...");
    write_single_32bit(32'h0000_100C, 32'h100C_100C); // 写入 0x1000 块
    write_single_32bit(32'h0000_200C, 32'h201C_201C); // 写入 0x2000 块
    write_single_32bit(32'h0000_300C, 32'h302C_302C); // 写入 0x3000 块

    // 依次读回并验证，以确保它们没有相互干扰
    $display("INFO: Verifying data in the three blocks...");
    read_single_32bit(32'h0000_100C, read_data);
    if (read_data == 32'h100C_100C) begin
      $display("SUCCESS: Data at 0x100C is correct (0x%h).", read_data);
    end else begin
      $error("FAILURE: Address decoding error? Data at 0x100C is wrong. Expected: 0x%h, Got: 0x%h", 32'h100C_100C, read_data);
      error_count = error_count + 1;
    end

    read_single_32bit(32'h0000_200C, read_data);
    if (read_data == 32'h201C_201C) begin
      $display("SUCCESS: Data at 0x200C is correct (0x%h).", read_data);
    end else begin
      $error("FAILURE: Address decoding error? Data at 0x200C is wrong. Expected: 0x%h, Got: 0x%h", 32'h201C_201C, read_data);
      error_count = error_count + 1;
    end

    read_single_32bit(32'h0000_300C, read_data);
    if (read_data == 32'h302C_302C) begin
      $display("SUCCESS: Data at 0x300C is correct (0x%h).", read_data);
    end else begin
      $error("FAILURE: Address decoding error? Data at 0x300C is wrong. Expected: 0x%h, Got: 0x%h", 32'h302C_302C, read_data);
      error_count = error_count + 1;
    end

    repeat(10) @(posedge aclk);

    if (error_count == 0) begin
      $display("========================================");
      $display("=           ALL TESTS PASSED           =");
      $display("========================================");
    end else begin
      $display("========================================");
      $display("=          TESTS FAILED (%0d errors)     =", error_count);
      $display("========================================");
    end
    $stop;
  end

endmodule
