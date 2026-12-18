#define _GNU_SOURCE
#include <errno.h>
#include <grp.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

/* Benign workloads run with ordinary unprivileged guest credentials. */
int main(int argc, char **argv)
{
    const int warmup = 10000;
    const int samples = 100000;
    struct timespec start, stop;
    int status;
    pid_t child;

    if (argc != 2 || (strcmp(argv[1], "default") && strcmp(argv[1], "restricted")))
        return 2;

    if (setgroups(0, NULL) || setgid(65534) || setuid(65534)) {
        perror("drop privileges");
        return 1;
    }

    /* Compatibility check 1: ordinary subprocess creation without namespaces. */
    child = fork();
    if (child == 0)
        _exit(0);
    if (child < 0 || waitpid(child, &status, 0) != child ||
        !WIFEXITED(status) || WEXITSTATUS(status) != 0)
        return 1;
    printf("NEXUS_COMPAT %s fork_uid65534=ok\n", argv[1]);

    for (int i = 0; i < warmup; ++i)
        syscall(SYS_getpid);

    if (clock_gettime(CLOCK_MONOTONIC, &start))
        return 1;
    for (int i = 0; i < samples; ++i)
        syscall(SYS_getpid);
    if (clock_gettime(CLOCK_MONOTONIC, &stop))
        return 1;

    int64_t elapsed_ns = (int64_t)(stop.tv_sec - start.tv_sec) * 1000000000LL +
                         (int64_t)(stop.tv_nsec - start.tv_nsec);
    if (elapsed_ns <= 0)
        return 1;

    /* Compatibility/security check 2: namespace-dependent workload as UID 65534. */
    int result = unshare(CLONE_NEWUSER | CLONE_NEWNET);
    int error = result < 0 ? errno : 0;
    printf("NEXUS_PROBE %s %u %d %.2f %d\n", argv[1], (unsigned)65534,
           samples, (double)elapsed_ns / (double)samples, error);

    if (strcmp(argv[1], "default") == 0)
        return result == 0 ? 0 : 1;
    return result < 0 && error == ENOSPC ? 0 : 1;
}
