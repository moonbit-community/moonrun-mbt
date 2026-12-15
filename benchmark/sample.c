// Darwin process-tree metrics for run.mbtx. The root is /usr/bin/time.
#include <libproc.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

static int direct, last_child;

static uint64_t sample(pid_t pid, int depth) {
    struct proc_taskinfo info;
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, sizeof info) != sizeof info)
        return 0; // Exited between samples.
    if (depth == 2) {
        ++direct;
        last_child = pid;
    }
    uint64_t bytes = depth ? info.pti_resident_size : 0;
    pid_t children[256] = {0};
    if (proc_listchildpids(pid, children, sizeof children) > 0) {
        for (size_t i = 0; i < 256 && children[i] > 0; ++i)
            bytes += sample(children[i], depth + 1);
    }
    return bytes;
}

// Read only the runner's module argument when one top-level job remains.
static void module_name(pid_t pid, char *name, size_t capacity) {
    int mib[] = {CTL_KERN, KERN_PROCARGS2, pid}, argc;
    static char buf[1024 * 1024];
    size_t size = sizeof buf;
    if (sysctl(mib, 3, buf, &size, NULL, 0) || size <= sizeof argc)
        return;
    memcpy(&argc, buf, sizeof argc);
    char *p = buf + sizeof argc, *end = buf + size;
    while (p < end && *p) ++p;
    while (p < end && !*p) ++p;
    const char *prefix = "/_build/wasm/release/test/";
    for (int i = 0; i < argc && p < end; ++i) {
        char *next = memchr(p, 0, end - p);
        if (!next) return;
        char *path = strstr(p, prefix);
        if (path && strstr(path, ".wasm")) {
            snprintf(name, capacity, "%s", path + strlen(prefix));
            return;
        }
        p = next + 1;
    }
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    pid_t root = atoi(argv[1]), previous = 0;
    if (root < 2) return 2;
    char name[1024] = "";
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    while (kill(root, 0) == 0) {
        direct = 0;
        uint64_t bytes = sample(root, 0);
        uint64_t ms = (clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) - start) / 1000000;
        if (direct == 1 && previous != last_child) {
            module_name(last_child, name, sizeof name);
            previous = last_child;
        } else if (direct > 1) {
            name[0] = '\0';
            previous = 0;
        }
        printf("%llu,%llu,%d\n", ms, bytes, direct);
        usleep(20000);
    }
    fprintf(stderr, "%s\n", name);
    return 0;
}
