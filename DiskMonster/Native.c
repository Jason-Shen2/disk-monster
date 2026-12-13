#include "Native.h"
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <libproc.h>
#include <limits.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

struct DMToken {
    atomic_bool stop;
};
DMToken *dm_new(void) { return calloc(1, sizeof(DMToken)); }
void dm_cancel(DMToken *t) { atomic_store(&t->stop, true); }
bool dm_cancelled(DMToken *t) { return atomic_load(&t->stop); }
void dm_free(DMToken *t) { free(t); }

bool dm_supports_clones(const char *path) {
    struct statfs filesystem;
    return statfs(path, &filesystem) == 0 && strcmp(filesystem.f_fstypename, "apfs") == 0;
}

// getattrlist packs fields on four-byte boundaries. The data fork has its own allocation
// because different members of a clone group can have different resource forks.
static DMSharedAllocation shared_allocation(const char *path, const struct stat *info, bool check_clones) {
    DMSharedAllocation allocation = {0};
    if (!S_ISREG(info->st_mode) || info->st_blocks <= 0)
        return allocation;
    if (check_clones) {
        struct attrlist attributes = {
            .bitmapcount = ATTR_BIT_MAP_COUNT,
            .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_DEVID | ATTR_CMN_FILEID,
            .fileattr = ATTR_FILE_DATAALLOCSIZE,
            .forkattr = ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_EXT_FLAGS,
        };
        struct __attribute__((packed, aligned(4))) {
            uint32_t length;
            attribute_set_t returned;
            dev_t device;
            uint64_t inode;
            int64_t data_bytes;
            uint64_t clone_id, flags;
        } buffer = {0};
        if (getattrlist(path, &attributes, &buffer, sizeof(buffer),
                        FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED) == 0 &&
            buffer.length >= sizeof(buffer) &&
            (buffer.returned.commonattr & attributes.commonattr) == attributes.commonattr &&
            (buffer.returned.fileattr & attributes.fileattr) == attributes.fileattr &&
            (buffer.returned.forkattr & attributes.forkattr) == attributes.forkattr &&
            buffer.device == info->st_dev && buffer.inode == info->st_ino &&
            (buffer.flags & EF_SHARES_ALL_BLOCKS) && buffer.clone_id != 0 &&
            buffer.data_bytes > 0 && buffer.data_bytes <= info->st_blocks * 512) {
            allocation.clone_id = buffer.clone_id;
            allocation.shared_data_bytes = buffer.data_bytes;
        }
    }
    if (info->st_nlink > 1 || allocation.clone_id != 0) {
        allocation.device = info->st_dev;
        allocation.inode = info->st_ino;
        allocation.allocated_bytes = info->st_blocks * 512;
    }
    return allocation;
}

DMSharedAllocation dm_shared_allocation(const char *path, bool check_clones) {
    struct stat info;
    if (lstat(path, &info) != 0) return (DMSharedAllocation){0};
    return shared_allocation(path, &info, check_clones);
}

typedef struct {
    char path[PATH_MAX];
    size_t length;
    int64_t threshold, total;
    uint64_t count;
    void *context;
    DMVisit visit;
    DMProgress progress;
    DMDirectory directory;
    DMShare share;
    bool check_clones;
} Analysis;

// All walkers stay on the opened volume, never descend through links, and close descriptors on cancellation.
static int64_t walk(int parent, const char *name, dev_t volume, DMToken *t, int *skipped, Analysis *a,
                    unsigned depth) {
    struct stat info;
    if (fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW)) {
        (*skipped)++;
        return 0;
    }
    if ((volume != -1 && info.st_dev != volume) || S_ISLNK(info.st_mode))
        return 0;
    int64_t bytes = info.st_blocks * 512;
    if (a) {
        if (S_ISREG(info.st_mode) && bytes > 0 && a->length < PATH_MAX) {
            DMSharedAllocation allocation = shared_allocation(a->path, &info, a->check_clones);
            if (allocation.allocated_bytes && a->share(a->context, a->path, allocation))
                bytes = 0;
        }
        a->total += bytes;
        if (S_ISREG(info.st_mode) && bytes > a->threshold && a->length < PATH_MAX)
            a->threshold = a->visit(a->context, a->path, bytes);
        if ((++a->count & 4095) == 0)
            a->progress(a->context, a->total, *skipped, a->count, a->length < PATH_MAX ? a->path : NULL);
    }
    if (!S_ISDIR(info.st_mode))
        return bytes;
    int initial_errors = *skipped;
    int fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) {
        (*skipped)++;
        return bytes;
    }
    DIR *dir = fdopendir(fd);
    if (!dir) {
        close(fd);
        (*skipped)++;
        return bytes;
    }
    while (!dm_cancelled(t)) {
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (!entry) {
            if (errno)
                (*skipped)++;
            break;
        }
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."))
            continue;
        size_t mark = a ? a->length : 0;
        if (a) {
            size_t next = mark + 1 + entry->d_namlen;
            if (next < PATH_MAX) {
                a->path[mark] = '/';
                memcpy(a->path + mark + 1, entry->d_name, entry->d_namlen + 1);
            }
            a->length = next;
        }
        bytes += walk(fd, entry->d_name, info.st_dev, t, skipped, a, depth + 1);
        if (a) {
            a->length = mark;
            if (mark < PATH_MAX)
                a->path[mark] = '\0';
        }
    }
    closedir(dir);
    if (a && depth <= 5 && a->length < PATH_MAX && *skipped == initial_errors && !dm_cancelled(t))
        a->directory(a->context, a->path, bytes, depth);
    return bytes;
}
int64_t dm_size(const char *path, DMToken *t, int *skipped) {
    return walk(AT_FDCWD, path, -1, t, skipped, NULL, 0);
}

int64_t dm_analyze(const char *path, DMToken *t, int *skipped, void *context, DMVisit visit,
                   DMProgress progress, DMDirectory directory, DMShare share, int64_t threshold) {
    Analysis a = {.threshold = threshold, .context = context, .visit = visit, .progress = progress,
                  .directory = directory, .share = share, .check_clones = dm_supports_clones(path)};
    a.length = strlcpy(a.path, path, sizeof(a.path));
    int64_t bytes = walk(AT_FDCWD, path, -1, t, skipped, &a, 0);
    if (!dm_cancelled(t))
        progress(context, bytes, *skipped, a.count, NULL);
    return bytes;
}

DMSample dm_sample(void) {
    DMSample s = {0};
    host_cpu_load_info_data_t cpu = {0};
    mach_msg_type_number_t n = HOST_CPU_LOAD_INFO_COUNT;
    mach_port_t host = mach_host_self();
    if (host_statistics(host, HOST_CPU_LOAD_INFO, (host_info_t)&cpu, &n) == KERN_SUCCESS) {
        for (int i = 0; i < CPU_STATE_MAX; i++)
            s.total += cpu.cpu_ticks[i];
        s.busy = s.total - cpu.cpu_ticks[CPU_STATE_IDLE];
    }
    vm_statistics64_data_t vm;
    n = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &n) == KERN_SUCCESS) {
        s.used = ((uint64_t)vm.internal_page_count + vm.wire_count + vm.compressor_page_count -
                  vm.purgeable_count) *
                 vm_kernel_page_size;
    }
    mach_port_deallocate(mach_task_self(), host);
    struct xsw_usage swap = {0};
    size_t length = sizeof(swap);
    if (!sysctlbyname("vm.swapusage", &swap, &length, NULL, 0))
        s.swap = swap.xsu_used;
    // NET_RT_IFLIST2 keeps 64-bit counters on fast links where if_data wraps at 4 GiB.
    int mib[] = {CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0};
    size_t size = 0;
    if (sysctl(mib, 6, NULL, &size, NULL, 0) != 0 || size == 0)
        return s;
    char *buffer = malloc(size);
    if (!buffer)
        return s;
    if (sysctl(mib, 6, buffer, &size, NULL, 0) == 0) {
        for (size_t pos = 0; size - pos >= 4;) {
            struct if_msghdr2 message;
            uint16_t len;
            memcpy(&len, buffer + pos, sizeof(len));
            if (len < 4 || len > size - pos)
                break;
            if (len >= sizeof(message) && buffer[pos + 3] == RTM_IFINFO2) {
                memcpy(&message, buffer + pos, sizeof(message));
                char name[IF_NAMESIZE];
                if (if_indextoname(message.ifm_index, name) && !strncmp(name, "en", 2)) {
                    s.received += message.ifm_data.ifi_ibytes;
                    s.sent += message.ifm_data.ifi_obytes;
                }
            }
            pos += len;
        }
    }
    free(buffer);
    return s;
}

DMTask dm_task(int pid) {
    DMTask result = {0};
    struct proc_taskinfo info;
    if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, sizeof(info)) == sizeof(info)) {
        mach_timebase_info_data_t time;
        mach_timebase_info(&time);
        result.seconds = (info.pti_total_user + info.pti_total_system) * 1e-9 * time.numer / time.denom;
        result.memory = info.pti_resident_size;
        result.threads = info.pti_threadnum;
    }
    return result;
}

DMProcessMetrics dm_process_metrics(int pid) {
    DMProcessMetrics result = {0};
    struct rusage_info_v6 data = {0};
    if (proc_pid_rusage(pid, RUSAGE_INFO_V6, (rusage_info_t *)&data) == 0) {
        result.start = data.ri_proc_start_abstime;
        result.energy_nj = data.ri_energy_nj;
        result.disk_read = data.ri_diskio_bytesread;
        result.disk_write = data.ri_diskio_byteswritten;
        result.measured = true;
        result.energy_available = data.ri_energy_nj > 0;
    }
    return result;
}

int dm_path(int pid, char *buffer, int count) { return proc_pidpath(pid, buffer, count); }
int dm_pids(int *buffer, int count) { return proc_listallpids(buffer, count * sizeof(int)); }
int dm_name(int pid, char *buffer, int count) { return proc_name(pid, buffer, count); }

int dm_core_ticks(DMCoreTicks *out, int count) {
    natural_t cores = 0;
    mach_msg_type_number_t length = 0;
    processor_info_array_t buffer = NULL;
    mach_port_t host = mach_host_self();
    kern_return_t status = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &buffer, &length);
    mach_port_deallocate(mach_task_self(), host);
    if (status != KERN_SUCCESS)
        return 0;
    int available = (int)(length / CPU_STATE_MAX);
    int used = available < count ? available : count;
    for (int i = 0; i < used; i++) {
        integer_t *ticks = buffer + i * CPU_STATE_MAX;
        out[i].busy = (uint32_t)ticks[CPU_STATE_USER] + (uint32_t)ticks[CPU_STATE_SYSTEM] +
                      (uint32_t)ticks[CPU_STATE_NICE];
        out[i].idle = (uint32_t)ticks[CPU_STATE_IDLE];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)buffer, length * sizeof(integer_t));
    return used;
}

int dm_memory_pressure(void) {
    int pressure = 0;
    size_t size = sizeof(pressure);
    return sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, NULL, 0) == 0 ? pressure : 0;
}
