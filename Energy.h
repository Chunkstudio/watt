#include <libproc.h>
#include <sys/resource.h>
#include <unistd.h>
static inline int watt_read(int pid, uint64_t *start, uint64_t *energy) {
    struct proc_bsdinfo info = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info)
        || info.pbi_uid != getuid()) return 0;
    struct rusage_info_v6 r = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&r)) return 0;
    *start = r.ri_proc_start_abstime;
    *energy = r.ri_energy_nj;
    return 1;
}
