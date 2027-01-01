# hello.s (RISC-V RV32IM) - "Hello, World!" com syscalls crus.
#   write(1, message, len) + exit(0) — o mesmo que hello.c com -stdlib.
# NOTE: .data before .text (llvm-mc does not fold forward refs in immediates).
.global _start
.section .data
message:
    .ascii "Hello, World!\n\0"
len = . - message

.section .text

_start:
    li      a7, 64               # SYS_write
    li      a0, 1                # stdout
    la      a1, message
    li      a2, len
    ecall

    li      a7, 93               # SYS_exit
    li      a0, 0
    ecall