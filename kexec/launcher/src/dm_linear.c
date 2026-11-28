/*
 * dm_linear.c - Tiny static ARM64 read-only dm-linear mapper for mounting stock vendor_a / odm_a
 * from UFS super (/dev/sda83) without full lvm2/dmsetup dependencies.
 * Usage: dm_linear <name> <dev_path> <start_sector_512> <num_sectors_512>
 * Strictly sets DM_READONLY_FLAG (zero writes to UFS!).
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <linux/dm-ioctl.h>

static void init_dmi(struct dm_ioctl *dmi, const char *name, uint32_t data_size) {
    memset(dmi, 0, data_size);
    dmi->version[0] = DM_VERSION_MAJOR;
    dmi->version[1] = DM_VERSION_MINOR;
    dmi->version[2] = DM_VERSION_PATCHLEVEL;
    dmi->data_size = data_size;
    dmi->data_start = sizeof(struct dm_ioctl);
    dmi->flags = DM_READONLY_FLAG;
    strncpy(dmi->name, name, DM_NAME_LEN - 1);
}

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "Usage: %s <name> </dev/sda83> <start_sec> <len_sec>\n", argv[0]);
        return 1;
    }
    const char *name = argv[1];
    const char *bdev = argv[2];
    unsigned long long start_sec = strtoull(argv[3], NULL, 0);
    unsigned long long len_sec   = strtoull(argv[4], NULL, 0);

    int fd = open("/dev/mapper/control", O_RDWR);
    if (fd < 0) fd = open("/dev/device-mapper", O_RDWR);
    if (fd < 0) { perror("open dm-control"); return 1; }

    uint8_t buf[16384];
    struct dm_ioctl *dmi = (struct dm_ioctl *)buf;

    /* 1. Create empty DM device */
    init_dmi(dmi, name, sizeof(buf));
    if (ioctl(fd, DM_DEV_CREATE, dmi) < 0) { perror("DM_DEV_CREATE"); return 1; }

    /* 2. Load strictly READ-ONLY linear target */
    init_dmi(dmi, name, sizeof(buf));
    dmi->target_count = 1;
    struct dm_target_spec *tgt = (struct dm_target_spec *)(buf + dmi->data_start);
    memset(tgt, 0, sizeof(*tgt));
    tgt->sector_start = 0;
    tgt->length = len_sec;
    strncpy(tgt->target_type, "linear", DM_MAX_TYPE_NAME - 1);
    char *params = (char *)(tgt + 1);
    int plen = snprintf(params, 256, "%s %llu", bdev, start_sec);
    tgt->next = (uint32_t)((sizeof(*tgt) + (size_t)plen + 1 + 7) & ~7ULL);

    if (ioctl(fd, DM_TABLE_LOAD, dmi) < 0) { perror("DM_TABLE_LOAD"); return 1; }

    /* 3. Resume DM device */
    init_dmi(dmi, name, sizeof(buf));
    if (ioctl(fd, DM_DEV_SUSPEND, dmi) < 0) { perror("DM_DEV_SUSPEND"); return 1; }

    unsigned int major_num = (unsigned int)((dmi->dev >> 8) & 0xfff);
    unsigned int minor_num = (unsigned int)((dmi->dev & 0xff) | ((dmi->dev >> 12) & 0xfff00));
    printf("[+] Created RO dm-linear '%s' -> %u:%u (%s +%llu len %llu)\n",
           name, major_num, minor_num, bdev, start_sec, len_sec);
    close(fd);
    return 0;
}
