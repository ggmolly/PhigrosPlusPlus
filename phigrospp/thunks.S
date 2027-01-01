// dobby sends hooked function n to thunk n, which saves the registers and calls the original
// between phigrospp_enter and phigrospp_leave, so lua can read the arguments and change the result.
// when phigrospp_enter returns true a skip hook skipped the original, its zeroed result is already in place. the last
// CALLBACKS thunks have no original: c calls them, and lua's answer is the result

// stack frame layout, from sp
#define STACK_ARGS 0 // 64 bytes of the caller's stack arguments, pushed again for the original
#define X 64         // x0-x8
#define V 144        // q0-q7
#define ID 272
#define SLOT 280     // 24 bytes kept from phigrospp_enter to phigrospp_leave
#define FRAME 304

// mach-o (ios) prefixes c names with _ and spells relocations and hidden symbols its own way
#ifdef __APPLE__
#define C(name) _##name
#define PAGE(name) _##name@PAGE
#define PAGEOFF(name) _##name@PAGEOFF
#define HIDDEN .private_extern
#else
#define C(name) name
#define PAGE(name) name
#define PAGEOFF(name) :lo12:name
#define HIDDEN .hidden
#endif

    .text
    .p2align 3
    .globl C(phigrospp_thunks)
    HIDDEN C(phigrospp_thunks)
C(phigrospp_thunks):
    .set id, 0
    .rept THUNKS + CALLBACKS
    mov x16, #id
    b common
    .set id, id + 1
    .endr

// the cfi lines let unwinders (simpleperf) walk from a hook to the game's code that called the hooked function
common:
    .cfi_startproc
    stp x29, x30, [sp, #-16]!
    .cfi_def_cfa_offset 16
    mov x29, sp
    .cfi_def_cfa x29, 16
    .cfi_offset x30, -8
    .cfi_offset x29, -16
    sub sp, sp, #FRAME

    stp x0, x1, [sp, #X]
    stp x2, x3, [sp, #X + 16]
    stp x4, x5, [sp, #X + 32]
    stp x6, x7, [sp, #X + 48]
    str x8, [sp, #X + 64]
    stp q0, q1, [sp, #V]
    stp q2, q3, [sp, #V + 32]
    stp q4, q5, [sp, #V + 64]
    stp q6, q7, [sp, #V + 96]
    str x16, [sp, #ID]

    mov x0, x16
    add x1, sp, #X
    add x2, sp, #V
    add x3, sp, #SLOT
    bl C(phigrospp_enter)
    cbnz w0, done

    add x9, x29, #16 // the caller's sp
    ldp x10, x11, [x9]
    stp x10, x11, [sp, #STACK_ARGS]
    ldp x10, x11, [x9, #16]
    stp x10, x11, [sp, #STACK_ARGS + 16]
    ldp x10, x11, [x9, #32]
    stp x10, x11, [sp, #STACK_ARGS + 32]
    ldp x10, x11, [x9, #48]
    stp x10, x11, [sp, #STACK_ARGS + 48]

    ldp x0, x1, [sp, #X]
    ldp x2, x3, [sp, #X + 16]
    ldp x4, x5, [sp, #X + 32]
    ldp x6, x7, [sp, #X + 48]
    ldr x8, [sp, #X + 64]
    ldp q0, q1, [sp, #V]
    ldp q2, q3, [sp, #V + 32]
    ldp q4, q5, [sp, #V + 64]
    ldp q6, q7, [sp, #V + 96]
    ldr x16, [sp, #ID]
    adrp x17, PAGE(phigrospp_originals)
    add x17, x17, PAGEOFF(phigrospp_originals)
    ldr x17, [x17, x16, lsl #3]
    blr x17

    // the return registers go where the arguments were, so phigrospp_leave reads them the same way
    stp x0, x1, [sp, #X]
    stp q0, q1, [sp, #V]
    stp q2, q3, [sp, #V + 32]
    ldr x0, [sp, #ID]
    add x1, sp, #X
    add x2, sp, #V
    add x3, sp, #SLOT
    bl C(phigrospp_leave)

done:
    ldp x0, x1, [sp, #X]
    ldp q0, q1, [sp, #V]
    ldp q2, q3, [sp, #V + 32]
    add sp, sp, #FRAME
    ldp x29, x30, [sp], #16
    ret
    .cfi_endproc

// phigrospp_call(image, code, stack, size): calls code with the registers of image, kept as x0-x8 and q0-q7 are above,
// and a copy of stack, size a multiple of 16. x0-x1 and q0-q3 come back in image. an exception unwinds through it
    .p2align 2
    .globl C(phigrospp_call)
    HIDDEN C(phigrospp_call)
C(phigrospp_call):
    .cfi_startproc
    stp x20, x19, [sp, #-32]!
    stp x29, x30, [sp, #16]
    add x29, sp, #16
    .cfi_def_cfa x29, 16
    .cfi_offset x30, -8
    .cfi_offset x29, -16
    .cfi_offset x19, -24
    .cfi_offset x20, -32
    mov x19, x0
    mov x16, x1
    sub sp, sp, x3
1:  cbz x3, 2f
    sub x3, x3, #16
    ldr q0, [x2, x3]
    str q0, [sp, x3]
    b 1b
2:  ldp q0, q1, [x19, #V - X]
    ldp q2, q3, [x19, #V - X + 32]
    ldp q4, q5, [x19, #V - X + 64]
    ldp q6, q7, [x19, #V - X + 96]
    ldp x0, x1, [x19]
    ldp x2, x3, [x19, #16]
    ldp x4, x5, [x19, #32]
    ldp x6, x7, [x19, #48]
    ldr x8, [x19, #64]
    blr x16
    stp x0, x1, [x19]
    stp q0, q1, [x19, #V - X]
    stp q2, q3, [x19, #V - X + 32]
    sub sp, x29, #16
    ldp x29, x30, [sp, #16]
    ldp x20, x19, [sp], #32
    ret
    .cfi_endproc
