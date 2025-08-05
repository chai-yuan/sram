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
  task write_single(input [`AXI4_ADDR_WIDTH-1:0] addr, input [`AXI4_DATA_WIDTH-1:0] data);
    begin
      @(posedge aclk);
      // 通过接口名.信号名的方式驱动
      axi4_bus.awvalid <= 1;
      axi4_bus.awaddr  <= addr;
      axi4_bus.awlen   <= 0;
      axi4_bus.awsize  <= 3'b010;
      axi4_bus.awburst <= 2'b01;

      wait(axi4_bus.awready);
      @(posedge aclk);
      axi4_bus.awvalid <= 0;

      axi4_bus.wvalid <= 1;
      axi4_bus.wdata  <= addr[2] == 1'b0 ? data[31:0] : {data[31:0], 32'h0};
      axi4_bus.wstrb  <= addr[2] == 1'b0 ? 8'h0f : 8'hf0;
      axi4_bus.wlast  <= 1;

      wait(axi4_bus.wready);
      @(posedge aclk);
      axi4_bus.wvalid <= 0;

      axi4_bus.bready <= 1;
      wait(axi4_bus.bvalid);
      @(posedge aclk);
      axi4_bus.bready <= 0;
      $display("INFO: Write to 0x%h completed.", addr);
    end
  endtask

  task read_single(input [`AXI4_ADDR_WIDTH-1:0] addr, output logic [`AXI4_DATA_WIDTH-1:0] read_data);
    begin
      @(posedge aclk);
      axi4_bus.arvalid <= 1;
      axi4_bus.araddr  <= addr;
      axi4_bus.arlen   <= 0;
      axi4_bus.arsize  <= 3'b010;
      axi4_bus.arburst <= 2'b01;

      wait(axi4_bus.arready);
      @(posedge aclk);
      axi4_bus.arvalid <= 0;

      axi4_bus.rready <= 1;
      wait(axi4_bus.rvalid);
      read_data = axi4_bus.rdata;
      @(posedge aclk);
      axi4_bus.rready <= 0;
      $display("INFO: Read from 0x%h completed.", addr);
    end
  endtask

  //   AXI 顺序突发读任务 (4次 x 32位)
  //   addr: 突发传输的起始地址
  //   read_data: 用于存储读回的4个数据字的数组
  task read_burst(
    input  [`AXI4_ADDR_WIDTH-1:0]        addr,
    output logic [`AXI4_DATA_WIDTH-1:0] read_data [0:3]
  );
    localparam BURST_LEN = 4;

    begin
      $display("INFO: Starting AXI burst read from 0x%h, length=%0d.", addr, BURST_LEN);

      @(posedge aclk);
      axi4_bus.arvalid <= 1;
      axi4_bus.araddr  <= addr;
      axi4_bus.arlen   <= BURST_LEN - 1; // 突发长度为4, arlen = 4-1 = 3
      axi4_bus.arsize  <= 3'b010;        // 每次传输 2^2 = 4 字节 (32位)
      axi4_bus.arburst <= 2'b01;         // INCR, 递增突发

      wait(axi4_bus.arready);
      @(posedge aclk);
      axi4_bus.arvalid <= 0; // 地址握手完成，撤销arvalid

      //    准备好接收所有数据
      axi4_bus.rready <= 1;

      // 使用循环接收4个数据
      for (int i = 0; i < BURST_LEN; i++) begin
        // 等待从机数据有效
        wait(axi4_bus.rvalid);

        // 在 rvalid 和 rready 都为高的时钟边沿，数据有效，进行采样
        read_data[i] = axi4_bus.rdata;
        $display("INFO: Burst Read [%0d/%0d]: Addr=0x%h, Data=0x%h", i+1, BURST_LEN, addr + i*4, axi4_bus.rdata);

        // 在这里增加对 rlast 的检查，以提高测试的完备性
        if (i == BURST_LEN - 1) begin
          assert(axi4_bus.rlast) else $error("RLAST was not asserted on the last beat!");
        end

        @(posedge aclk);
      end

      // 所有数据接收完毕，撤销 rready
      axi4_bus.rready <= 0;

      $display("INFO: AXI burst read from 0x%h completed.", addr);
    end
  endtask

  // --- 测试序列 ---
  initial begin
    reg [`AXI4_DATA_WIDTH-1:0] read_val;
    reg [`AXI4_DATA_WIDTH-1:0] burst_read_val [0:3];

    // 等待复位结束
    wait(aresetn === 1);

    write_single(32'h0000_1000, 32'hDEAD_1111);
    write_single(32'h0000_1004, 32'hDEAD_2222);
    write_single(32'h0000_1008, 32'hDEAD_3333);
    write_single(32'h0000_100c, 32'hDEAD_4444);

    read_single(32'h0000_1000, read_val);
    read_single(32'h0000_1004, read_val);
    read_single(32'h0000_1008, read_val);
    read_single(32'h0000_100c, read_val);

    read_burst(32'h0000_1000, burst_read_val);

    repeat(10) @(posedge aclk);
    $stop;
  end

endmodule
