/*
 * dm_setup.c - Static ARM64 Device Mapper helper pinned to Linux 5.4 DM ioctl v4.41.
 * Supports:
 *   dm_setup default-key <ro|rw> <name> <len_sec> <cipher> <hex_key> <bdev> <start_sec>
 *   dm_setup linear <ro|rw> <name> <bdev> <extents_file>
 *
 * Prints "<major>:<minor>" to stdout on success.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <linux/dm-ioctl.h>

#define K54_DM_MAJOR 4
#define K54_DM_MINOR 41
#define K54_DM_PATCH 0

static void init_dmi(struct dm_ioctl *dmi, const char *name, uint32_t data_size, int readonly) {
    memset(dmi, 0, data_size);
    dmi->version[0] = K54_DM_MAJOR;
    dmi->version[1] = K54_DM_MINOR;
    dmi->version[2] = K54_DM_PATCH;
    dmi->data_size = data_size;
    dmi->data_start = sizeof(struct dm_ioctl);
    dmi->flags = readonly ? DM_READONLY_FLAG : 0;
    strncpy(dmi->name, name, DM_NAME_LEN - 1);
}

static int parse_ro(const char *mode, int *ro_out) {
    if (strcmp(mode, "ro") == 0) { *ro_out = 1; return 0; }
    if (strcmp(mode, "rw") == 0) { *ro_out = 0; return 0; }
    fprintf(stderr, "[-] Mode must be 'ro' or 'rw', got '%s'\n", mode);
    return -1;
}

static int open_dm_ctl(void) {
    int fd = open("/dev/mapper/control", O_RDWR);
    if (fd < 0) fd = open("/dev/device-mapper", O_RDWR);
    if (fd < 0) perror("open dm-control");
    return fd;
}

static int finalize_dm(int fd, uint8_t *buf, size_t bufsz, const char *name, uint32_t tgt_cnt, int readonly) {
    struct dm_ioctl *dmi = (struct dm_ioctl *)buf;
    dmi->target_count = tgt_cnt;
    if (ioctl(fd, DM_TABLE_LOAD, dmi) < 0) {
        fprintf(stderr, "[-] DM_TABLE_LOAD(%s) failed: %s\n", name, strerror(errno));
        return -1;
    }

    init_dmi(dmi, name, (uint32_t)bufsz, readonly);
    if (ioctl(fd, DM_DEV_SUSPEND, dmi) < 0) {
        fprintf(stderr, "[-] DM_DEV_SUSPEND(%s) failed: %s\n", name, strerror(errno));
        return -1;
    }

    unsigned int maj = (unsigned int)((dmi->dev >> 8) & 0xfff);
    unsigned int min = (unsigned int)((dmi->dev & 0xff) | ((dmi->dev >> 12) & 0xfff00));
    printf("%u:%u\n", maj, min);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 5) {
        fprintf(stderr, "Usage:\n"
                        "  %s default-key <ro|rw> <name> <len_sec> <cipher> <hex_key> <bdev> <start_sec>\n"
                        "  %s linear <ro|rw> <name> <bdev> <extents_file>\n", argv[0], argv[0]);
        return 1;
    }

    int readonly = 1;
    if (parse_ro(argv[2], &readonly) < 0) return 1;

    int fd = open_dm_ctl();
    if (fd < 0) return 1;

    const size_t bufsz = 524288;
    uint8_t *buf = calloc(1, bufsz);
    if (!buf) { perror("calloc"); close(fd); return 1; }
    struct dm_ioctl *dmi = (struct dm_ioctl *)buf;

    if (strcmp(argv[1], "default-key") == 0) {
        if (argc != 9) {
            fprintf(stderr, "[-] default-key requires 7 args\n");
            free(buf); close(fd); return 1;
        }
        const char *name = argv[3];
        unsigned long long len_sec = strtoull(argv[4], NULL, 0);
        const char *cipher = argv[5];
        const char *hex_key = argv[6];
        const char *bdev = argv[7];
        unsigned long long start_sec = strtoull(argv[8], NULL, 0);

        init_dmi(dmi, name, (uint32_t)bufsz, readonly);
        if (ioctl(fd, DM_DEV_CREATE, dmi) < 0) {
            perror("DM_DEV_CREATE");
            free(buf); close(fd); return 1;
        }

        init_dmi(dmi, name, (uint32_t)bufsz, readonly);
        struct dm_target_spec *tgt = (struct dm_target_spec *)(buf + dmi->data_start);
        memset(tgt, 0, sizeof(*tgt));
        tgt->sector_start = 0;
        tgt->length = len_sec;
        strncpy(tgt->target_type, "default-key", DM_MAX_TYPE_NAME - 1);
        char *params = (char *)(tgt + 1);
        int plen = snprintf(params, 1024,
                            "%s %s 0 %s %llu 4 allow_discards sector_size:4096 iv_large_sectors wrappedkey_v0",
                            cipher, hex_key, bdev, start_sec);
        tgt->next = (uint32_t)((sizeof(*tgt) + (size_t)plen + 1 + 7) & ~7ULL);

        int rc = finalize_dm(fd, buf, bufsz, name, 1, readonly);
        free(buf); close(fd);
        return (rc == 0) ? 0 : 1;
    } else if (strcmp(argv[1], "linear") == 0) {
        if (argc != 6) {
            fprintf(stderr, "[-] linear requires 4 args\n");
            free(buf); close(fd); return 1;
        }
        const char *name = argv[3];
        const char *bdev = argv[4];
        const char *ext_path = argv[5];

        FILE *f = fopen(ext_path, "r");
        if (!f) { perror(ext_path); free(buf); close(fd); return 1; }

        init_dmi(dmi, name, (uint32_t)bufsz, readonly);
        if (ioctl(fd, DM_DEV_CREATE, dmi) < 0) {
            perror("DM_DEV_CREATE");
            fclose(f); free(buf); close(fd); return 1;
        }

        init_dmi(dmi, name, (uint32_t)bufsz, readonly);
        size_t off = dmi->data_start;
        uint32_t cnt = 0;
        char line[256];
        while (fgets(line, sizeof(line), f)) {
            unsigned long long lsec = 0, nsec = 0, psec = 0;
            if (line[0] == '#' || line[0] == '\n') continue;
            if (sscanf(line, "%llu %llu %llu", &lsec, &nsec, &psec) != 3) continue;
            if (off + sizeof(struct dm_target_spec) + 128 >= bufsz) {
                fprintf(stderr, "[-] Too many extents for buffer (%u)\n", cnt);
                fclose(f); free(buf); close(fd); return 1;
            }
            struct dm_target_spec *tgt = (struct dm_target_spec *)(buf + off);
            memset(tgt, 0, sizeof(*tgt));
            tgt->sector_start = lsec;
            tgt->length = nsec;
            strncpy(tgt->target_type, "linear", DM_MAX_TYPE_NAME - 1);
            char *params = (char *)(tgt + 1);
            int plen = snprintf(params, 128, "%s %llu", bdev, psec);
            uint32_t step = (uint32_t)((sizeof(*tgt) + (size_t)plen + 1 + 7) & ~7ULL);
            tgt->next = step;
            off += step;
            cnt++;
        }
        fclose(f);
        if (cnt == 0) {
            fprintf(stderr, "[-] No extents in %s\n", ext_path);
            free(buf); close(fd); return 1;
        }

        int rc = finalize_dm(fd, buf, bufsz, name, cnt, readonly);
        free(buf); close(fd);
        return (rc == 0) ? 0 : 1;
    }

    fprintf(stderr, "[-] Unknown command: %s\n", argv[1]);
    free(buf); close(fd);
    return 1;
}
