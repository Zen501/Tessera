#include "TesseraProbe.h"
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netinet/in.h>
#include <pwd.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

static void copy(char *to, const char *from, size_t size) {
    if (size == 0) return;
    size_t n = strnlen(from, size - 1);
    memcpy(to, from, n);
    to[n] = 0;
}

int tprobe_user(uint32_t user, char *buffer, int size) {
    if (size <= 0) return 0;
    struct passwd entry, *found = NULL;
    char space[2048];
    if (getpwuid_r((uid_t)user, &entry, space, sizeof space, &found) != 0 || !found) return 0;
    copy(buffer, found->pw_name, (size_t)size);
    return (int)strlen(buffer);
}

int tprobe_address(const char *link, int six, char *buffer, int size) {
    struct ifaddrs *all = NULL;
    int found = 0;
    if (size <= 0 || getifaddrs(&all) != 0) return 0;
    for (struct ifaddrs *a = all; a && !found; a = a->ifa_next) {
        if (!a->ifa_addr || strcmp(a->ifa_name, link) != 0) continue;
        if (!six && a->ifa_addr->sa_family == AF_INET) {
            found = inet_ntop(AF_INET, &((struct sockaddr_in *)(void *)a->ifa_addr)->sin_addr, buffer, (socklen_t)size) != NULL;
        } else if (six && a->ifa_addr->sa_family == AF_INET6) {
            struct in6_addr *address = &((struct sockaddr_in6 *)(void *)a->ifa_addr)->sin6_addr;
            // The ones that only mean something on this cable are no help to anybody.
            if (!IN6_IS_ADDR_LINKLOCAL(address)) found = inet_ntop(AF_INET6, address, buffer, (socklen_t)size) != NULL;
        }
    }
    freeifaddrs(all);
    return found ? (int)strlen(buffer) : 0;
}

#ifdef __APPLE__
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <net/route.h>
#include <sys/proc.h>
#include <sys/sysctl.h>

#ifndef P_TRANSLATED
#define P_TRANSLATED 0x00020000
#endif

/// Processor time comes in the clock's own ticks: 1 ns on Intel, about 42 ns on Apple's chips.
static uint64_t nanoseconds(uint64_t ticks) {
    static mach_timebase_info_data_t base;
    if (base.denom == 0 && (mach_timebase_info(&base) != KERN_SUCCESS || base.denom == 0)) return ticks;
    return (uint64_t)((double)ticks * base.numer / base.denom);
}

int tprobe_processes(tprobe_process *out, int max) {
    int question[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    struct kinfo_proc *all = NULL;
    size_t size = 0;
    // More can start between asking how many there are and getting them.
    for (int attempt = 0; attempt < 4; attempt++) {
        if (sysctl(question, 3, NULL, &size, NULL, 0) != 0) break;
        size += size / 4 + 16 * sizeof *all;
        struct kinfo_proc *bigger = realloc(all, size);
        if (!bigger) break;
        all = bigger;
        if (sysctl(question, 3, all, &size, NULL, 0) == 0) goto got;
        if (errno != ENOMEM) break;
    }
    free(all);
    return 0;
got:;
    int found = (int)(size / sizeof *all), n = 0;
    uid_t me = getuid();
    for (int i = 0; i < found && n < max; i++) {
        struct kinfo_proc *k = &all[i];
        tprobe_process p;
        memset(&p, 0, sizeof p);
        p.pid = k->kp_proc.p_pid;
        p.parent = k->kp_eproc.e_ppid;
        p.user = k->kp_eproc.e_ucred.cr_uid;
        p.state = k->kp_proc.p_stat == SSTOP ? 1 : k->kp_proc.p_stat == SZOMB ? 2 : 0;
        p.translated = (k->kp_proc.p_flag & P_TRANSLATED) != 0;
        p.started = k->kp_proc.p_starttime.tv_sec;
        copy(p.name, k->kp_proc.p_comm, sizeof p.name);
        struct rusage_info_v6 use;
        if (p.pid > 0 && p.state != 2 && proc_pid_rusage(p.pid, RUSAGE_INFO_V6, (rusage_info_t *)&use) == 0) {
            p.open = 1;
            p.cpu = nanoseconds(use.ri_user_time + use.ri_system_time);
            p.cycles = use.ri_cycles;
            p.memory = use.ri_phys_footprint;
            p.read = use.ri_diskio_bytesread;
            p.written = use.ri_diskio_byteswritten;
            p.energy = use.ri_energy_nj;
            struct proc_taskinfo task;
            if (proc_pidinfo(p.pid, PROC_PIDTASKINFO, 0, &task, sizeof task) == (int)sizeof task) p.threads = task.pti_threadnum;
            if (p.user == me) p.background = getpriority(PRIO_DARWIN_PROCESS, (id_t)p.pid) == 1;
        }
        out[n++] = p;
    }
    free(all);
    return n;
}

pid_t tprobe_owner(pid_t pid) {
    static pid_t (*ask)(pid_t);
    static int looked;
    if (!looked) { ask = (pid_t (*)(pid_t))dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid"); looked = 1; }
    pid_t owner = ask && pid > 0 ? ask(pid) : 0;
    return owner > 1 ? owner : 0;
}

int tprobe_path(pid_t pid, char *buffer, int size) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (size <= 0 || proc_pidpath(pid, path, sizeof path) <= 0) return 0;
    copy(buffer, path, (size_t)size);
    return (int)strlen(buffer);
}

int tprobe_cores(tprobe_core *out, int max) {
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t length = 0;
    mach_port_t host = mach_host_self();
    kern_return_t result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &length);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS) return 0;
    int n = (int)count < max ? (int)count : max;
    processor_cpu_load_info_t load = (processor_cpu_load_info_t)(void *)info;
    for (int i = 0; i < n; i++) {
        out[i].user = load[i].cpu_ticks[CPU_STATE_USER];
        out[i].system = load[i].cpu_ticks[CPU_STATE_SYSTEM];
        out[i].idle = load[i].cpu_ticks[CPU_STATE_IDLE];
        out[i].nice = load[i].cpu_ticks[CPU_STATE_NICE];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, length * sizeof(integer_t));
    return n;
}

static int64_t number(const char *name) {
    int64_t value = 0;
    size_t size = sizeof value;
    return sysctlbyname(name, &value, &size, NULL, 0) == 0 ? value : 0;
}

int tprobe_read_memory(tprobe_memory *out) {
    memset(out, 0, sizeof *out);
    vm_statistics64_data_t v;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    mach_port_t host = mach_host_self();
    kern_return_t result = host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&v, &count);
    mach_port_deallocate(mach_task_self(), host);
    if (result != KERN_SUCCESS) return 0;
    uint64_t page = (uint64_t)getpagesize();
    out->total = (uint64_t)number("hw.memsize");
    // The same parts as in Activity Monitor.
    out->app = (v.internal_page_count > v.purgeable_count ? (uint64_t)(v.internal_page_count - v.purgeable_count) : 0) * page;
    out->wired = (uint64_t)v.wire_count * page;
    out->compressed = (uint64_t)v.compressor_page_count * page;
    out->cached = ((uint64_t)v.external_page_count + v.purgeable_count) * page;
    out->free = (uint64_t)(v.free_count > v.speculative_count ? v.free_count - v.speculative_count : 0) * page;
    struct xsw_usage swap;
    size_t size = sizeof swap;
    if (sysctlbyname("vm.swapusage", &swap, &size, NULL, 0) == 0) { out->swap_used = swap.xsu_used; out->swap_total = swap.xsu_total; }
    out->pressure = (int32_t)number("kern.memorystatus_vm_pressure_level");
    return 1;
}

void tprobe_counts(int32_t *threads, int32_t *files) {
    *threads = 0;
    *files = (int32_t)number("kern.num_files");
    mach_port_t host = mach_host_self();
    processor_set_name_t set = MACH_PORT_NULL;
    if (processor_set_default(host, &set) == KERN_SUCCESS) {
        struct processor_set_load_info load;
        mach_msg_type_number_t count = PROCESSOR_SET_LOAD_INFO_COUNT;
        if (processor_set_statistics(set, PROCESSOR_SET_LOAD_INFO, (processor_set_info_t)&load, &count) == KERN_SUCCESS) *threads = load.thread_count;
        mach_port_deallocate(mach_task_self(), set);
    }
    mach_port_deallocate(mach_task_self(), host);
}

int tprobe_links(tprobe_link *out, int max) {
    int question[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t size = 0;
    if (sysctl(question, 6, NULL, &size, NULL, 0) != 0) return 0;
    size += size / 4;
    char *data = malloc(size);
    if (!data) return 0;
    if (sysctl(question, 6, data, &size, NULL, 0) != 0) { free(data); return 0; }
    int n = 0;
    for (size_t at = 0; at + sizeof(struct if_msghdr) <= size && n < max;) {
        struct if_msghdr head;
        memcpy(&head, data + at, sizeof head);
        if (head.ifm_msglen == 0) break;
        if (head.ifm_type == RTM_IFINFO2 && at + sizeof(struct if_msghdr2) <= size) {
            struct if_msghdr2 link;
            memcpy(&link, data + at, sizeof link);
            char name[IF_NAMESIZE];
            if (if_indextoname(link.ifm_index, name)) {
                tprobe_link l;
                memset(&l, 0, sizeof l);
                copy(l.name, name, sizeof l.name);
                l.up = (link.ifm_flags & IFF_UP) && (link.ifm_flags & IFF_RUNNING);
                l.received = link.ifm_data.ifi_ibytes;
                l.sent = link.ifm_data.ifi_obytes;
                l.speed = link.ifm_data.ifi_baudrate;
                out[n++] = l;
            }
        }
        at += head.ifm_msglen;
    }
    free(data);
    return n;
}

// MARK: What the drivers tell

static uint64_t entry(CFDictionaryRef d, CFStringRef key) {
    CFTypeRef v = d ? CFDictionaryGetValue(d, key) : NULL;
    int64_t n = 0;
    if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &n);
    return n > 0 ? (uint64_t)n : 0;
}

static void words(CFTypeRef v, char *to, size_t size) {
    to[0] = 0;
    if (!v) return;
    if (CFGetTypeID(v) == CFStringGetTypeID()) {
        if (!CFStringGetCString((CFStringRef)v, to, (CFIndex)size, kCFStringEncodingUTF8)) to[0] = 0;
    } else if (CFGetTypeID(v) == CFDataGetTypeID()) {
        CFIndex n = CFDataGetLength((CFDataRef)v);
        if (n > (CFIndex)size - 1) n = (CFIndex)size - 1;
        CFDataGetBytes((CFDataRef)v, CFRangeMake(0, n), (UInt8 *)to);
        to[n] = 0;
    }
    // Some names come padded with spaces.
    size_t n = strlen(to);
    while (n > 0 && to[n - 1] == ' ') to[--n] = 0;
}

/// The caller releases it.
static CFTypeRef property(io_registry_entry_t e, CFStringRef key) { return IORegistryEntryCreateCFProperty(e, key, kCFAllocatorDefault, 0); }

static CFDictionaryRef dictionary(io_registry_entry_t e, CFStringRef key) {
    CFTypeRef v = property(e, key);
    if (v && CFGetTypeID(v) != CFDictionaryGetTypeID()) { CFRelease(v); return NULL; }
    return (CFDictionaryRef)v;
}

int tprobe_disks(tprobe_disk *out, int max) {
    io_iterator_t all = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &all) != KERN_SUCCESS) return 0;
    int n = 0;
    io_registry_entry_t driver;
    while ((driver = IOIteratorNext(all))) {
        tprobe_disk d;
        memset(&d, 0, sizeof d);
        io_registry_entry_t media = 0;
        if (n < max && IORegistryEntryGetChildEntry(driver, kIOServicePlane, &media) == KERN_SUCCESS) {
            CFTypeRef v = property(media, CFSTR("BSD Name"));
            words(v, d.id, sizeof d.id);
            if (v) CFRelease(v);
            if ((v = property(media, CFSTR("Size")))) { int64_t s = 0; if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberSInt64Type, &s); d.size = s > 0 ? (uint64_t)s : 0; CFRelease(v); }
            if ((v = property(media, CFSTR("Removable")))) { d.removable = CFGetTypeID(v) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)v); CFRelease(v); }
            IOObjectRelease(media);
        }
        CFDictionaryRef statistics = dictionary(driver, CFSTR("Statistics"));
        d.read = entry(statistics, CFSTR("Bytes (Read)"));
        d.written = entry(statistics, CFSTR("Bytes (Write)"));
        d.busy = entry(statistics, CFSTR("Total Time (Read)")) + entry(statistics, CFSTR("Total Time (Write)"));
        d.operations = entry(statistics, CFSTR("Operations (Read)")) + entry(statistics, CFSTR("Operations (Write)"));
        if (statistics) CFRelease(statistics);
        CFTypeRef about = IORegistryEntrySearchCFProperty(driver, kIOServicePlane, CFSTR("Device Characteristics"), kCFAllocatorDefault, kIORegistryIterateRecursively | kIORegistryIterateParents);
        if (about) {
            if (CFGetTypeID(about) == CFDictionaryGetTypeID()) {
                words(CFDictionaryGetValue((CFDictionaryRef)about, CFSTR("Product Name")), d.model, sizeof d.model);
                words(CFDictionaryGetValue((CFDictionaryRef)about, CFSTR("Medium Type")), d.medium, sizeof d.medium);
            }
            CFRelease(about);
        }
        // Opened .dmg files look like disks too.
        if (d.id[0] && d.size > 0 && !strstr(d.model, "Disk Image")) out[n++] = d;
        IOObjectRelease(driver);
    }
    IOObjectRelease(all);
    return n;
}

int tprobe_product(char *buffer, int size) {
    if (size <= 0) return 0;
    buffer[0] = 0;
    io_registry_entry_t e = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product");
    if (!e) return 0;
    CFTypeRef v = property(e, CFSTR("product-name"));
    words(v, buffer, (size_t)size);
    if (v) CFRelease(v);
    IOObjectRelease(e);
    return (int)strlen(buffer);
}

int tprobe_read_gpu(tprobe_gpu *out) {
    memset(out, 0, sizeof *out);
    io_iterator_t all = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &all) != KERN_SUCCESS) return 0;
    int found = 0;
    io_registry_entry_t gpu;
    while ((gpu = IOIteratorNext(all))) {
        CFDictionaryRef statistics = found ? NULL : dictionary(gpu, CFSTR("PerformanceStatistics"));
        if (statistics) {
            found = 1;
            out->load = (double)entry(statistics, CFSTR("Device Utilization %")) / 100;
            out->render = (double)entry(statistics, CFSTR("Renderer Utilization %")) / 100;
            out->geometry = (double)entry(statistics, CFSTR("Tiler Utilization %")) / 100;
            out->used = entry(statistics, CFSTR("In use system memory"));
            out->allocated = entry(statistics, CFSTR("Alloc system memory"));
            CFRelease(statistics);
            CFTypeRef v = property(gpu, CFSTR("model"));
            words(v, out->model, sizeof out->model);
            if (v) CFRelease(v);
            if ((v = property(gpu, CFSTR("gpu-core-count")))) { if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberSInt32Type, &out->cores); CFRelease(v); }
        }
        IOObjectRelease(gpu);
    }
    IOObjectRelease(all);
    return found;
}

int tprobe_gpu_uses(tprobe_gpu_use *out, int max) {
    io_iterator_t all = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &all) != KERN_SUCCESS) return 0;
    int n = 0;
    io_registry_entry_t gpu;
    while ((gpu = IOIteratorNext(all))) {
        io_iterator_t clients = 0;
        if (IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &clients) == KERN_SUCCESS) {
            io_registry_entry_t client;
            while ((client = IOIteratorNext(clients))) {
                // "pid 512, WindowServer"
                char who[128];
                CFTypeRef v = property(client, CFSTR("IOUserClientCreator"));
                words(v, who, sizeof who);
                if (v) CFRelease(v);
                int pid = 0;
                if (sscanf(who, "pid %d", &pid) == 1 && pid > 0 && (v = property(client, CFSTR("AppUsage")))) {
                    uint64_t time = 0;
                    if (CFGetTypeID(v) == CFArrayGetTypeID()) {
                        for (CFIndex i = 0; i < CFArrayGetCount((CFArrayRef)v); i++) {
                            CFTypeRef use = CFArrayGetValueAtIndex((CFArrayRef)v, i);
                            if (use && CFGetTypeID(use) == CFDictionaryGetTypeID()) time += entry((CFDictionaryRef)use, CFSTR("accumulatedGPUTime"));
                        }
                    }
                    CFRelease(v);
                    int i = 0;
                    while (i < n && out[i].pid != pid) i++;
                    if (i < n) out[i].time += time;
                    else if (n < max) { out[n].pid = pid; out[n].time = time; n++; }
                }
                IOObjectRelease(client);
            }
            IOObjectRelease(clients);
        }
        IOObjectRelease(gpu);
    }
    IOObjectRelease(all);
    return n;
}

/// The highest number in a table of pairs: clock, voltage.
static uint64_t highest(io_registry_entry_t e, CFStringRef key) {
    CFTypeRef v = property(e, key);
    uint32_t most = 0;
    if (v && CFGetTypeID(v) == CFDataGetTypeID()) {
        CFIndex length = CFDataGetLength((CFDataRef)v);
        const UInt8 *bytes = CFDataGetBytePtr((CFDataRef)v);
        for (CFIndex i = 0; i + 8 <= length; i += 8) {
            uint32_t clock;
            memcpy(&clock, bytes + i, 4);
            if (clock > most) most = clock;
        }
    }
    if (v) CFRelease(v);
    // Hz up to the M3, kHz since then.
    uint64_t hz = most >= 100000000u ? most : (uint64_t)most * 1000;
    return hz >= 500000000ull && hz <= 8000000000ull ? hz : 0;
}

int tprobe_clocks(uint64_t *out, int max) {
    io_iterator_t all = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &all) != KERN_SUCCESS) return 0;
    int n = 0;
    io_registry_entry_t e;
    while ((e = IOIteratorNext(all))) {
        io_name_t name;
        if (n == 0 && IORegistryEntryGetName(e, name) == KERN_SUCCESS && strcmp(name, "pmgr") == 0) {
            uint64_t fast = highest(e, CFSTR("voltage-states5-sram")), slow = highest(e, CFSTR("voltage-states1-sram"));
            if (fast < slow) { uint64_t t = fast; fast = slow; slow = t; }
            if (fast && n < max) out[n++] = fast;
            if (slow && n < max) out[n++] = slow;
        }
        IOObjectRelease(e);
    }
    IOObjectRelease(all);
    return n;
}

static int64_t start_of(pid_t pid) {
    int question[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, pid };
    struct kinfo_proc k;
    size_t size = sizeof k;
    memset(&k, 0, sizeof k);
    if (sysctl(question, 4, &k, &size, NULL, 0) != 0 || size < sizeof k || k.kp_proc.p_pid != pid) return -1;
    return k.kp_proc.p_starttime.tv_sec;
}

static int set_background(pid_t pid, int on) { return setpriority(PRIO_DARWIN_PROCESS, (id_t)pid, on ? PRIO_DARWIN_BG : 0) == 0 ? 0 : errno; }

#else
// Linux has just enough of it for the tests.
#include <ctype.h>
#include <dirent.h>

static int read_file(const char *path, char *to, size_t size) {
    FILE *f = fopen(path, "r");
    if (!f) return 0;
    size_t n = fread(to, 1, size - 1, f);
    fclose(f);
    to[n] = 0;
    return (int)n;
}

static int64_t boot(void) {
    static int64_t at;
    char text[65536], *p;
    if (!at && read_file("/proc/stat", text, sizeof text) && (p = strstr(text, "btime "))) at = atoll(p + 6);
    return at;
}

static int read_process(pid_t pid, tprobe_process *p) {
    char path[64], text[1024], state;
    unsigned long long user, system, start;
    long threads, pages;
    int parent;
    snprintf(path, sizeof path, "/proc/%d/stat", (int)pid);
    if (!read_file(path, text, sizeof text)) return 0;
    char *open = strchr(text, '('), *close = strrchr(text, ')');
    if (!open || !close) return 0;
    if (sscanf(close + 1, " %c %d %*d %*d %*d %*d %*u %*u %*u %*u %*u %llu %llu %*d %*d %*d %*d %ld %*d %llu %*u %ld", &state, &parent, &user, &system, &threads, &start, &pages) != 7) return 0;
    long hz = sysconf(_SC_CLK_TCK);
    memset(p, 0, sizeof *p);
    *close = 0;
    copy(p->name, open + 1, sizeof p->name);
    p->pid = pid; p->parent = parent; p->open = 1; p->user = getuid();
    p->state = state == 'T' ? 1 : state == 'Z' ? 2 : 0;
    p->threads = (int32_t)threads;
    p->cpu = (user + system) * (1000000000ull / (uint64_t)hz);
    p->memory = (uint64_t)pages * (uint64_t)getpagesize();
    p->started = boot() + (int64_t)(start / (uint64_t)hz);
    return 1;
}

int tprobe_processes(tprobe_process *out, int max) {
    DIR *all = opendir("/proc");
    if (!all) return 0;
    int n = 0;
    struct dirent *d;
    while (n < max && (d = readdir(all))) if (isdigit((unsigned char)d->d_name[0]) && read_process(atoi(d->d_name), &out[n])) n++;
    closedir(all);
    return n;
}
pid_t tprobe_owner(pid_t pid) { (void)pid; return 0; }
int tprobe_path(pid_t pid, char *buffer, int size) {
    char path[64];
    if (size <= 0) return 0;
    snprintf(path, sizeof path, "/proc/%d/exe", (int)pid);
    ssize_t n = readlink(path, buffer, (size_t)size - 1);
    buffer[n > 0 ? n : 0] = 0;
    return n > 0 ? (int)n : 0;
}
int tprobe_cores(tprobe_core *out, int max) {
    char text[65536];
    int n = 0;
    if (!read_file("/proc/stat", text, sizeof text)) return 0;
    for (char *p = strstr(text, "\ncpu0"); p && n < max; p = strstr(p + 1, "\ncpu")) if (sscanf(p + 1, "cpu%*d %u %u %u %u", &out[n].user, &out[n].nice, &out[n].system, &out[n].idle) == 4) n++;
    return n;
}
int tprobe_read_memory(tprobe_memory *out) {
    memset(out, 0, sizeof *out);
    out->total = (uint64_t)sysconf(_SC_PHYS_PAGES) * (uint64_t)getpagesize();
    out->free = (uint64_t)sysconf(_SC_AVPHYS_PAGES) * (uint64_t)getpagesize();
    out->app = out->total - out->free;
    out->pressure = 1;
    return 1;
}
void tprobe_counts(int32_t *threads, int32_t *files) { *threads = 0; *files = 0; }
int tprobe_disks(tprobe_disk *out, int max) { (void)out; (void)max; return 0; }
int tprobe_links(tprobe_link *out, int max) { (void)out; (void)max; return 0; }
int tprobe_read_gpu(tprobe_gpu *out) { memset(out, 0, sizeof *out); return 0; }
int tprobe_gpu_uses(tprobe_gpu_use *out, int max) { (void)out; (void)max; return 0; }
int tprobe_product(char *buffer, int size) { if (size > 0) buffer[0] = 0; return 0; }
int tprobe_clocks(uint64_t *out, int max) { (void)out; (void)max; return 0; }
static int64_t start_of(pid_t pid) { tprobe_process p; return read_process(pid, &p) ? p.started : -1; }
static int set_background(pid_t pid, int on) { (void)pid; (void)on; return ENOTSUP; }
#endif

/// Numbers are used again once a program is gone, so the start time has to fit too. 0 and 1 are the system itself.
static int check(pid_t pid, int64_t started) { return pid <= 1 ? EPERM : start_of(pid) == started ? 0 : ESRCH; }

int tprobe_signal(pid_t pid, int64_t started, int signal) {
    int wrong = check(pid, started);
    return wrong ? wrong : kill(pid, signal) == 0 ? 0 : errno;
}

int tprobe_set_background(pid_t pid, int64_t started, int on) {
    int wrong = check(pid, started);
    return wrong ? wrong : set_background(pid, on);
}

int tprobe_set_nice(pid_t pid, int64_t started, int nice) {
    int wrong = check(pid, started);
    return wrong ? wrong : setpriority(PRIO_PROCESS, (id_t)pid, nice) == 0 ? 0 : errno;
}

int tprobe_nice(pid_t pid) {
    errno = 0;
    int n = getpriority(PRIO_PROCESS, (id_t)pid);
    return errno ? 0 : n;
}
