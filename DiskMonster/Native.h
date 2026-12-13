#include <stdbool.h>
#include <stdint.h>
typedef struct DMToken DMToken;
DMToken *dm_new(void);
void dm_cancel(DMToken *token);
bool dm_cancelled(DMToken *token);
void dm_free(DMToken *token);
int64_t dm_size(const char *path, DMToken *token, int *skipped);

typedef struct {
    uint64_t busy, total, used, received, sent, swap;
} DMSample;
DMSample dm_sample(void);
typedef struct {
    uint64_t memory;
    double seconds;
    int threads;
} DMTask;
DMTask dm_task(int pid);

// Single-pass directory analysis. File callbacks return a new lower bound for the top file list.
typedef struct {
    uint64_t inode, clone_id;
    int32_t device;
    int64_t allocated_bytes, shared_data_bytes;
} DMSharedAllocation;
bool dm_supports_clones(const char *path);
DMSharedAllocation dm_shared_allocation(const char *path, bool check_clones);
typedef bool (*DMShare)(void *context, const char *path, DMSharedAllocation allocation);
typedef int64_t (*DMVisit)(void *context, const char *path, int64_t bytes);
typedef void (*DMProgress)(void *context, int64_t bytes, int skipped, uint64_t visited, const char *path);
typedef void (*DMDirectory)(void *context, const char *path, int64_t bytes, unsigned depth);
int64_t dm_analyze(const char *path, DMToken *token, int *skipped, void *context, DMVisit visit,
                   DMProgress progress, DMDirectory directory, DMShare share, int64_t threshold);

typedef struct {
    uint64_t start, energy_nj, disk_read, disk_write;
    bool measured, energy_available;
} DMProcessMetrics;
DMProcessMetrics dm_process_metrics(int pid);
int dm_pids(int *buffer, int count);
int dm_path(int pid, char *buffer, int count);
int dm_name(int pid, char *buffer, int count);

typedef struct {
    uint32_t busy, idle;
} DMCoreTicks;
int dm_core_ticks(DMCoreTicks *out, int count);
int dm_memory_pressure(void);
