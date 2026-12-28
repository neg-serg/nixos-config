#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#ifndef SYS_syslog
#define SYS_syslog 103
#endif

#define SLOT_BYTES (1024 * 1024)
#define TAIL_BYTES (1024 * 1024 - 1024)
#define MAGIC "NKTRC01\n"
#define LOOP_SECS 150

static char block_buf[SLOT_BYTES];

static double mono_now(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

static size_t read_ring(char *dst, size_t cap)
{
    const char *mock = getenv("KEXEC_SHIM_KMSG_FILE");
    if (mock && *mock) {
        int mfd = open(mock, O_RDONLY);
        if (mfd < 0)
            return (size_t)snprintf(dst, cap, "mock open failed errno=%d\n", errno);
        ssize_t n = read(mfd, dst, cap - 1);
        close(mfd);
        return n > 0 ? (size_t)n : 0;
    }

    long sz = syscall(SYS_syslog, 10, NULL, 0);
    if (sz < 65536)
        sz = 262144;
    if (sz > 8 * 1024 * 1024)
        sz = 8 * 1024 * 1024;
    char *raw = malloc((size_t)sz + 16);
    if (!raw)
        return (size_t)snprintf(dst, cap, "klog malloc failed\n");
    long n = syscall(SYS_syslog, 3, raw, sz);
    if (n < 0) {
        free(raw);
        return (size_t)snprintf(dst, cap, "klogctl read failed errno=%d\n", errno);
    }
    size_t copy = (size_t)n < cap ? (size_t)n : cap;
    memcpy(dst, raw + (size_t)n - copy, copy);
    free(raw);
    return copy;
}

static void write_slot(int fd, long offset, const char *phase)
{
    memset(block_buf, 0, SLOT_BYTES);
    int hlen = snprintf(block_buf, SLOT_BYTES, MAGIC "phase=%s mono=%.3f\n", phase, mono_now());
    if (hlen < 0)
        hlen = 0;
    size_t cap = TAIL_BYTES;
    size_t room = (size_t)hlen < cap ? cap - (size_t)hlen : 0;
    char *ring = malloc(cap + 16);
    if (!ring)
        return;
    size_t n = read_ring(ring, cap);
    if (n > room)
        n = room;
    memcpy(block_buf + hlen, ring, n);
    free(ring);

    size_t pos = 0;
    while (pos < SLOT_BYTES) {
        ssize_t w = pwrite(fd, block_buf + pos, SLOT_BYTES - pos, offset + (off_t)pos);
        if (w <= 0)
            break;
        pos += (size_t)w;
    }
    fsync(fd);
}

int main(int argc, char **argv)
{
    const char *dev = getenv("kexec_trace_dev");
    const char *offs = getenv("kexec_trace_offset");
    int noexec = getenv("KEXEC_SHIM_NOEXEC") != NULL;

    if (argc >= 3) {
        dev = argv[1];
        offs = argv[2];
    }

    mount("devtmpfs", "/dev", "devtmpfs", 0, NULL);
    mount("sysfs", "/sys", "sysfs", 0, NULL);

    int kmsgfd = open("/dev/kmsg", O_WRONLY);
    if (kmsgfd >= 0) {
        char note[256];
        int n = snprintf(note, sizeof(note),
            "kexec-init-shim: started pid=%d argc=%d dev=%s offs=%s\n",
            (int)getpid(), argc, dev ? dev : "(null)", offs ? offs : "(null)");
        write(kmsgfd, note, (size_t)n);
        close(kmsgfd);
    }

    if (!dev || !offs) {
        if (!noexec) {
            char *const init_argv[] = { "/init", NULL };
            execv("/init", init_argv);
        }
        return 0;
    }

    long offset = atol(offs);
    long expected_size = 0;
    const char *esz = getenv("kexec_trace_size");
    if (esz)
        expected_size = atol(esz);

    const char *chosen_dev = dev;
    int fd = -1;
    char found_path[256];
    if (dev) {
        int probe = open(dev, O_RDONLY);
        if (probe >= 0) {
            off_t sz = lseek(probe, 0, SEEK_END);
            close(probe);
            if (expected_size <= 0 || sz == (off_t)expected_size)
                fd = open(dev, O_WRONLY);
        }
    }
    if (fd < 0 && expected_size > 0) {
        glob_t g;
        if (glob("/dev/nvme*n*p*", 0, NULL, &g) == 0) {
            for (size_t i = 0; i < g.gl_pathc; i++) {
                int probe = open(g.gl_pathv[i], O_RDONLY);
                if (probe < 0)
                    continue;
                off_t sz = lseek(probe, 0, SEEK_END);
                close(probe);
                if (sz == (off_t)expected_size) {
                    snprintf(found_path, sizeof(found_path), "%s", g.gl_pathv[i]);
                    chosen_dev = found_path;
                    fd = open(found_path, O_WRONLY);
                    if (fd >= 0)
                        break;
                }
            }
        }
        globfree(&g);
    }
    if (fd < 0) {
        if (!noexec) {
            char *const init_argv[] = { "/init", NULL };
            execv("/init", init_argv);
        }
        return 1;
    }

    write_slot(fd, offset, "start");

    if (noexec) {
        for (int i = 0; i < 3; i++) {
            usleep(200000);
            write_slot(fd, offset, "loop");
        }
        close(fd);
        return 0;
    }

    pid_t pid = fork();
    if (pid == 0) {
        double start = mono_now();
        while (mono_now() - start < LOOP_SECS) {
            usleep(2000000);
            write_slot(fd, offset, "loop");
        }
        close(fd);
        _exit(0);
    }

    char *const init_argv[] = { "/init", NULL };
    execv("/init", init_argv);
    write_slot(fd, offset, "execv-init-failed");
    close(fd);
    _exit(127);
}
