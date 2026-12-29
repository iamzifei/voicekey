// One-shot measurements of this app only. No sampling timer inside the app.
#include <libproc.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

int main(int argc, char **argv) {
    int pid = argc == 3 ? atoi(argv[1]) : 0;
    int span = argc == 3 ? atoi(argv[2]) : 0;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (pid < 2 || span < 1 || span > 86400 || proc_pidpath(pid, path, sizeof(path)) <= 0 ||
        !strstr(path, "/dji-vibe-mic.app/Contents/MacOS/dji-vibe-mic")) {
        fprintf(stderr, "Usage: Power <dji-vibe-mic PID> <seconds 1..86400>\n");
        return 2;
    }
    mach_timebase_info_data_t f;
    struct rusage_info_v4 a, b;
    if (mach_timebase_info(&f) != KERN_SUCCESS || proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&a))
        return 2;
    if (sleep(span) || proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&b) ||
        b.ri_proc_start_abstime != a.ri_proc_start_abstime) {
        fprintf(stderr, "The measurement was interrupted or the process changed.\n");
        return 1;
    }
    // proc_pid_rusage reports CPU time in mach ticks on Apple silicon.
    double cpu =
        (b.ri_user_time - a.ri_user_time + b.ri_system_time - a.ri_system_time) * (double)f.numer / f.denom / 1e9;
    printf("%ds | CPU %.2f ms (%.4f%% of one core) | physical footprint %.2f -> %.2f MiB | "
           "interrupt wakes %llu | package idle wakes %llu\n",
           span, cpu * 1e3, 100 * cpu / span, a.ri_phys_footprint / 1048576., b.ri_phys_footprint / 1048576.,
           b.ri_interrupt_wkups - a.ri_interrupt_wkups, b.ri_pkg_idle_wkups - a.ri_pkg_idle_wkups);
    return 0;
}
