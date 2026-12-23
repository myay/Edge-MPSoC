// ============================================================================
// Class: npu_stub_ref_model
// Reference model of the stub accelerator: adds 1 to each 32-bit half of
// every word (modulo 2^32). The output has as many words as the input.
// ============================================================================
class npu_stub_ref_model extends npu_ref_model;
   `uvm_object_utils(npu_stub_ref_model)

   function new(string name = "npu_stub_ref_model");
      super.new(name);
   endfunction

   virtual function npu_words_t predict(npu_job job, npu_words_t in);
      npu_words_t out;
      foreach (in[i]) begin
         logic [63:0] w = in[i];
         out.push_back({w[63:32] + 32'd1, w[31:0] + 32'd1});
      end
      return out;
   endfunction
endclass
