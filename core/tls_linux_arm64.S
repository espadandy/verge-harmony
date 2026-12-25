.section .tbss,"awT",@nobits
.balign 8
.type verge_g, %tls_object
verge_g:
    .zero 8
.size verge_g, 8

.text
// Go permits these helpers to clobber only x0 and x27, plus x28 on load.
.macro tls_access name, op
.hidden \name
.global \name
.type \name,%function
\name:
    stp x1, x30, [sp, #-16]!
    adrp x0, :tlsdesc:verge_g
    ldr x1, [x0, :tlsdesc_lo12:verge_g]
    add x0, x0, :tlsdesc_lo12:verge_g
    .tlsdesccall verge_g
    blr x1
    mrs x27, tpidr_el0
    \op x28, [x27, x0]
    ldp x1, x30, [sp], #16
    ret
.size \name, .-\name
.endm

tls_access verge_load_g, ldr
tls_access verge_save_g, str
