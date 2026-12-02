// The qualified route0 callsite keeps its context in x19 (controller+0x900).
// The signed guest stub and original accessor preserve this callee-saved
// register. Capture it before entering C; route1 has no controller context.
.text
.align 4
.globl _kl_hla_aim_tramp
_kl_hla_aim_tramp:
    cmp w1, #0
    sub x4, x19, #0x900
    csel x4, x4, xzr, eq
    b _kl_hla_aim_dispatch
