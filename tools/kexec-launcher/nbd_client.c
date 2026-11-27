/*
 * nbd_client.c - Tiny static ARM64 NBD client for Xperia kexec initrd.
 * Usage: nbd_client <server_ip> <port> <export_name> <nbd_dev>
 * Connects to nbd_server.py, completes the 1-line handshake, configures the kernel
 * /dev/nbdX device, forks into background, and runs NBD_DO_IT.
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <linux/nbd.h>

#ifndef NBD_FLAG_HAS_FLAGS
#define NBD_FLAG_HAS_FLAGS  (1 << 0)
#define NBD_FLAG_READ_ONLY  (1 << 1)
#define NBD_FLAG_SEND_FLUSH (1 << 2)
#define NBD_FLAG_SEND_TRIM  (1 << 5)
#endif

int main(int argc, char **argv) {
    if (argc != 5) {
        fprintf(stderr, "Usage: %s <ip> <port> <export> </dev/nbdX>\n", argv[0]);
        return 1;
    }
    const char *ip = argv[1];
    int port = atoi(argv[2]);
    const char *exp = argv[3];
    const char *dev = argv[4];

    int sock = socket(AF_INET, SOCK_STREAM, 0);
    if (sock < 0) { perror("socket"); return 1; }

    int one = 1;
    setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    int rbuf = 1024 * 1024;
    setsockopt(sock, SOL_SOCKET, SO_RCVBUF, &rbuf, sizeof(rbuf));
    setsockopt(sock, SOL_SOCKET, SO_SNDBUF, &rbuf, sizeof(rbuf));
    struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
    setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons((uint16_t)port);
    if (inet_pton(AF_INET, ip, &sa.sin_addr) != 1) {
        fprintf(stderr, "Invalid IP: %s\n", ip);
        return 1;
    }

    if (connect(sock, (struct sockaddr *)&sa, sizeof(sa)) < 0) {
        perror("connect");
        return 1;
    }

    char req[128];
    int n = snprintf(req, sizeof(req), "EXPORT %s\n", exp);
    if (write(sock, req, (size_t)n) != n) { perror("write handshake"); return 1; }

    char resp[128];
    size_t pos = 0;
    while (pos < sizeof(resp) - 1) {
        ssize_t r = read(sock, resp + pos, 1);
        if (r <= 0) { fprintf(stderr, "EOF reading handshake\n"); return 1; }
        if (resp[pos] == '\n') { resp[pos] = '\0'; break; }
        pos++;
    }
    resp[sizeof(resp) - 1] = '\0';

    unsigned long long size_bytes = 0;
    int ro = 0;
    if (sscanf(resp, "SIZE %llu %d", &size_bytes, &ro) != 2 || size_bytes == 0) {
        fprintf(stderr, "Handshake failed: %s\n", resp);
        return 1;
    }

    /* Clear connect/handshake timeouts so idle NBD_DO_IT never times out */
    struct timeval tv_zero = { .tv_sec = 0, .tv_usec = 0 };
    setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv_zero, sizeof(tv_zero));
    setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv_zero, sizeof(tv_zero));

    int nbd = open(dev, O_RDWR);
    if (nbd < 0) { perror(dev); return 1; }

    unsigned long blksize = 4096;
    unsigned long blocks = (unsigned long)(size_bytes / blksize);
    unsigned long flags = NBD_FLAG_HAS_FLAGS | NBD_FLAG_SEND_FLUSH | NBD_FLAG_SEND_TRIM;
    if (ro) flags |= NBD_FLAG_READ_ONLY;

    ioctl(nbd, NBD_CLEAR_SOCK);
    if (ioctl(nbd, NBD_SET_BLKSIZE, blksize) < 0) { perror("NBD_SET_BLKSIZE"); return 1; }
    if (ioctl(nbd, NBD_SET_SIZE_BLOCKS, blocks) < 0) { perror("NBD_SET_SIZE_BLOCKS"); return 1; }
    ioctl(nbd, NBD_SET_FLAGS, flags);
    ioctl(nbd, NBD_SET_TIMEOUT, 30);
    if (ioctl(nbd, NBD_SET_SOCK, sock) < 0) { perror("NBD_SET_SOCK"); return 1; }

    printf("[+] NBD attached %s -> %s (%llu MiB, ro=%d)\n", exp, dev, size_bytes >> 20, ro);
    fflush(stdout);

    pid_t pid = fork();
    if (pid < 0) { perror("fork"); return 1; }
    if (pid > 0) {
        /* Parent returns immediately so init script can mount /dev/nbdX */
        usleep(100000);
        return 0;
    }

    /* Child stays alive serving kernel NBD_DO_IT */
    setsid();
    ioctl(nbd, NBD_DO_IT);
    ioctl(nbd, NBD_CLEAR_QUE);
    ioctl(nbd, NBD_CLEAR_SOCK);
    close(nbd);
    close(sock);
    return 0;
}
