/*
 * kexec_mod_arm64: Kexec driver for ARM64.
 *
 * Copyright (C) 2021 Fabian Mastenbroek.
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 */

#define MODULE_NAME "kexec_mod_arm64"
#define pr_fmt(fmt) MODULE_NAME ": " fmt

#include <linux/module.h>

#include "machine_kexec_compat.h"
#include "idmap.h"

MODULE_LICENSE("GPL v2");
MODULE_AUTHOR("Fabian Mastenbroek <mail.fabianm@gmail.com>");
MODULE_DESCRIPTION("Kexec backport as Kernel Module for ARM64");
MODULE_VERSION("1.1");

#include <linux/io.h>
#include <linux/kobject.h>
#include <linux/sysfs.h>
#include <linux/mm.h>
#include <linux/proc_fs.h>
#include <linux/seq_file.h>
#include <linux/sched.h>
#include <linux/device-mapper.h>
#include <linux/bio-crypt-ctx.h>
#include "../../kexec_compat.h"

static int detect_el2 = 0;
module_param(detect_el2, int, 0);
MODULE_PARM_DESC(detect_el2,
		 "Attempt to detect EL2 mode (default = 1)");

static int shim_hyp = 0;
module_param(shim_hyp, int, 0);
MODULE_PARM_DESC(shim_hyp,
		 "Shim the HYP_SOFT_RESTART call for EL2 mode (default = 0)");

int kexec_wdt_diag_secs = 0;
module_param_named(wdt_diag_secs, kexec_wdt_diag_secs, int, 0644);
MODULE_PARM_DESC(wdt_diag_secs,
		 "0 = disable Gunyah WDT for permanent guest boot (default); >0 = arm N-second diagnostic warm-reset timer");
EXPORT_SYMBOL_GPL(kexec_wdt_diag_secs);

#define KEXEC_MB_PHYS 0xffcf0000ULL

void __iomem *kexec_mb_base;
EXPORT_SYMBOL_GPL(kexec_mb_base);

static ssize_t kexec_debug_log_show(struct kobject *kobj, struct kobj_attribute *attr, char *buf)
{
	void __iomem *mb = kexec_mb_base;
	u64 magic, step, target, dtb, pages, sctlr_orig, sctlr_new, cur_el;
	u64 tcr_el1, ttbr0_el1, tramp_pa, cpacr_el1;
	u64 esr_el1, elr_el1, far_el1, spsr_el1, fault_sctlr;

	if (!mb)
		return sprintf(buf, "[-] kexec_mb_base (0x%llx) not mapped\n", KEXEC_MB_PHYS);

	dsb(sy);
	magic       = readq(mb);
	step        = readq(mb + 8);
	target      = readq(mb + 16);
	dtb         = readq(mb + 24);
	pages       = readq(mb + 32);
	sctlr_orig  = readq(mb + 40);
	sctlr_new   = readq(mb + 48);
	cur_el      = readq(mb + 56);
	tcr_el1     = readq(mb + 64);
	ttbr0_el1   = readq(mb + 72);
	tramp_pa    = readq(mb + 80);
	cpacr_el1   = readq(mb + 88);
	esr_el1     = readq(mb + 96);
	elr_el1     = readq(mb + 104);
	far_el1     = readq(mb + 112);
	spsr_el1    = readq(mb + 120);
	fault_sctlr = readq(mb + 128);

	return sprintf(buf,
		"=== KEXEC HARDWARE MAILBOX (0x%llx, uncached) ===\n"
		"Magic:        0x%llx (%s)\n"
		"Step:         0x%llx / %llu (%s)\n"
		"CurrentEL:    0x%llx (EL%llu)\n"
		"TCR_EL1:      0x%llx (EPD0=%llu, T0SZ=%llu)\n"
		"TTBR0_EL1:    0x%llx\n"
		"TrampolinePA: 0x%llx\n"
		"CPACR_EL1:    0x%llx (FPEN=%llu)\n"
		"SCTLR Orig:   0x%llx (M=%llu, WXN=%llu)\n"
		"SCTLR New:    0x%llx\n"
		"Target Entry: 0x%llx\n"
		"DTB Address:  0x%llx\n"
		"Pages Copied: %llu (0x%llx bytes)\n"
		"--- Physical VBAR_EL1 Exception Trap ---\n"
		"ESR_EL1:      0x%llx (EC=0x%llx, ISS=0x%llx)\n"
		"ELR_EL1:      0x%llx\n"
		"FAR_EL1:      0x%llx\n"
		"SPSR_EL1:     0x%llx\n"
		"Fault SCTLR:  0x%llx\n"
		"=================================================\n",
		KEXEC_MB_PHYS,
		magic, (magic == 0x4b455845435f4c47ULL) ? "VALID KEXEC_LG" : "INVALID / UNWRITTEN",
		step, step,
		      (step == 1)  ? "Step 1: Entered machine_kexec()" :
		      (step == 2)  ? "Step 2: Trampoline copied, idmap populated, caches flushed" :
		      (step == 3)  ? "Step 3: local_daif_mask() done, sysregs captured" :
		      (step == 4)  ? "Step 4: kexec_idmap_install() done (TTBR0 switched)" :
		      (step == 5)  ? "Step 5: Immediately BEFORE br reboot_code_buffer_phys" :
		      (step == 10) ? "Step 10: Relocation code entry reached (identity map active)" :
		      (step == 11) ? "Step 11: CurrentEL read" :
		      (step == 12) ? "Step 12: SCTLR_EL1 read" :
		      (step == 13) ? "Step 13: New SCTLR_EL1 computed (MMU-off bits calculated)" :
		      (step == 14) ? "Step 14: Immediately BEFORE msr SCTLR_EL1 (turning MMU off)" :
		      (step == 15) ? "Step 15: Immediately AFTER msr SCTLR_EL1" :
		      (step == 16) ? "Step 16: Immediately AFTER isb (barrier finished)" :
		      (step == 17) ? "Step 17: Relocation copy loop entered" :
		      (step == 18) ? "Step 18: Relocation copy loop finished" :
		      (step == 19) ? "Step 19: Immediately BEFORE br x17 (jump to purgatory/kernel)" :
		      (step == 20) ? "Step 20: Guest Image entry reached (purgatory -> Image succeeded!)" :
		      (step == 21) ? "Step 21: Guest head.S post-page-table/MMU checkpoint" :
		      ((step >> 16) == 0xbad0ULL) ? "EXCEPTION CAUGHT BY PHYSICAL VBAR_EL1!" :
		      (step == 777) ? "Step 777: CALIBRATION TEST PATTERN (survived reboot!)" : "Unknown",
		cur_el, (cur_el >> 2) & 3,
		tcr_el1, (tcr_el1 >> 7) & 1, tcr_el1 & 0x3f,
		ttbr0_el1,
		tramp_pa,
		cpacr_el1, (cpacr_el1 >> 20) & 3,
		sctlr_orig, sctlr_orig & 1, (sctlr_orig >> 19) & 1,
		sctlr_new,
		target, dtb, pages, pages * 4096,
		esr_el1, (esr_el1 >> 26) & 0x3f, esr_el1 & 0x1ffffff,
		elr_el1, far_el1, spsr_el1, fault_sctlr);
}

static ssize_t kexec_debug_log_store(struct kobject *kobj, struct kobj_attribute *attr, const char *buf, size_t count)
{
	if (kexec_mb_base) {
		writeq(0x4b455845435f4c47ULL, kexec_mb_base);
		writeq(777, kexec_mb_base + 8);
		writeq(0xdeadbeefcafebabeULL, kexec_mb_base + 16);
		dsb(sy);
		pr_info("kexec_debug: wrote uncached calibration test pattern (Step 777) to 0x%llx\n", KEXEC_MB_PHYS);
	}
	return count;
}

static struct kobj_attribute kexec_debug_log_attr = __ATTR_RW(kexec_debug_log);

#define KEXEC_SECURE_PAGE_MAGIC 0xEEEEEEEEUL
#define KEXEC_SCAN_PFN_START    0x80000UL   /* 0x80000000 */
#define KEXEC_SCAN_PFN_END      0x280000UL  /* 0x280000000 (8GB SM8350 DRAM end) */

static int kexec_secure_pages_show(struct seq_file *m, void *v)
{
	unsigned long pfn;
	unsigned long total_pages = 0;
	unsigned long total_runs = 0;
	unsigned long run_start = 0;
	unsigned long run_pages = 0;

	for (pfn = KEXEC_SCAN_PFN_START; pfn < KEXEC_SCAN_PFN_END; pfn++) {
		bool is_sec = false;

		if ((pfn & 0xffffUL) == 0)
			cond_resched();

		if (pfn_valid(pfn)) {
			struct page *pg = pfn_to_page(pfn);
			if (page_private(pg) == KEXEC_SECURE_PAGE_MAGIC)
				is_sec = true;
		}

		if (is_sec) {
			if (run_pages == 0)
				run_start = pfn;
			run_pages++;
			total_pages++;
		} else if (run_pages > 0) {
			seq_printf(m, "0x%016llx 0x%016llx %lu\n",
				   (u64)run_start << PAGE_SHIFT,
				   (u64)run_pages << PAGE_SHIFT,
				   run_pages);
			total_runs++;
			run_pages = 0;
		}
	}

	if (run_pages > 0) {
		seq_printf(m, "0x%016llx 0x%016llx %lu\n",
			   (u64)run_start << PAGE_SHIFT,
			   (u64)run_pages << PAGE_SHIFT,
			   run_pages);
		total_runs++;
	}

	seq_printf(m, "# total_secure_pages=%lu (%lu KB) total_runs=%lu\n",
		   total_pages, (total_pages * PAGE_SIZE) >> 10, total_runs);
	return 0;
}

static struct proc_dir_entry *kexec_secure_pages_proc;
static struct proc_dir_entry *kexec_dm_key_proc;

struct kexec_default_key_c {
	struct dm_dev *dev;
	sector_t start;
	const char *cipher_string;
	u64 iv_offset;
	unsigned int sector_size;
	unsigned int sector_bits;
	struct blk_crypto_key key;
	bool is_hw_wrapped;
	u64 max_dun;
};

__attribute__((no_sanitize("cfi")))
static int kexec_dm_key_show(struct seq_file *m, void *v)
{
	typedef struct mapped_device *(*dm_get_md_fn)(dev_t dev);
	typedef struct dm_table *(*dm_get_live_table_fn)(struct mapped_device *md, int *srcu_idx);
	typedef void (*dm_put_live_table_fn)(struct mapped_device *md, int srcu_idx);
	typedef struct dm_target *(*dm_table_get_target_fn)(struct dm_table *t, unsigned int index);
	typedef void (*dm_put_fn)(struct mapped_device *md);

	dm_get_md_fn fn_get_md = (dm_get_md_fn)find_symbol_via_kprobe("dm_get_md");
	dm_get_live_table_fn fn_get_tbl = (dm_get_live_table_fn)find_symbol_via_kprobe("dm_get_live_table");
	dm_put_live_table_fn fn_put_tbl = (dm_put_live_table_fn)find_symbol_via_kprobe("dm_put_live_table");
	dm_table_get_target_fn fn_get_tgt = (dm_table_get_target_fn)find_symbol_via_kprobe("dm_table_get_target");
	dm_put_fn fn_put = (dm_put_fn)find_symbol_via_kprobe("dm_put");
	unsigned int minor;
	int found = 0;

	if (!fn_get_md || !fn_get_tbl || !fn_put_tbl || !fn_get_tgt || !fn_put) {
		seq_printf(m, "# error: missing dm symbols (%p %p %p %p %p)\n",
			   fn_get_md, fn_get_tbl, fn_put_tbl, fn_get_tgt, fn_put);
		return 0;
	}

	for (minor = 0; minor < 64; minor++) {
		struct mapped_device *md = fn_get_md(MKDEV(253, minor));
		struct dm_table *tbl;
		struct dm_target *ti;
		int srcu_idx = 0;

		if (!md)
			continue;

		tbl = fn_get_tbl(md, &srcu_idx);
		if (tbl) {
			ti = fn_get_tgt(tbl, 0);
			if (ti && ti->type && ti->type->name &&
			    !strcmp(ti->type->name, "default-key") &&
			    ti->private) {
				struct kexec_default_key_c *dkc = ti->private;
				unsigned int i;

				if (dkc->sector_size == 4096 &&
				    dkc->sector_bits == 12 &&
				    dkc->key.data_unit_size == 4096 &&
				    dkc->key.data_unit_size_bits == 12 &&
				    dkc->key.size > 0 &&
				    dkc->key.size <= BLK_CRYPTO_MAX_WRAPPED_KEY_SIZE) {
					seq_printf(m, "dm-%u %llu %s %llu %llu %u %u %u ",
						   minor,
						   (unsigned long long)ti->len,
						   dkc->cipher_string ? dkc->cipher_string : "unknown",
						   (unsigned long long)dkc->iv_offset,
						   (unsigned long long)dkc->start,
						   dkc->sector_size,
						   dkc->key.is_hw_wrapped ? 1U : 0U,
						   dkc->key.size);
					for (i = 0; i < dkc->key.size; i++)
						seq_printf(m, "%02x", dkc->key.raw[i]);
					seq_putc(m, '\n');
					found++;
				} else {
					seq_printf(m, "# dm-%u default-key layout mismatch: ss=%u sb=%u dus=%u dusb=%u ks=%u hw=%u\n",
						   minor, dkc->sector_size, dkc->sector_bits,
						   dkc->key.data_unit_size, dkc->key.data_unit_size_bits,
						   dkc->key.size, dkc->key.is_hw_wrapped ? 1U : 0U);
				}
			}
			fn_put_tbl(md, srcu_idx);
		}
		fn_put(md);
	}

	if (!found)
		seq_puts(m, "# no default-key dm target found\n");
	return 0;
}

static int __init
kexecmod_arm64_init(void)
{
	int err;

	/* Load compatibility layer */
	if ((err = machine_kexec_compat_load(detect_el2, shim_hyp)) != 0) {
		pr_err("Failed to load: %d\n", err);
		return err;
	}

	/* Build identity map for MMU */
	if ((err = kexec_idmap_setup()) != 0) {
		pr_err("Failed to setup idmap: %d\n", err);
		machine_kexec_compat_unload();
		return err;
	}

	/* Map uncached hardware mailbox at qcom,debug_memory (0xffb00000) */
	kexec_mb_base = ioremap(KEXEC_MB_PHYS, 0x1000);
	if (!kexec_mb_base) {
		pr_warn("Failed to ioremap(0x%llx, 0x1000) for kexec mailbox\n", KEXEC_MB_PHYS);
	} else {
		pr_info("Mapped uncached kexec mailbox at 0x%llx -> %p\n", KEXEC_MB_PHYS, kexec_mb_base);
	}

	/* Expose hardware mailbox to sysfs */
	if (sysfs_create_file(kernel_kobj, &kexec_debug_log_attr.attr) != 0) {
		pr_warn("Failed to create /sys/kernel/kexec_debug_log\n");
	}

	kexec_secure_pages_proc = proc_create_single("kexec_secure_pages", 0444, NULL,
						     kexec_secure_pages_show);
	if (!kexec_secure_pages_proc) {
		pr_warn("Failed to create /proc/kexec_secure_pages\n");
	}

	kexec_dm_key_proc = proc_create_single("kexec_dm_key", 0400, NULL,
					       kexec_dm_key_show);
	if (!kexec_dm_key_proc) {
		pr_warn("Failed to create /proc/kexec_dm_key\n");
	}

	return 0;
}

module_init(kexecmod_arm64_init)

static void __exit
kexecmod_arm64_exit(void)
{
	if (kexec_dm_key_proc) {
		remove_proc_entry("kexec_dm_key", NULL);
		kexec_dm_key_proc = NULL;
	}
	if (kexec_secure_pages_proc) {
		remove_proc_entry("kexec_secure_pages", NULL);
		kexec_secure_pages_proc = NULL;
	}
	sysfs_remove_file(kernel_kobj, &kexec_debug_log_attr.attr);
	if (kexec_mb_base) {
		iounmap(kexec_mb_base);
		kexec_mb_base = NULL;
	}
	kexec_idmap_free();

	/* Unload compatibility layer */
	machine_kexec_compat_unload();
}

module_exit(kexecmod_arm64_exit);
