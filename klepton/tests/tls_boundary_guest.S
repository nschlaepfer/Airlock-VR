// Owned ELF: literal words adjacent to a real TLS-reading function.
.text
.p2align 2
.global literal_tls_word
literal_tls_word:
    .long 0xd53bd040
    .long 0x01234567, 0x03234567, 0x01234567, 0x03234567
    .ascii "-export:owned_tls_boundary_literal_data"
    .p2align 4
.global tls_boundary_read
.type tls_boundary_read,%function
tls_boundary_read:
    .cfi_startproc
    nop
    nop
    nop
    mrs x0,tpidr_el0
    ret
    .cfi_endproc
.size tls_boundary_read,.-tls_boundary_read
.section .note.GNU-stack,"",%progbits
