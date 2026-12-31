// The CV32E40P worker image (build/cv32_worker.bin, its ITCM contents from
// 0x3000_0000 on) as read-only data of a PicoRV32 program: the host copies
// it into the ITCM through the crossbar.
   .section .rodata.cv32_image, "a"
   .balign 4
   .global cv32_image, cv32_image_end
cv32_image:
   .incbin CV32_IMAGE
   .balign 4
cv32_image_end:
