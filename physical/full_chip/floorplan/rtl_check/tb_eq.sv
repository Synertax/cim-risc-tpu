`timescale 1ns/1ps
// Old and new cim_sram_array side by side with random commands: every output in every cycle, apart from data nobody reads
module tb_eq; import cim_isa_pkg::*;
  logic clk=0, rst_n=1; always #5 clk=~clk;
  logic cv,ca,cq,dv,rr; logic [2:0] co,cb,dop,db; logic [3:0] crw,cc,dr,rc; logic [1:0] cg,dg; logic [31:0] cw,cfg,dw;
  logic g[2],bs[2],dn[2],rg[2]; logic [2:0] ab[2]; logic [31:0] rd[2],rs[2];
`define P(i) .clk,.rst_n,.cmd_valid(cv),.cmd_op(co),.cmd_bank(cb),.cmd_row(crw),.cmd_grp(cg),.cmd_col(cc),.cmd_accum(ca),.cmd_rd_quant(cq),.cmd_wdata(cw),.cfg_reg(cfg),\
   .dma_cmd_valid(dv),.dma_cmd_op(dop),.dma_cmd_bank(db),.dma_cmd_row(dr),.dma_cmd_grp(dg),.dma_cmd_wdata(dw),.dma_cmd_gnt(g[i]),.cim_active_bank(ab[i]),.cim_busy(bs[i]),.cim_done(dn[i]),.rd_data(rd[i]),.res_req(rr),.res_col(rc),.res_gnt(rg[i]),.res_data(rs[i])
  cim_sram_array_old o(`P(0)); cim_sram_array n(`P(1));
  int err=0, macs=0, rds=0, tight=0, ress=0, dmab=0; logic lw=0;
  initial begin #1 rst_n=0;
    {cv,dv,rr}=0; cfg=0; co=0;dop=0; {cb,crw,cg,cc,ca,cq,cw,db,dr,dg,dw,rc}='0; repeat(4) @(negedge clk); rst_n=1;
    for (int t=0;t<150000;t++) begin @(negedge clk);
      // few banks and rows, so that writes and products meet
      cv=($urandom%3)!=0; case($urandom%8) 0,1:co=CIM_LDW; 2,3:co=CIM_LDA; 4,5:co=CIM_MAC; default:co=CIM_RD; endcase
      cb=$urandom%2; crw=$urandom; cg=$urandom; cc=$urandom; ca=$urandom; cq=$urandom; cw=($urandom%4)?$urandom:0;
      if (!bs[0] && $urandom%16==0) cfg={$urandom}&32'h7ff & (($urandom%2)?32'h720:32'h73f);
      dv=$urandom; dop=($urandom%3)?CIM_LDW:CIM_LDA; db=$urandom%3; dr=$urandom; dg=$urandom; dw=$urandom; rr=$urandom; rc=$urandom;
      #4; if (g[0]!==g[1]||bs[0]!==bs[1]||dn[0]!==dn[1]||rg[0]!==rg[1]||ab[0]!==ab[1]) err++;
      if (cv&&co==CIM_RD) begin rds++; if (rd[0]!==rd[1]) err++; end
      if (rg[0]) begin ress++; if (rs[0]!==rs[1]) err++; end
      if (cv&&co==CIM_MAC&&!bs[0]) begin macs++; if(lw) tight++; end
      if (bs[0]&&dv&&g[0]) dmab++;
      lw=(cv&&!bs[0]&&(co==CIM_LDW||co==CIM_LDA))||(dv&&g[0]);
    end
    $display("EQ %s: errors %0d, products %0d (%0d right after a write), reads %0d, result reads %0d, DMA writes during products %0d", err?"FAILED":"PASSED",err,macs,tight,rds,ress,dmab); $finish; end
endmodule
