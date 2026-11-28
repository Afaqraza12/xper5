/*
 * kexec for arm64
 *
 * Copyright (C) Linaro.
 * Copyright (C) Huawei Futurewei Technologies.
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License version 2 as
 * published by the Free Software Foundation.
 */

#include <linux/kexec.h>
#include <linux/linkage.h>

#include <asm/assembler.h>
#include <asm/kexec.h>
#include <asm/page.h>
#include <asm/sysreg.h>

/*
 * arm64_relocate_new_kernel - Put a 2nd stage image in place and boot it.
 *
 * The memory that the old kernel occupies may be overwritten when coping the
 * new image to its final location.  To assure that the
 * arm64_relocate_new_kernel routine which does that copy is not overwritten,
 * all code and data needed by arm64_relocate_new_kernel must be between the
 * symbols arm64_relocate_new_kernel and arm64_relocate_new_kernel_end.  The
 * machine_kexec() routine will copy arm64_relocate_new_kernel to the kexec
 * control_code_page, a special page which has been set up to be preserved
 * during the copy operation.
 */
ENTRY(arm64_relocate_new_kernel)

	/* 
	 * Hardware Mailbox at physical 0xffb00000 (qcom,debug_memory, outside ramoops).
	 * Memory at 0xffb00000 is identity-mapped as Device-nGnRnE (uncached) in TTBR0.
	 * Every step write is followed by dsb sy so dirty state reaches DRAM immediately.
	 */
	movz	x25, #0x0000
	movk	x25, #0xffcf, lsl #16		/* x25 = 0xffcf0000 (mailbox, tail of preserved ramoops:pmsg) */

	movz	x26, #0x4c47
	movk	x26, #0x435f, lsl #16
	movk	x26, #0x5845, lsl #32
	movk	x26, #0x4b45, lsl #48
	str	x26, [x25]			/* Magic = KEXEC_LG */
	dsb	sy

	/* Setup the list loop variables. */
	mov	x18, x2				/* x18 = dtb address */
	mov	x17, x1				/* x17 = kimage_start */
	mov	x16, x0				/* x16 = kimage_head */
	raw_dcache_line_size x15, x0		/* x15 = dcache line size */
	mov	x14, xzr			/* x14 = entry ptr */
	mov	x13, xzr			/* x13 = copy dest */

	str	x17, [x25, #16]			/* Save target entry */
	str	x18, [x25, #24]			/* Save DTB address */
	mov	x27, xzr			/* Pages copied counter = 0 */
	str	x27, [x25, #32]

	/* Step 10: Relocation code entry reached (identity mapping active) */
	mov	x26, #10
	str	x26, [x25, #8]
	dsb	sy

	/* Step 11: Current exception level read */
	mrs	x9, CurrentEL
	str	x9, [x25, #56]
	mov	x26, #11
	str	x26, [x25, #8]
	dsb	sy

	cmp	x9, #CurrentEL_EL2
	b.eq	1f

	/* EL1 Path */
	/* Step 12: Current SCTLR_EL1 value read */
	mrs	x9, sctlr_el1
	str	x9, [x25, #40]
	mov	x26, #12
	str	x26, [x25, #8]
	dsb	sy

	/* Step 13: The new SCTLR_EL1 value computed (MMU-off bits calculated) */
	movz	x10, #0x100f
	movk	x10, #0x0020, lsl #16
	bic	x9, x9, x10
	str	x9, [x25, #48]
	mov	x26, #13
	str	x26, [x25, #8]
	dsb	sy

	/* Step 14: Immediately BEFORE the instruction that writes SCTLR_EL1 */
	mov	x26, #14
	str	x26, [x25, #8]
	dsb	sy

	/* The MMU-disable write */
	msr	sctlr_el1, x9

	/* Step 15: Immediately AFTER that same instruction */
	mov	x26, #15
	str	x26, [x25, #8]
	dsb	sy

	/* Barrier / sync instruction */
	isb

	/* Step 16: Immediately after the barrier/sync instruction that follows it */
	mov	x26, #16
	str	x26, [x25, #8]
	dsb	sy
	b	2f

1:
	/* EL2 Path */
	mrs	x9, sctlr_el2
	str	x9, [x25, #40]
	mov	x26, #12
	str	x26, [x25, #8]
	dsb	sy

	movz	x10, #0x100f
	movk	x10, #0x0020, lsl #16
	bic	x9, x9, x10
	str	x9, [x25, #48]
	mov	x26, #13
	str	x26, [x25, #8]
	dsb	sy

	mov	x26, #14
	str	x26, [x25, #8]
	dsb	sy

	msr	sctlr_el2, x9

	mov	x26, #15
	str	x26, [x25, #8]
	dsb	sy

	isb

	mov	x26, #16
	str	x26, [x25, #8]
	dsb	sy

2:
	/* Install physical VBAR_EL1 vector table at control_code_page + 0x800
	 * so any exception during copy_page, purgatory, or guest head.S (MMU off)
	 * logs ESR/ELR/FAR/SPSR/SCTLR directly into uncached 0xffcf0000 instead
	 * of double-faulting into the old kernel's unmapped virtual VBAR_EL1.
	 */
	adr	x9, .Lkexec_vectors
	msr	vbar_el1, x9
	isb
	mrs	x9, cpacr_el1
	str	x9, [x25, #88]
	dsb	sy

	/* Check if the new image needs relocation. */
	tbnz	x16, IND_DONE_BIT, .Ldone

	/* Step 17: Relocation copy loop entered */
	mov	x26, #17
	str	x26, [x25, #8]
	dsb	sy

.Lloop:
	and	x12, x16, PAGE_MASK		/* x12 = addr */

	/* Test the entry flags. */
.Ltest_source:
	tbz	x16, IND_SOURCE_BIT, .Ltest_indirection

	/*
	 * Direct copy page in physical memory.
	 * (Destination segments were already cleaned/invalidated to PoC by
	 * kexec_segment_flush() while MMU+caches were enabled.)
	 */
	mov	x20, x13
	mov	x21, x12
	copy_page x20, x21, x0, x1, x2, x3, x4, x5, x6, x7

	add	x27, x27, #1
	str	x27, [x25, #32]			/* Update page copy counter */

	/* dest += PAGE_SIZE */
	add	x13, x13, PAGE_SIZE
	b	.Lnext

.Ltest_indirection:
	tbz	x16, IND_INDIRECTION_BIT, .Ltest_destination

	/* ptr = addr */
	mov	x14, x12
	b	.Lnext

.Ltest_destination:
	tbz	x16, IND_DESTINATION_BIT, .Lnext

	/* dest = addr */
	mov	x13, x12

.Lnext:
	/* entry = *ptr++ */
	ldr	x16, [x14], #8

	/* while (!(entry & DONE)) */
	tbz	x16, IND_DONE_BIT, .Lloop

.Ldone:
	/* Step 18: Relocation copy loop finished */
	mov	x26, #18
	str	x26, [x25, #8]
	dsb	sy

	/* wait for writes from copy_page to finish */
	dsb	sy
	ic	iallu
	dsb	sy
	isb

	/* Step 19: Immediately BEFORE the final jump to the new kernel's entry point */
	mov	x26, #19
	str	x26, [x25, #8]
	dsb	sy

	/* Start new image. */
	mov	x0, x18
	mov	x1, xzr
	mov	x2, xzr
	mov	x3, xzr
	br	x17

ENDPROC(arm64_relocate_new_kernel)

.ltorg

/*
 * 2048-byte aligned physical EL1 exception vector table inside control_code_page
 * (offset 0x800 .. 0xfff). Each of the 16 vector slots writes its slot ID
 * (0xbad00000 | idx) + ESR_EL1/ELR_EL1/FAR_EL1/SPSR_EL1/SCTLR_EL1 to 0xffcf0000.
 */
.macro kexec_vec idx
	.org	0x800 + (\idx * 0x80)
	movz	x25, #0x0000
	movk	x25, #0xffcf, lsl #16
	movz	x26, #(\idx)
	movk	x26, #0xbad0, lsl #16
	str	x26, [x25, #8]
	mrs	x26, esr_el1
	str	x26, [x25, #96]
	mrs	x26, elr_el1
	str	x26, [x25, #104]
	mrs	x26, far_el1
	str	x26, [x25, #112]
	mrs	x26, spsr_el1
	str	x26, [x25, #120]
	mrs	x26, sctlr_el1
	str	x26, [x25, #128]
	dsb	sy
99:	wfe
	b	99b
.endm

.org	0x800
.Lkexec_vectors:
	kexec_vec 0
	kexec_vec 1
	kexec_vec 2
	kexec_vec 3
	kexec_vec 4
	kexec_vec 5
	kexec_vec 6
	kexec_vec 7
	kexec_vec 8
	kexec_vec 9
	kexec_vec 10
	kexec_vec 11
	kexec_vec 12
	kexec_vec 13
	kexec_vec 14
	kexec_vec 15

.align 3	/* To keep the 64-bit values below naturally aligned. */

.Lcopy_end:
.org	KEXEC_CONTROL_PAGE_SIZE

/*
 * arm64_relocate_new_kernel_size - Number of bytes to copy to the
 * control_code_page.
 */
.globl arm64_relocate_new_kernel_size
arm64_relocate_new_kernel_size:
	.quad	.Lcopy_end - arm64_relocate_new_kernel