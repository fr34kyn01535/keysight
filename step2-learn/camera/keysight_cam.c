/* keysight-cam: hands pictures of the Steam Frame's tracking cameras to KeySight.
 *
 * The cameras belong to SteamVR's tracking service (XRService). This program borrows
 * the picture buffers that service already has open (pidfd_getfd) and maps them read
 * only. It changes no camera setting, loads nothing into the service, writes no file
 * and has no network code. The system allows borrowing only with CAP_SYS_PTRACE, which
 * the user gives to this file once; it is dropped as soon as the buffers are mapped.
 *
 * stdout: 4 letters + uint32. At the start "REDY" + number of buffers, or an error:
 *   EPRM no permission, ENOX no tracking service, ENOB no camera buffers.
 * Every 'g' on stdin is answered with "PICS" + n, then n times: uint32 width, uint32
 * height, width * height grey bytes. It ends when stdin closes
 * or KeySight is gone.
 *
 * Build on the headset: camera/build.sh
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/capability.h>
#include <linux/dma-buf.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#ifndef SERVICE
#define SERVICE "XRService"
#endif
#define W 1056
#define H 1024
#define SIZE (1152 * 1024 * 3 / 2) /* what the service allocates for one picture */
#define MAX_BUFS 96
#define MAX_PICS 6
#define PROBES 256

typedef struct {
    int fd;
    ino_t ino;
    const uint8_t *px;
    uint32_t hash, seen;
    int mean, changed, taken;
    int64_t at;
} buf_t;

static buf_t bufs[MAX_BUFS];
static int nbufs;
static uint8_t *pics[MAX_PICS];
static int pic_mean[MAX_PICS];

static int64_t now_us(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000LL + t.tv_nsec / 1000;
}

static void put(const void *p, size_t n) {
    if (fwrite(p, 1, n, stdout) != n) exit(0);
}

static void say(const char *tag, uint32_t n) {
    put(tag, 4);
    put(&n, 4);
    fflush(stdout);
}

/* The tracking service of this same user. */
static int find_service(void) {
    DIR *d = opendir("/proc");
    struct dirent *e;
    int pid = 0;
    while (d && !pid && (e = readdir(d))) {
        char path[64], arg[256] = "";
        struct stat st;
        if (!isdigit((unsigned char)e->d_name[0])) continue;
        snprintf(path, sizeof path, "/proc/%.20s", e->d_name);
        if (stat(path, &st) || st.st_uid != getuid()) continue;
        snprintf(path, sizeof path, "/proc/%.20s/cmdline", e->d_name);
        int f = open(path, O_RDONLY | O_CLOEXEC);
        if (f < 0) continue;
        ssize_t n = read(f, arg, sizeof arg - 1);
        close(f);
        if (n <= 0) continue;
        const char *base = strrchr(arg, '/');
        if (!strcmp(base ? base + 1 : arg, SERVICE)) pid = atoi(e->d_name);
    }
    if (d) closedir(d);
    return pid;
}

static int borrow(int pid, int *denied) {
    int pidfd = (int)syscall(SYS_pidfd_open, pid, 0u);
    char path[64], link[64];
    snprintf(path, sizeof path, "/proc/%d/fd", pid);
    DIR *d = opendir(path);
    struct dirent *e;
    if (pidfd < 0 || !d) {
        *denied = 1;
        return -1;
    }
    while ((e = readdir(d)) && nbufs < MAX_BUFS) {
        ssize_t n = readlinkat(dirfd(d), e->d_name, link, sizeof link - 1);
        if (n <= 0) continue;
        link[n] = 0;
        if (strncmp(link, "/dmabuf", 7)) continue;
        int fd = (int)syscall(SYS_pidfd_getfd, pidfd, atoi(e->d_name), 0u);
        if (fd < 0) {
            if (errno == EPERM) *denied = 1;
            continue;
        }
        struct stat st;
        int use = lseek(fd, 0, SEEK_END) == SIZE && !fstat(fd, &st);
        for (int i = 0; use && i < nbufs; i++) use = bufs[i].ino != st.st_ino;
        void *m = use ? mmap(NULL, SIZE, PROT_READ, MAP_SHARED, fd, 0) : MAP_FAILED;
        if (m == MAP_FAILED) {
            close(fd);
            continue;
        }
        bufs[nbufs++] = (buf_t){.fd = fd, .ino = st.st_ino, .px = m};
    }
    closedir(d);
    return pidfd;
}

static void drop_rights(void) {
    struct __user_cap_header_struct h = {_LINUX_CAPABILITY_VERSION_3, 0};
    struct __user_cap_data_struct none[2] = {{0}};
    if (syscall(SYS_capset, &h, none) || prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)) exit(1);
}

static void cpu_access(const buf_t *b, int begin) {
    struct dma_buf_sync s = {DMA_BUF_SYNC_READ | (begin ? DMA_BUF_SYNC_START : DMA_BUF_SYNC_END)};
    ioctl(b->fd, DMA_BUF_IOCTL_SYNC, &s);
}

/* A few hundred spots spread over the picture tell whether it changed. */
static uint32_t probe(buf_t *b) {
    uint32_t h = 2166136261u;
    int sum = 0;
    cpu_access(b, 1);
    for (int i = 0; i < PROBES; i++) {
        uint8_t v = b->px[(size_t)(i * (H - 1) / (PROBES - 1)) * W + 128 + (i * 379) % 800];
        h = (h ^ v) * 16777619u;
        sum += v;
    }
    cpu_access(b, 0);
    b->mean = sum / PROBES;
    return h;
}

/* Collects the new pictures of the next 120 ms and keeps the brightest: the service
 * also takes very dark ones in between, for the lights of the controllers. */
static void answer(void) {
    int n = 0;
    int64_t start = now_us();
    for (int i = 0; i < nbufs; i++) {
        bufs[i].hash = probe(&bufs[i]);
        bufs[i].changed = bufs[i].taken = 0;
    }
    while (now_us() - start < 120000) {
        for (int i = 0; i < nbufs; i++) {
            buf_t *b = &bufs[i];
            if (b->taken) continue;
            uint32_t h = probe(b);
            if (h != b->hash) {
                b->hash = h;
                b->changed = 1;
                b->at = now_us();
            } else if (b->changed && now_us() - b->at > 9000) { /* complete */
                int slot = n;
                b->taken = 1;
                if (n == MAX_PICS) {
                    slot = 0;
                    for (int k = 1; k < n; k++)
                        if (pic_mean[k] < pic_mean[slot]) slot = k;
                    if (pic_mean[slot] >= b->mean) continue;
                }
                cpu_access(b, 1);
                memcpy(pics[slot], b->px, W * H);
                cpu_access(b, 0);
                if (probe(b) != h) continue; /* overwritten meanwhile */
                pic_mean[slot] = b->mean;
                if (n < MAX_PICS) n++;
            }
        }
        usleep(1500);
    }
    say("PICS", (uint32_t)n);
    for (int i = 0; i < n; i++) {
        uint32_t size[2] = {W, H};
        put(size, sizeof size);
        put(pics[i], W * H);
    }
    fflush(stdout);
}

int main(void) {
    int denied = 0;
    pid_t game = getppid();
    int pid = find_service();
    if (!pid) return say("ENOX", 0), 1;
    int pidfd = borrow(pid, &denied);
    drop_rights();
    if (!nbufs) return say(denied ? "EPRM" : "ENOB", 0), 1;
    for (int i = 0; i < MAX_PICS; i++)
        if (!(pics[i] = malloc(W * H))) return 1;
    say("REDY", (uint32_t)nbufs);
    for (;;) {
        struct pollfd p[2] = {{0, POLLIN, 0}, {pidfd, POLLIN, 0}};
        char c;
        int ready = poll(p, 2, 500);
        if (getppid() != game) return 0; /* KeySight is gone */
        if (ready <= 0) continue;
        if (p[1].revents) return 0; /* the service stopped */
        if (p[0].revents) {
            if (read(0, &c, 1) != 1) return 0;
            if (c == 'g') answer();
        }
    }
}
