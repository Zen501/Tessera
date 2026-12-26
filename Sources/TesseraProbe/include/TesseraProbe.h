#ifndef TESSERA_PROBE_H
#define TESSERA_PROBE_H
#include <stdint.h>
#include <sys/types.h>

// What this Mac is doing: programs, processor, memory, disks, networks and graphics.
// Only calls that any program may make. Nothing here needs a password, and what macOS doesn't tell stays 0.
// Every list function fills at most `max` entries and returns how many it filled.

typedef struct {
    int32_t pid, parent;
    uint32_t user;
    int32_t state;              // 0 running, 1 suspended, 2 ended but not cleaned up
    int32_t threads;
    uint8_t open;               // macOS told the numbers below. It doesn't for other people's programs
    uint8_t translated;         // made for Intel, running through Rosetta
    uint8_t background;         // runs in the background to save energy
    int64_t started;            // seconds since 1970
    uint64_t cpu;               // nanoseconds since it started
    uint64_t cycles;
    uint64_t memory;            // bytes
    uint64_t read, written;     // bytes on disk since it started
    uint64_t energy;            // nanojoules since it started
    char name[40];
} tprobe_process;

typedef struct { uint32_t user, system, idle, nice; } tprobe_core;

typedef struct {
    uint64_t total, app, wired, compressed, cached, free, swap_used, swap_total;
    int32_t pressure;           // 1 normal, 2 warning, 4 critical
} tprobe_memory;

typedef struct {
    char id[32], model[80], medium[24];
    uint64_t size, read, written, busy, operations;     // busy is in nanoseconds
    uint8_t removable;
} tprobe_disk;

typedef struct { char name[24]; uint8_t up; uint64_t received, sent, speed; } tprobe_link;

/// 0...1: everything, painting pixels, and working out shapes.
typedef struct { char model[80]; int32_t cores; double load, render, geometry; uint64_t used, allocated; } tprobe_gpu;
typedef struct { int32_t pid; uint64_t time; } tprobe_gpu_use;

int tprobe_processes(tprobe_process *out, int max);
/// The program that opened this one for the user, such as Safari for one of its pages. 0 when unknown.
pid_t tprobe_owner(pid_t pid);
int tprobe_path(pid_t pid, char *buffer, int size);
int tprobe_user(uint32_t user, char *buffer, int size);
int tprobe_cores(tprobe_core *out, int max);
int tprobe_read_memory(tprobe_memory *out);
void tprobe_counts(int32_t *threads, int32_t *files);
int tprobe_disks(tprobe_disk *out, int max);
int tprobe_links(tprobe_link *out, int max);
int tprobe_address(const char *link, int six, char *buffer, int size);
int tprobe_read_gpu(tprobe_gpu *out);
int tprobe_gpu_uses(tprobe_gpu_use *out, int max);
/// The highest clock of each kind of core in Hz, fastest first. Apple's own chips only.
int tprobe_clocks(uint64_t *out, int max);

/// What this Mac is called in shops, like "MacBook Pro (14-inch, Nov 2023)". Apple's own chips only.
int tprobe_product(char *buffer, int size);

/// These return 0, or an errno. They only touch the program that had this pid at `started`, never a newer one that got its number.
int tprobe_signal(pid_t pid, int64_t started, int signal);
int tprobe_set_background(pid_t pid, int64_t started, int on);
int tprobe_set_nice(pid_t pid, int64_t started, int nice);
int tprobe_nice(pid_t pid);
#endif
