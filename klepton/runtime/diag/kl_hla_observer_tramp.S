// Normal-call forwarding only, adapted from kl_gl_trace.S in this MIT tree.
// Entry counters never change input/pose or dereference the guest object.
// Save x8 as well: matrix-returning methods use its hidden result pointer.
.text
.align 4

.globl _kl_hla_observer_tramp
_kl_hla_observer_tramp:
    // Open a 224-byte frame: 16 for fp/lr, 80 for x0-x8 and x16, 128 for q0-q7.
    stp     x29, x30, [sp, #-224]!
    mov     x29, sp

    stp     x0,  x1,  [sp, #16]
    stp     x2,  x3,  [sp, #32]
    stp     x4,  x5,  [sp, #48]
    stp     x6,  x7,  [sp, #64]
    stp     x8,  x16, [sp, #80]
    stp     q0,  q1,  [sp, #96]
    stp     q2,  q3,  [sp, #128]
    stp     q4,  q5,  [sp, #160]
    stp     q6,  q7,  [sp, #192]

    mov     x0, x16                  // stable route descriptor
    ldr     x1, [sp, #16]             // original x0 (opaque, not dereferenced)
    bl      _kl_hla_observer_record

    ldp     q6,  q7,  [sp, #192]
    ldp     q4,  q5,  [sp, #160]
    ldp     q2,  q3,  [sp, #128]
    ldp     q0,  q1,  [sp, #96]
    ldp     x8,  x16, [sp, #80]
    ldp     x6,  x7,  [sp, #64]
    ldp     x4,  x5,  [sp, #48]
    ldp     x2,  x3,  [sp, #32]
    ldp     x0,  x1,  [sp, #16]

    ldr     x17, [x16, #8]           // descriptor->real
    ldp     x29, x30, [sp], #224     // close the frame BEFORE branching, so the
                                     // real function sees the guest's own sp and
                                     // finds its stack arguments where it left them
    br      x17

// Dedicated post-call observer for the exactly qualified slide slot.
// Inspected caller supplies x0/x1/x2/w3, with no stack arguments. This is
// a normal call, never a guessed C++ prototype. x16 is the signed-cell route.
// The original executes exactly once. Only w0 and original w3 are observed.
// All post-call GP/SIMD/FP status is restored, including caller-saved state;
// x18 is never touched. Per-call stack storage supports nested gate calls.
.align 4
.globl _kl_hla_observer_slide_tramp
_kl_hla_observer_slide_tramp:
    // This frame remains present during the original call. Describe it for
    // native unwinding; the older entry-only frame is gone before forwarding.
    // Guest GNU unwind registration is a separate runtime integration contract.
    .cfi_startproc
    sub sp, sp, #832
    .cfi_def_cfa_offset 832
    stp x29, x30, [sp]
    .cfi_offset w29, -832
    .cfi_offset w30, -824
    mov x29, sp
    .cfi_def_cfa_register w29
    stp x16, x3, [sp, #16]
    ldr x17, [x16, #8]
    blr x17
    stp x0, x1, [sp, #64]
    stp x2, x3, [sp, #80]
    stp x4, x5, [sp, #96]
    stp x6, x7, [sp, #112]
    stp x8, x9, [sp, #128]
    stp x10, x11, [sp, #144]
    stp x12, x13, [sp, #160]
    stp x14, x15, [sp, #176]
    stp x16, x17, [sp, #192]
    stp x19, x20, [sp, #208]
    stp x21, x22, [sp, #224]
    stp x23, x24, [sp, #240]
    stp x25, x26, [sp, #256]
    stp x27, x28, [sp, #272]
    stp q0, q1, [sp, #288]
    stp q2, q3, [sp, #320]
    stp q4, q5, [sp, #352]
    stp q6, q7, [sp, #384]
    stp q8, q9, [sp, #416]
    stp q10, q11, [sp, #448]
    stp q12, q13, [sp, #480]
    stp q14, q15, [sp, #512]
    stp q16, q17, [sp, #544]
    stp q18, q19, [sp, #576]
    stp q20, q21, [sp, #608]
    stp q22, q23, [sp, #640]
    stp q24, q25, [sp, #672]
    stp q26, q27, [sp, #704]
    stp q28, q29, [sp, #736]
    stp q30, q31, [sp, #768]
    mrs x9, fpcr
    str x9, [sp, #800]
    mrs x9, fpsr
    str x9, [sp, #808]
    mrs x9, nzcv
    str x9, [sp, #816]
    ldr x0, [sp, #16]
    ldr w1, [sp, #64]
    ldr w2, [sp, #24]
    bl _kl_hla_observer_record_slide
#ifdef KL_HLA_OBSERVER_TESTING
    bl _kl_hla_observer_test_hostile
#endif
    ldr x9, [sp, #800]
    msr fpcr, x9
    ldr x9, [sp, #808]
    msr fpsr, x9
    ldr x9, [sp, #816]
    msr nzcv, x9
    ldp q0, q1, [sp, #288]
    ldp q2, q3, [sp, #320]
    ldp q4, q5, [sp, #352]
    ldp q6, q7, [sp, #384]
    ldp q8, q9, [sp, #416]
    ldp q10, q11, [sp, #448]
    ldp q12, q13, [sp, #480]
    ldp q14, q15, [sp, #512]
    ldp q16, q17, [sp, #544]
    ldp q18, q19, [sp, #576]
    ldp q20, q21, [sp, #608]
    ldp q22, q23, [sp, #640]
    ldp q24, q25, [sp, #672]
    ldp q26, q27, [sp, #704]
    ldp q28, q29, [sp, #736]
    ldp q30, q31, [sp, #768]
    ldp x0, x1, [sp, #64]
    ldp x2, x3, [sp, #80]
    ldp x4, x5, [sp, #96]
    ldp x6, x7, [sp, #112]
    ldp x8, x9, [sp, #128]
    ldp x10, x11, [sp, #144]
    ldp x12, x13, [sp, #160]
    ldp x14, x15, [sp, #176]
    ldp x16, x17, [sp, #192]
    ldp x19, x20, [sp, #208]
    ldp x21, x22, [sp, #224]
    ldp x23, x24, [sp, #240]
    ldp x25, x26, [sp, #256]
    ldp x27, x28, [sp, #272]
    .cfi_def_cfa wsp, 832
    ldp x29, x30, [sp]
    .cfi_restore w29
    .cfi_restore w30
    add sp, sp, #832
    .cfi_def_cfa_offset 0
    ret
    .cfi_endproc
.globl _kl_hla_observer_slide_tramp_end
_kl_hla_observer_slide_tramp_end:

#ifdef KL_HLA_OBSERVER_TESTING
// Deliberately violates even callee-save rules to independently exercise the
// post-call snapshot. No game inputs or fixture pointers are dereferenced.
.align 4
.globl _kl_hla_observer_test_hostile
_kl_hla_observer_test_hostile:
    stp xzr, x30, [sp, #-16]!
    mrs x9, fpcr
    eor x9, x9, #0xc00000
    msr fpcr, x9
    mov x9, #0x1f
    msr fpsr, x9
    mov x9, #0x50000000
    msr nzcv, x9
    movi v0.16b, #0xee
    movi v1.16b, #0xee
    movi v2.16b, #0xee
    movi v3.16b, #0xee
    movi v4.16b, #0xee
    movi v5.16b, #0xee
    movi v6.16b, #0xee
    movi v7.16b, #0xee
    movi v8.16b, #0xee
    movi v9.16b, #0xee
    movi v10.16b, #0xee
    movi v11.16b, #0xee
    movi v12.16b, #0xee
    movi v13.16b, #0xee
    movi v14.16b, #0xee
    movi v15.16b, #0xee
    movi v16.16b, #0xee
    movi v17.16b, #0xee
    movi v18.16b, #0xee
    movi v19.16b, #0xee
    movi v20.16b, #0xee
    movi v21.16b, #0xee
    movi v22.16b, #0xee
    movi v23.16b, #0xee
    movi v24.16b, #0xee
    movi v25.16b, #0xee
    movi v26.16b, #0xee
    movi v27.16b, #0xee
    movi v28.16b, #0xee
    movi v29.16b, #0xee
    movi v30.16b, #0xee
    movi v31.16b, #0xee
    mov x0, #53248
    mov x1, #53249
    mov x2, #53250
    mov x3, #53251
    mov x4, #53252
    mov x5, #53253
    mov x6, #53254
    mov x7, #53255
    mov x8, #53256
    mov x9, #53257
    mov x10, #53258
    mov x11, #53259
    mov x12, #53260
    mov x13, #53261
    mov x14, #53262
    mov x15, #53263
    mov x16, #53264
    mov x17, #53265
    mov x19, #53267
    mov x20, #53268
    mov x21, #53269
    mov x22, #53270
    mov x23, #53271
    mov x24, #53272
    mov x25, #53273
    mov x26, #53274
    mov x27, #53275
    mov x28, #53276
    mov x29, #53277
    ldr x30, [sp, #8]
    add sp, sp, #16
    ret
#endif
