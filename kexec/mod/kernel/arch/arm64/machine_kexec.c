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

#include <linux/interrupt.h>
#include <linux/irq.h>
#include <linux/kernel.h>
#include <linux/page-flags.h>
#include <linux/smp.h>
#include <linux/io.h>
#include <linux/delay.h>
#include <linux/arm-smccc.h>

#define HH_VIRT_WDT_CONTROL \
	ARM_SMCCC_CALL_VAL(ARM_SMCCC_FAST_CALL, ARM_SMCCC_SMC_32, \
			   ARM_SMCCC_OWNER_VENDOR_HYPERVISOR, 0x0005)
#define HH_VIRT_WDT_PET \
	ARM_SMCCC_CALL_VAL(ARM_SMCCC_FAST_CALL, ARM_SMCCC_SMC_32, \
			   ARM_SMCCC_OWNER_VENDOR_HYPERVISOR, 0x0007)
#define HH_VIRT_WDT_SET_TIME \
	ARM_SMCCC_CALL_VAL(ARM_SMCCC_FAST_CALL, ARM_SMCCC_SMC_32, \
			   ARM_SMCCC_OWNER_VENDOR_HYPERVISOR, 0x0008)

#include <asm/cacheflush.h>
#include <asm/cpu_ops.h>
#include <asm/daifflags.h>
#include <asm/memory.h>
#include <asm/mmu.h>
#include <asm/mmu_context.h>
#include <asm/page.h>

#include "../../kexec.h"
#include "cpu-reset.h"

/* Global variables for the arm64_relocate_new_kernel routine. */
extern const unsigned char arm64_relocate_new_kernel[];
extern const unsigned long arm64_relocate_new_kernel_size;

/**
 * kexec_image_info - For debugging output.
 */
#define kexec_image_info(_i) _kexec_image_info(__func__, __LINE__, _i)
static void _kexec_image_info(const char *func, int line,
			     const struct kimage *kimage)
{
       unsigned long i;

       pr_info("%s:%d:\n", func, line);
       pr_info("  kexec kimage info:\n");
       pr_info("    start:       %lx\n", kimage->start);
       pr_info("    head:        %lx\n", kimage->head);
       pr_info("    nr_segments: %lu\n", kimage->nr_segments);

       for (i = 0; i < kimage->nr_segments; i++) {
	       pr_info("      segment[%lu]: %016lx - %016lx, 0x%lx bytes, %lu pages\n",
			i,
			kimage->segment[i].mem,
			kimage->segment[i].mem + kimage->segment[i].memsz,
			kimage->segment[i].memsz,
			kimage->segment[i].memsz /  PAGE_SIZE);
       }
}

void machine_kexec_cleanup(struct kimage *kimage)
{
       /* Empty routine needed to avoid build errors. */
}
EXPORT_SYMBOL_GPL(machine_kexec_cleanup);

/**
 * machine_kexec_prepare - Prepare for a kexec reboot.
 *
 * Called from the core kexec code when a kernel image is loaded.
 * Forbid loading a kexec kernel if we have no way of hotplugging cpus or cpus
 * are stuck in the kernel. This avoids a panic once we hit machine_kexec().
 */
int machine_kexec_prepare(struct kimage *kimage)
{
       kexec_image_info(kimage);

       if (cpus_are_stuck_in_kernel()) {
	       pr_err("Can't kexec: CPUs are stuck in the kernel.\n");
	       return -EBUSY;
       }

       return 0;
}
EXPORT_SYMBOL_GPL(machine_kexec_prepare);

/**
 * kexec_list_flush - Helper to flush the kimage list and source pages to PoC.
 */
static void kexec_list_flush(struct kimage *kimage)
{
       kimage_entry_t *entry;

       for (entry = &kimage->head; ; entry++) {
	       unsigned int flag;
	       void *addr;

	       /* flush the list entries. */
	       __flush_dcache_area(entry, sizeof(kimage_entry_t));

	       flag = *entry & IND_FLAGS;
	       if (flag == IND_DONE)
		       break;

	       addr = phys_to_virt(*entry & PAGE_MASK);

	       switch (flag) {
	       case IND_INDIRECTION:
		       /* Set entry point just before the new list page. */
		       entry = (kimage_entry_t *)addr - 1;
		       break;
	       case IND_SOURCE:
		       /* flush the source pages. */
		       __flush_dcache_area(addr, PAGE_SIZE);
		       break;
	       case IND_DESTINATION:
		       break;
	       default:
		       BUG();
	       }
       }
}

/**
 * kexec_segment_flush - Helper to flush the kimage segments to PoC.
 */
static void kexec_segment_flush(const struct kimage *kimage)
{
       unsigned long i;

       pr_info("%s:\n", __func__);

       for (i = 0; i < kimage->nr_segments; i++) {
	       pr_info("  segment[%lu]: %016lx - %016lx, 0x%lx bytes, %lu pages\n",
			i,
			kimage->segment[i].mem,
			kimage->segment[i].mem + kimage->segment[i].memsz,
			kimage->segment[i].memsz,
			kimage->segment[i].memsz /  PAGE_SIZE);

	       __flush_dcache_area(phys_to_virt(kimage->segment[i].mem),
				   kimage->segment[i].memsz);
       }
}

void __iomem *watchdog_base;
EXPORT_SYMBOL(watchdog_base);

#define WDT0_ACCSCSSNBARK_INT 0
#define TCSR_WDT_CFG	0x30
#define WDT0_RST	0x04
#define WDT0_EN		0x08
#define WDT0_STS	0x0C
#define WDT0_BARK_TIME	0x10
#define WDT0_BITE_TIME	0x14

static long WDT_HZ = 32765;

void watchdog_bite(int when)
{
	u64 timeout = when == 0 ? 1 : (12000 * WDT_HZ)/1000 + 3*WDT_HZ;

	if (watchdog_base == NULL) {
		pr_info("watchdog_bite: watchdog_base not set up!");
		return;
	}
	__raw_writel(1, watchdog_base + WDT0_EN);
	__raw_writel(1, watchdog_base + WDT0_RST);
	mb();
	__raw_writel(timeout, watchdog_base + WDT0_BITE_TIME);
	mb();
	__raw_writel(1, watchdog_base + WDT0_RST);
	mb();
	if (when == 0) {
		pr_info("watchdog_bite: waiting 10s for bite to occur!\n");
		mdelay(10000);
	} else
		pr_info("watchdog_bite: watchdog enabled, continuing!\n");
}
EXPORT_SYMBOL(watchdog_bite);

extern void __iomem *kexec_mb_base;
extern int kexec_wdt_diag_secs;

static inline void kexec_mb_write(unsigned int off, u64 val)
{
	if (kexec_mb_base) {
		writeq(val, kexec_mb_base + off);
		dsb(sy);
	}
}

/**
 * machine_kexec - Do the kexec reboot.
 *
 * Called from the core kexec code for a sys_reboot with LINUX_REBOOT_CMD_KEXEC.
 */
void machine_kexec(struct kimage *kimage)
{
       phys_addr_t reboot_code_buffer_phys;
       void *reboot_code_buffer;
       bool stuck_cpus = cpus_are_stuck_in_kernel();
       u64 tcr_val, sctlr_val, ttbr0_val, cur_el;

       BUG_ON(stuck_cpus || (num_online_cpus() > 1));

       /* Step 1: Entered machine_kexec() */
       kexec_mb_write(0, 0x4b455845435f4c47ULL);
       kexec_mb_write(8, 1);
       kexec_mb_write(16, kimage->start);
       kexec_mb_write(24, 0);
       kexec_mb_write(32, 0);
       kexec_mb_write(88, read_sysreg(cpacr_el1));
       kexec_mb_write(96, 0);
       kexec_mb_write(104, 0);
       kexec_mb_write(112, 0);
       kexec_mb_write(120, 0);
       kexec_mb_write(128, 0);

       /*
	* New cpus may have become stuck_in_kernel after we loaded the image.
	*/
       reboot_code_buffer_phys = page_to_phys(kimage->control_code_page);
       reboot_code_buffer = phys_to_virt(reboot_code_buffer_phys);
       kexec_mb_write(80, reboot_code_buffer_phys);

       kexec_image_info(kimage);

       pr_emerg("%s:%d: control_code_page:        %p\n", __func__, __LINE__,
		kimage->control_code_page);
       pr_emerg("%s:%d: reboot_code_buffer_phys:  %pa\n", __func__, __LINE__,
		&reboot_code_buffer_phys);
       pr_emerg("%s:%d: reboot_code_buffer:       %p\n", __func__, __LINE__,
		reboot_code_buffer);
       pr_emerg("%s:%d: relocate_new_kernel:      %p\n", __func__, __LINE__,
		arm64_relocate_new_kernel);
       pr_emerg("%s:%d: relocate_new_kernel_size: 0x%lx(%lu) bytes\n",
		__func__, __LINE__, arm64_relocate_new_kernel_size,
		arm64_relocate_new_kernel_size);

       /*
	* Copy arm64_relocate_new_kernel to offset 0 of reboot_code_buffer.
	*/
       memcpy(reboot_code_buffer, arm64_relocate_new_kernel,
	      arm64_relocate_new_kernel_size);

       /*
	* Identity map the 2MB block containing reboot_code_buffer_phys (normal)
	* and the persistent hardware mailbox at physical 0xffb00000 (qcom,debug_memory,
	* mapped uncached Device-nGnRnE so every store reaches DRAM immediately).
	*/
       kexec_idmap_add_page(reboot_code_buffer_phys);
       kexec_idmap_add_device_page(0xffcf0000);

       /* Flush the entire reboot_code_buffer page in preparation for its execution. */
       __flush_dcache_area(reboot_code_buffer, PAGE_SIZE);

       /* Invalidate instruction cache locally without IPI to offline CPUs. */
       asm volatile("ic iallu\n\tisb" : : : "memory");

       /* Flush the kimage list and its buffers. */
       kexec_list_flush(kimage);

       /*
        * Clean and invalidate all destination segment ranges to PoC before
        * turning off the MMU/D-cache so no stale dirty cache lines from the
        * host kernel remain in L1/L2/L3 for the secondary kernel's DRAM.
        */
       kexec_segment_flush(kimage);

       /* Step 2: Trampoline copied, idmap populated, caches flushed */
       kexec_mb_write(8, 2);

       tcr_val = read_sysreg(tcr_el1);
       sctlr_val = read_sysreg(sctlr_el1);
       cur_el = read_sysreg(CurrentEL);
       pr_emerg("Bye! CurrentEL=0x%llx TCR_EL1=0x%llx (EPD0=%llu) SCTLR_EL1=0x%llx (WXN=%llu)\n",
		cur_el, tcr_val, (tcr_val >> 7) & 1, sctlr_val, (sctlr_val >> 19) & 1);
       watchdog_bite(1);

       /* Configure Gunyah hh-watchdog before handover:
        *   wdt_diag_secs == 0 (default): disable WDT cleanly so the guest
        *     kernel's own qcom,hh-watchdog driver enables and pets it forever.
        *   wdt_diag_secs > 0: arm an N-second diagnostic warm-reset timer
        *     (use with --diag-wdt DTB) to auto-capture console-ramoops-0.
        */
       {
	       struct arm_smccc_res wdt_res;
	       arm_smccc_1_1_smc(HH_VIRT_WDT_CONTROL, 2, &wdt_res);
	       if (kexec_wdt_diag_secs > 0) {
		       u32 bite_ms = (u32)kexec_wdt_diag_secs * 1000U;
		       u32 bark_ms = (bite_ms > 2000U) ? (bite_ms - 2000U) : (bite_ms / 2U);
		       arm_smccc_1_1_smc(HH_VIRT_WDT_SET_TIME, bark_ms, bite_ms, &wdt_res);
		       arm_smccc_1_1_smc(HH_VIRT_WDT_CONTROL, 3, &wdt_res);
		       arm_smccc_1_1_smc(HH_VIRT_WDT_PET, 0, &wdt_res);
		       pr_emerg("kexec_mod: hh-watchdog %ds diagnostic timer armed a0=0x%lx\n",
				kexec_wdt_diag_secs, wdt_res.a0);
	       } else {
		       pr_emerg("kexec_mod: hh-watchdog disabled for permanent guest boot a0=0x%lx\n",
				wdt_res.a0);
	       }
       }

       local_daif_mask();

       /* Step 3: local_daif_mask() done, sysregs captured */
       kexec_mb_write(40, sctlr_val);
       kexec_mb_write(56, cur_el);
       kexec_mb_write(64, tcr_val);
       kexec_mb_write(8, 3);

       /* Install identity mapping in TTBR0 */
       kexec_idmap_install();

       /* Step 4: kexec_idmap_install() done */
       ttbr0_val = read_sysreg(ttbr0_el1);
       kexec_mb_write(72, ttbr0_val);
       kexec_mb_write(8, 4);

       /* Step 5: Immediately BEFORE br reboot_code_buffer_phys */
       kexec_mb_write(8, 5);

       /*
	* Jump directly to arm64_relocate_new_kernel placed at reboot_code_buffer_phys.
	* It disables the MMU (sctlr_el1), executes an ISB, relocates segments,
	* and boots the new kernel image.
	*
	* Registers for arm64_relocate_new_kernel:
	*   x0 = kimage->head
	*   x1 = kimage->start
	*   x2 = dtb address (0)
	*/
       {
	       register unsigned long x0 asm("x0") = kimage->head;
	       register unsigned long x1 asm("x1") = kimage->start;
	       register unsigned long x2 asm("x2") = 0;
	       register unsigned long target asm("x8") = reboot_code_buffer_phys;

	       asm volatile(
		       "br %0\n"
		       :
		       : "r"(target), "r"(x0), "r"(x1), "r"(x2)
		       : "memory"
	       );
       }

       BUG(); /* Should never get here. */
}
EXPORT_SYMBOL_GPL(machine_kexec);
