// ============================================================================
// Class: npu_ref_model (base class)
// Reference model of the accelerator in the NPU wrapper.
// predict() gets the words read by the read DMA (in address order) and
// returns the words the write DMA is expected to write (in address order).
// Each accelerator gets its own subclass; the test selects it with a
// factory override. This base class has no model and stops the test.
// ============================================================================
typedef logic [63:0] npu_words_t[$];

class npu_ref_model extends uvm_object;
   `uvm_object_utils(npu_ref_model)

   function new(string name = "npu_ref_model");
      super.new(name);
   endfunction

   // job: register values (job.regs) for accelerators with configuration
   // in : one word per read beat, in address order
   // ret: one word per expected write beat, in address order
   virtual function npu_words_t predict(npu_job job, npu_words_t in);
      npu_words_t out;
      `uvm_fatal("REF_MODEL", "npu_ref_model is a base class: set a factory override with the model of your accelerator")
      return out;
   endfunction
endclass
