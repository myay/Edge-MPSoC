// ============================================================================
// Class: npu_workload
// Used by npu_job_seq
// A random but legal NPU job: source and destination buffer in the data SRAM,
// length in bytes, and the input data. randomize() picks addresses, length
// and data pattern under the constraints below; post_randomize() then
// generates the input words.
// ============================================================================
typedef enum { PAT_RANDOM, PAT_ZERO, PAT_ONES, PAT_INCR, PAT_ALT } npu_pattern_e;

class npu_workload extends uvm_sequence_item;
   `uvm_object_utils(npu_workload)

   // data SRAM: 8 KiB physical at 0x1000_0000 (the window is larger, but aliases)
   localparam bit [31:0] MEM_BASE = 32'h1000_0000;
   localparam bit [31:0] MEM_SIZE = 32'h0000_2000;
   localparam bit [31:0] MEM_END  = MEM_BASE + MEM_SIZE;   // first byte after the SRAM

   rand bit [31:0]	 src_addr;   // read DMA source
   rand bit [31:0]	 dst_addr;   // write DMA destination
   rand bit [31:0]	 len;        // bytes, same for both DMAs (stub: out = in)
   rand npu_pattern_e pattern;

   logic [63:0]		 data[$];          // input words, one per read beat

   // ---- constraints ----
   // the DMAs run with unaligned transfers disabled: 8-byte aligned buffers
   constraint c_align { src_addr[2:0] == 3'b000; dst_addr[2:0] == 3'b000; }

   // lengths of all classes: below one beat, one burst (<= 128 B), several
   // bursts; any value, so that partial last beats are tested as well
   constraint c_len {
      len inside {[1:2048]};
      len dist { [1:8] :/ 1, [9:128] :/ 2, [129:1024] :/ 2, [1025:2048] :/ 1 };
   }

   // both buffers inside the physical SRAM (bounding the start address first
   // also rules out a 32-bit wrap-around of addr + len)
   constraint c_mem {
      src_addr inside {[MEM_BASE : MEM_END - 8]};
      dst_addr inside {[MEM_BASE : MEM_END - 8]};
      src_addr + len <= MEM_END;
      dst_addr + len <= MEM_END;
   }

   // buffers must not overlap (+8: the read DMA reads the whole last beat)
   constraint c_no_overlap {
      (src_addr + len + 8 <= dst_addr) || (dst_addr + len + 8 <= src_addr);
   }

   constraint c_pattern {
      pattern dist { PAT_RANDOM := 4, PAT_ZERO := 1, PAT_ONES := 1, PAT_INCR := 1, PAT_ALT := 1 };
   }

   function new(string name = "npu_workload");
      super.new(name);
   endfunction

   function int unsigned num_words();
      return (len + 7) / 8;
   endfunction

   // generate the input words for the chosen pattern
   function void post_randomize();
      data.delete();
      for (int unsigned i = 0; i < num_words(); i++) begin
         case (pattern)
           PAT_ZERO: data.push_back(64'h0);
           PAT_ONES: data.push_back('1);                          // +1 overflows to 0
           PAT_INCR: data.push_back({32'(2*i + 1), 32'(2*i)});
           PAT_ALT:  data.push_back(i[0] ? 64'h5555_5555_5555_5555 : 64'hAAAA_AAAA_AAAA_AAAA);
           default:  data.push_back({$urandom(), $urandom()});
         endcase
      end
   endfunction

   virtual function string convert2string();
      return $sformatf("src=0x%08h dst=0x%08h len=%0d (%0d words) pattern=%s",
                       src_addr, dst_addr, len, num_words(), pattern.name());
   endfunction
endclass
