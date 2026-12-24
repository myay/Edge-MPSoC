// Connects a PULP AXI request/response struct pair to an axi_mon_if.
// REQ and RESP are hierarchical paths, e.g. i_soc.i_npu_top.mst_req_o.
`define AXI_MON_CONNECT(VIF, REQ, RESP) \
assign VIF.aw_valid = REQ.aw_valid;       \
assign VIF.aw_ready = RESP.aw_ready;      \
assign VIF.aw_id    = 8'(REQ.aw.id);      \
assign VIF.aw_addr  = REQ.aw.addr;        \
assign VIF.aw_len   = REQ.aw.len;         \
assign VIF.aw_size  = REQ.aw.size;        \
assign VIF.aw_burst = REQ.aw.burst;       \
assign VIF.w_valid  = REQ.w_valid;        \
assign VIF.w_ready  = RESP.w_ready;       \
assign VIF.w_last   = REQ.w.last;         \
assign VIF.w_data   = REQ.w.data;         \
assign VIF.w_strb   = REQ.w.strb;         \
assign VIF.b_valid  = RESP.b_valid;       \
assign VIF.b_ready  = REQ.b_ready;        \
assign VIF.b_id     = 8'(RESP.b.id);      \
assign VIF.b_resp   = RESP.b.resp;        \
assign VIF.ar_valid = REQ.ar_valid;       \
assign VIF.ar_ready = RESP.ar_ready;       \
assign VIF.ar_id    = 8'(REQ.ar.id);      \
assign VIF.ar_addr  = REQ.ar.addr;        \
assign VIF.ar_len   = REQ.ar.len;         \
assign VIF.ar_size  = REQ.ar.size;        \
assign VIF.ar_burst = REQ.ar.burst;       \
assign VIF.r_valid  = RESP.r_valid;       \
assign VIF.r_ready  = REQ.r_ready;        \
assign VIF.r_last   = RESP.r.last;        \
assign VIF.r_id     = 8'(RESP.r.id);      \
assign VIF.r_data   = RESP.r.data;        \
assign VIF.r_resp   = RESP.r.resp;
