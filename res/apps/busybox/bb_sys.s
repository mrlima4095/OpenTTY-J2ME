# bb_sys.s - raw syscall wrappers for the emulator (not covered by res/lib/libc.s).
# Each wrapper takes a0-a2 args, a7 = Linux RISC-V syscall number, returns in a0.
# Assemble together: ./build-elf.sh busybox.c bb_sys.s -stdlib -o busybox

.text

# linux_dirent64: d_ino(8) d_off(8) d_reclen(2) d_type(1) d_name[var]
.globl bb_getdents
.type bb_getdents, %function
bb_getdents:
    li      a7, 61              # SYS_getdents64
    ecall
    ret

# struct stat simplificado: st_mode em offset 16, st_size em offset 44
.globl bb_stat
.type bb_stat, %function
bb_stat:
    # bb_stat(path, st) -> newfstatat(AT_FDCWD, path, st, 0)
    mv      a2, a1
    mv      a1, a0
    li      a0, -100            # AT_FDCWD
    li      a3, 0
    li      a7, 79              # SYS_newfstatat
    ecall
    ret

.globl bb_fstat
.type bb_fstat, %function
bb_fstat:
    li      a7, 80              # SYS_fstat
    ecall
    ret

.globl bb_unlink
.type bb_unlink, %function
bb_unlink:
    # bb_unlink(path) -> unlinkat(AT_FDCWD, path, 0)
    mv      a1, a0
    li      a0, -100            # AT_FDCWD
    li      a2, 0
    li      a7, 35              # SYS_unlinkat
    ecall
    ret

.globl bb_mkdir
.type bb_mkdir, %function
bb_mkdir:
    # bb_mkdir(path, mode) -> mkdirat(AT_FDCWD, path, mode)
    mv      a2, a1
    mv      a1, a0
    li      a0, -100            # AT_FDCWD
    li      a7, 34              # SYS_mkdirat
    ecall
    ret

.globl bb_rmdir
.type bb_rmdir, %function
bb_rmdir:
    # bb_rmdir(path) -> unlinkat(AT_FDCWD, path, AT_REMOVEDIR)
    mv      a1, a0
    li      a0, -100            # AT_FDCWD
    li      a2, 0x200           # AT_REMOVEDIR
    li      a7, 35              # SYS_unlinkat
    ecall
    ret

.globl bb_getuid
.type bb_getuid, %function
bb_getuid:
    li      a7, 174             # SYS_getuid
    ecall
    ret

.globl bb_geteuid
.type bb_geteuid, %function
bb_geteuid:
    li      a7, 175             # SYS_geteuid
    ecall
    ret

.globl bb_time
.type bb_time, %function
bb_time:
    # Linux generic has no SYS_time; use clock_gettime(CLOCK_REALTIME, &ts)
    addi    sp, sp, -32
    mv      t0, a0              # optional time_t* location
    mv      a1, sp              # struct timespec {tv_sec, tv_nsec}
    li      a0, 0               # CLOCK_REALTIME
    li      a7, 113             # SYS_clock_gettime
    ecall
    lw      a0, 0(sp)           # tv_sec
    beqz    t0, 1f
    sw      a0, 0(t0)
1:
    addi    sp, sp, 32
    ret

# utsname: 6 campos de 65 bytes
.globl bb_uname
.type bb_uname, %function
bb_uname:
    li      a7, 160             # SYS_uname
    ecall
    ret

.globl bb_getcwd
.type bb_getcwd, %function
bb_getcwd:
    li      a7, 17              # SYS_getcwd
    ecall
    ret
