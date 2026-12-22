// A frame rate limiter for games in the patched KWin: evens out vkQueuePresentKHR to the rate in the file
// $KWIN_BFI_FPS_FILE: "<fps, 0 = no limit> <sync> 0 0 <number> <time of a lit refresh> <ns from one to the next> <lead> <number again>".
// KWin rewrites that file whenever something changes, and the times about 5x a second. With sync, the game is released
// "lead" before every lit refresh, on the screen's clock (grid.h). Otherwise it just gets the rate, on the PC's clock.
// Loaded into every Vulkan program, but only does something for a game from the launcher (KWIN_BFI_LIMIT=1), or a Steam
// game whose app id is in ~/.config/kwin-bfi.conf (added in the settings window). For those it also sets the present mode.
#define _GNU_SOURCE
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/prctl.h>
#include <time.h>
#include <unistd.h>
#include <vulkan/vk_layer.h>
#include <vulkan/vulkan.h>
#include "grid.h"
#define EXPORT __attribute__((visibility("default")))
#define MAX 64
#define KEY(h) (*(void **)(h))
typedef struct { void *key; VkInstance instance; PFN_vkGetInstanceProcAddr gipa; PFN_vkDestroyInstance destroy; } Inst;
typedef struct { void *key; PFN_vkGetDeviceProcAddr gdpa; PFN_vkDestroyDevice destroy; PFN_vkQueuePresentKHR present; PFN_vkCreateSwapchainKHR swapchain; PFN_vkSetHdrMetadataEXT hdr; } Dev;
static Inst insts[MAX];
static Dev devs[MAX];
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static Inst inst(void *key) { Inst r = {0}; pthread_mutex_lock(&lock); for (int i = 0; i < MAX; i++) if (insts[i].key == key) r = insts[i]; pthread_mutex_unlock(&lock); return r; }
static Dev dev(void *key) { Dev r = {0}; pthread_mutex_lock(&lock); for (int i = 0; i < MAX; i++) if (devs[i].key == key) r = devs[i]; pthread_mutex_unlock(&lock); return r; }
static int64_t now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1000000000ll + t.tv_nsec; }

// 0 = do nothing, 1 = from the launcher, 2 = an added Steam game
static int mode = -1;
static VkPresentModeKHR presentMode = VK_PRESENT_MODE_MAILBOX_KHR;
static int setPresentMode;

static int isId(const char *v) { return v && *v && strspn(v, "0123456789") == strlen(v) && strspn(v, "0") != strlen(v) && strlen(v) < 21; }

// the id Steam started the game with: "reaper SteamLaunch AppId=<id>" among the parents (a non-Steam game's = its
// shortcut id; launch options can't change it), else SteamAppId, a non-Steam SteamGameId, STEAM_COMPAT_APP_ID
static const char *steamApp(void)
{
    static char id[24];
    long pid = getppid();
    for (int depth = 0; depth < 40 && pid > 1; depth++) {
        char path[64], buf[8192];
        snprintf(path, sizeof(path), "/proc/%ld/cmdline", pid);
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd >= 0) {
            const ssize_t n = read(fd, buf, sizeof(buf) - 1);
            close(fd);
            if (n > 0) {
                buf[n] = 0;
                int launch = 0;
                for (char *arg = buf; arg < buf + n; arg += strlen(arg) + 1) {
                    if (!strcmp(arg, "SteamLaunch")) launch = 1;
                    else if (launch && !strcmp(arg, "--")) break;
                    else if (launch && !strncmp(arg, "AppId=", 6) && isId(arg + 6)) { snprintf(id, sizeof(id), "%s", arg + 6); return id; }
                }
            }
        }
        snprintf(path, sizeof(path), "/proc/%ld/stat", pid);
        fd = open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) break;
        const ssize_t n = read(fd, buf, sizeof(buf) - 1);
        close(fd);
        if (n <= 0) break;
        buf[n] = 0;
        // "pid (name) state ppid ...": the name can contain anything
        const char *end = strrchr(buf, ')');
        if (!end || strlen(end) < 5) break;
        long ppid = 0;
        for (const char *c = end + 4; *c >= '0' && *c <= '9'; c++) ppid = ppid * 10 + (*c - '0');
        pid = ppid;
    }
    const char *v = getenv("SteamAppId");
    if (isId(v)) return v;
    v = getenv("SteamGameId");
    if (isId(v)) {
        unsigned long long game = 0;
        for (const char *c = v; *c; c++) game = game * 10 + (unsigned)(*c - '0');
        if (game > 0xffffffffull) { snprintf(id, sizeof(id), "%llu", game >> 32); return id; }
        return v;
    }
    v = getenv("STEAM_COMPAT_APP_ID");
    return isId(v) ? v : NULL;
}

// a value from the config file: "<key>_<app> = " wins over "<key> = "
static int confValue(const char *text, const char *key, const char *app, char *out, size_t size)
{
    int found = 0;
    for (int pass = 0; pass < 2 && !found; pass++) {
        char want[96];
        snprintf(want, sizeof(want), pass ? "%s" : "%s_%s", key, app);
        for (const char *line = text; line && *line; line = strchr(line, '\n') ? strchr(line, '\n') + 1 : NULL) {
            const char *p = line + strspn(line, " \t");
            const size_t n = strlen(want);
            if (strncmp(p, want, n)) continue;
            p += n;
            p += strspn(p, " \t");
            if (*p != '=') continue;
            p++;
            p += strspn(p, " \t");
            const size_t len = strcspn(p, " \t#\r\n");
            if (len >= size) continue;
            memcpy(out, p, len);
            out[len] = 0;
            found = 1; // the last one in the file counts, like in KWin
        }
    }
    return found;
}

static void decide(void)
{
    if (mode >= 0) return;
    mode = 0;
    const char *launcher = getenv("KWIN_BFI_LIMIT");
    if (launcher && !strcmp(launcher, "1")) { mode = 1; return; }
    const char *app = steamApp();
    if (!app) return;
    char path[4096];
    const char *conf = getenv("KWIN_BFI_CONFIG"), *home = getenv("HOME");
    if (conf && *conf) snprintf(path, sizeof(path), "%s", conf);
    else if (home) snprintf(path, sizeof(path), "%s/.config/kwin-bfi.conf", home);
    else return;
    FILE *f = fopen(path, "re");
    if (!f) return;
    static char text[256 * 1024];
    const size_t got = fread(text, 1, sizeof(text) - 1, f);
    fclose(f);
    text[got] = 0;
    // added = a section "# --- name (<app>) ---" or any "<key>_<app> ="
    char header[64], key[64];
    snprintf(header, sizeof(header), "(%s)", app);
    snprintf(key, sizeof(key), "_%s", app);
    for (const char *line = text; line && *line && !mode; line = strchr(line, '\n') ? strchr(line, '\n') + 1 : NULL) {
        const char *end = strchr(line, '\n');
        const size_t len = end ? (size_t)(end - line) : strlen(line);
        const char *p = line + strspn(line, " \t");
        if (*p == '#') {
            const char *h = strstr(p, header);
            if (h && h < line + len && strstr(p, "--")) mode = 2;
        } else {
            const char *k = strstr(p, key), *eq = strchr(p, '=');
            if (k && eq && k < eq && eq < line + len && strspn(k + strlen(key), " \t") + k + strlen(key) == eq) mode = 2;
        }
    }
    if (mode != 2) return;
    // BFI switched off for the game (when it starts): nothing of kwin-bfi applies, so the game keeps its own present mode.
    // The cap is 0 then anyway, KWin writes that. The global "enabled" is the master switch, then the game's own one
    char enabled[16] = "0";
    if (!confValue(text, "enabled", "", enabled, sizeof(enabled)) || atoi(enabled) == 0) return;
    char own[16] = "1";
    confValue(text, "enabled", app, own, sizeof(own));
    if (atoi(own) == 0) return;
    // the launcher sets MESA_VK_WSI_PRESENT_MODE, here the layer does it; one in the launch options wins
    if (getenv("MESA_VK_WSI_PRESENT_MODE")) return;
    char value[32] = "fifo";
    confValue(text, "present_mode", app, value, sizeof(value));
    setPresentMode = 1;
    presentMode = !strcmp(value, "fifo") ? VK_PRESENT_MODE_FIFO_KHR : VK_PRESENT_MODE_MAILBOX_KHR;
}

typedef struct { int64_t step; int64_t anchor, cycle, lead; } Rate; // step 0 = no limit, cycle 0 = not tied to the screen

// called with the lock held
static Rate rate(void)
{
    static int fd = -1;
    static Rate value;
    static char fallback[64];
    const char *path = getenv("KWIN_BFI_FPS_FILE");
    if (!path) { snprintf(fallback, sizeof(fallback), "/dev/shm/kwin-bfi-%u", (unsigned)getuid()); path = fallback; }
    if (fd < 0) fd = open(path, O_RDONLY | O_CLOEXEC);
    char text[192] = {0};
    if (fd < 0 || pread(fd, text, sizeof(text) - 1, 0) <= 0) return value;
    // without the launcher nobody empties the file at the start: KWin rewrites it every second while it sees this
    // game, so an older one is from another game (or from before) and means no cap
    if (mode == 2) {
        struct stat st;
        struct timespec t;
        clock_gettime(CLOCK_REALTIME, &t);
        if (syscall(SYS_fstat, fd, &st) || t.tv_sec - st.st_mtim.tv_sec > 3) return value = (Rate){0};
    }
    // strtod and not sscanf, which would need a newer glibc than some Proton containers have
    double field[9] = {0};
    int count = 0;
    for (char *p = text; count < 9; count++) { char *end; field[count] = strtod(p, &end); if (end == p) break; p = end; }
    if (count < 4) return value;
    const double fps = field[0];
    Rate next = {fps >= 10 && fps <= 1000 ? (int64_t)(1e9 / fps) : 0, 0, 0, 0};
    if (count == 9 && field[1] != 0 && next.step) {
        if (field[4] != field[8]) return value; // KWin is writing it right now
        // the strobe has to fit the cap, or the cap would be ignored
        if (field[6] > 0 && field[6] > 0.99 * next.step && field[6] < 1.01 * next.step) next = (Rate){next.step, (int64_t)field[5], (int64_t)field[6], (int64_t)field[7]};
    }
    return value = next;
}

// 12-18 SLEW: stats of the real release intervals, for checking that the game's frame time no longer jumps.
// /dev/shm/kwin-bfi-limit-<uid>.log, one line per 5 s: releases, min/max interval ms, late, max correction us
static void slewStats(int64_t t, int64_t release, int late, int64_t corr)
{
    static int fd = -2;
    static int64_t start, prev, minI, maxI, maxC;
    static int n, lateN;
    if (fd == -2) {
        char path[64];
        snprintf(path, sizeof(path), "/dev/shm/kwin-bfi-limit-%u.log", (unsigned)getuid());
        fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
    }
    if (prev) {
        const int64_t i = release - prev;
        if (!n || i < minI) minI = i;
        if (!n || i > maxI) maxI = i;
        n++;
    }
    prev = release;
    lateN += late;
    if (corr < 0) corr = -corr;
    if (corr > maxC) maxC = corr;
    if (!start) start = t;
    if (t - start >= 5000000000ll) {
        if (fd >= 0) {
            char line[160];
            const int len = snprintf(line, sizeof(line), "%.3f releases %d min_ms %.3f max_ms %.3f late %d max_corr_us %.0f\n",
                                     t / 1e9, n, minI / 1e6, maxI / 1e6, lateN, maxC / 1e3);
            if (len > 0) { ssize_t w = write(fd, line, (size_t)len); (void)w; }
        }
        start = t;
        n = lateN = 0;
        maxC = 0;
    }
}

static void limit(void)
{
    static int64_t next;
    static int64_t slewNs = -1;
    static __thread int slack;
    if (!slack) { prctl(PR_SET_TIMERSLACK, 1000ul); slack = 1; }
    pthread_mutex_lock(&lock);
    const int64_t t = now();
    const Rate r = rate();
    int64_t until = 0;
    if (r.cycle) {
        if (slewNs < 0) {
            // per mille of the cycle per frame; 15 = 1.5 % (0.2 ms at 74 fps). 0 = the old snapping grid (for A/B)
            const char *v = getenv("KWIN_BFI_SLEW_PERMILLE");
            slewNs = v && *v ? atoll(v) : 15;
        }
        if (slewNs == 0) {
            until = grid_release(t, &next, r.anchor, r.cycle, r.lead);
        } else {
            const int64_t before = next;
            int late = 0;
            until = grid_slew(t, &next, r.anchor, r.cycle, r.lead, r.cycle * slewNs / 1000, &late);
            const int64_t corr = before ? next - (before + r.cycle) : 0;
            slewStats(t, until ? until : t, late, late ? 0 : corr);
        }
    } else if (r.step) {
        // a frame that's a bit late doesn't move the beat, so the average stays exact
        next += r.step;
        if (next < t - r.step / 2 || next > t + 2 * r.step) next = t;
        until = next;
    } else next = 0;
    pthread_mutex_unlock(&lock);
    if (until > t) {
        struct timespec ts = {until / 1000000000, until % 1000000000};
        while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &ts, NULL)) { }
    }
}

static VKAPI_ATTR VkResult VKAPI_CALL QueuePresent(VkQueue queue, const VkPresentInfoKHR *info)
{
    const VkResult r = dev(KEY(queue)).present(queue, info);
    limit();
    return r;
}

// HDR log (12-18 colour-slip hunt): every swapchain creation and every CHANGE of the game's HDR metadata, CLOCK_MONOTONIC ns,
// to $XDG_RUNTIME_DIR/kwin-bfi-hdrmeta.log (only for games the limiter acts on)
#include <stdarg.h>
static pthread_mutex_t hdrLock = PTHREAD_MUTEX_INITIALIZER;
static char hdrLast[512];
static long hdrCalls;
static void hdrlog(const char *fmt, ...)
{
    char path[256]; const char *rt = getenv("XDG_RUNTIME_DIR");
    snprintf(path, sizeof path, "%s/kwin-bfi-hdrmeta.log", rt ? rt : "/tmp");
    FILE *f = fopen(path, "a"); if (!f) return;
    const int64_t t = now(); fprintf(f, "%lld.%06lld ", (long long)(t / 1000000000ll), (long long)(t % 1000000000ll / 1000));
    va_list a; va_start(a, fmt); vfprintf(f, fmt, a); va_end(a); fputc('\n', f); fclose(f);
}
static VKAPI_ATTR void VKAPI_CALL SetHdrMetadata(VkDevice device, uint32_t count, const VkSwapchainKHR *swapchains, const VkHdrMetadataEXT *meta)
{
    const Dev d = dev(KEY(device));
    pthread_mutex_lock(&hdrLock);
    hdrCalls++;
    for (uint32_t i = 0; i < count; i++) {
        const VkHdrMetadataEXT *m = &meta[i]; char v[512];
        snprintf(v, sizeof v, "R %.4f,%.4f G %.4f,%.4f B %.4f,%.4f W %.4f,%.4f maxLum %.2f minLum %.4f maxCLL %.2f maxFALL %.2f",
                 m->displayPrimaryRed.x, m->displayPrimaryRed.y, m->displayPrimaryGreen.x, m->displayPrimaryGreen.y,
                 m->displayPrimaryBlue.x, m->displayPrimaryBlue.y, m->whitePoint.x, m->whitePoint.y,
                 m->maxLuminance, m->minLuminance, m->maxContentLightLevel, m->maxFrameAverageLightLevel);
        if (strcmp(v, hdrLast)) { hdrlog("META call %ld swapchain %p %s", hdrCalls, (void *)swapchains[i], v); strcpy(hdrLast, v); }
    }
    if (hdrCalls % 500 == 0) hdrlog("calls %ld (no change since last META line unless listed)", hdrCalls);
    pthread_mutex_unlock(&hdrLock);
    if (d.hdr) d.hdr(device, count, swapchains, meta);
}

static VKAPI_ATTR VkResult VKAPI_CALL CreateSwapchain(VkDevice device, const VkSwapchainCreateInfoKHR *info, const VkAllocationCallbacks *alloc, VkSwapchainKHR *out)
{
    const Dev d = dev(KEY(device));
    if (mode > 0) hdrlog("SWAPCHAIN create format %d colorSpace %d extent %ux%u images %u present %d old %p", info->imageFormat, info->imageColorSpace,
                         info->imageExtent.width, info->imageExtent.height, info->minImageCount, info->presentMode, (void *)info->oldSwapchain);
    if (setPresentMode && info->presentMode != presentMode) {
        VkSwapchainCreateInfoKHR changed = *info;
        changed.presentMode = presentMode;
        if (d.swapchain(device, &changed, alloc, out) == VK_SUCCESS) return VK_SUCCESS;
    }
    return d.swapchain(device, info, alloc, out);
}

static VKAPI_ATTR VkResult VKAPI_CALL CreateInstance(const VkInstanceCreateInfo *info, const VkAllocationCallbacks *alloc, VkInstance *out)
{
    VkLayerInstanceCreateInfo *link = (void *)info->pNext;
    while (link && !(link->sType == VK_STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO && link->function == VK_LAYER_LINK_INFO)) link = (void *)link->pNext;
    if (!link) return VK_ERROR_INITIALIZATION_FAILED;
    pthread_mutex_lock(&lock);
    decide();
    pthread_mutex_unlock(&lock);
    PFN_vkGetInstanceProcAddr gipa = link->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    link->u.pLayerInfo = link->u.pLayerInfo->pNext;
    const VkResult r = ((PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance"))(info, alloc, out);
    if (r != VK_SUCCESS) return r;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX; i++) if (!insts[i].key) { insts[i] = (Inst){KEY(*out), *out, gipa, (PFN_vkDestroyInstance)gipa(*out, "vkDestroyInstance")}; break; }
    pthread_mutex_unlock(&lock);
    return r;
}

static VKAPI_ATTR void VKAPI_CALL DestroyInstance(VkInstance instance, const VkAllocationCallbacks *alloc)
{
    if (!instance) return;
    void *key = KEY(instance);
    const Inst d = inst(key);
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX; i++) if (insts[i].key == key) insts[i] = (Inst){0};
    pthread_mutex_unlock(&lock);
    if (d.destroy) d.destroy(instance, alloc);
}

static VKAPI_ATTR VkResult VKAPI_CALL CreateDevice(VkPhysicalDevice gpu, const VkDeviceCreateInfo *info, const VkAllocationCallbacks *alloc, VkDevice *out)
{
    VkLayerDeviceCreateInfo *link = (void *)info->pNext;
    while (link && !(link->sType == VK_STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO && link->function == VK_LAYER_LINK_INFO)) link = (void *)link->pNext;
    if (!link) return VK_ERROR_INITIALIZATION_FAILED;
    PFN_vkGetInstanceProcAddr gipa = link->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    PFN_vkGetDeviceProcAddr gdpa = link->u.pLayerInfo->pfnNextGetDeviceProcAddr;
    link->u.pLayerInfo = link->u.pLayerInfo->pNext;
    const VkResult r = ((PFN_vkCreateDevice)gipa(inst(KEY(gpu)).instance, "vkCreateDevice"))(gpu, info, alloc, out);
    if (r != VK_SUCCESS) return r;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX; i++) if (!devs[i].key) { devs[i] = (Dev){KEY(*out), gdpa, (PFN_vkDestroyDevice)gdpa(*out, "vkDestroyDevice"), (PFN_vkQueuePresentKHR)gdpa(*out, "vkQueuePresentKHR"), (PFN_vkCreateSwapchainKHR)gdpa(*out, "vkCreateSwapchainKHR"), (PFN_vkSetHdrMetadataEXT)gdpa(*out, "vkSetHdrMetadataEXT")}; break; }
    pthread_mutex_unlock(&lock);
    return r;
}

static VKAPI_ATTR void VKAPI_CALL DestroyDevice(VkDevice device, const VkAllocationCallbacks *alloc)
{
    if (!device) return;
    void *key = KEY(device);
    const Dev d = dev(key);
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MAX; i++) if (devs[i].key == key) devs[i] = (Dev){0};
    pthread_mutex_unlock(&lock);
    if (d.destroy) d.destroy(device, alloc);
}

static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL GetDeviceProcAddr(VkDevice device, const char *name)
{
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)GetDeviceProcAddr;
    if (!strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)DestroyDevice;
    const Dev d = dev(KEY(device));
    if (!strcmp(name, "vkQueuePresentKHR") && d.present && mode > 0) return (PFN_vkVoidFunction)QueuePresent;
    if (!strcmp(name, "vkCreateSwapchainKHR") && d.swapchain && (setPresentMode || mode > 0)) return (PFN_vkVoidFunction)CreateSwapchain;
    if (!strcmp(name, "vkSetHdrMetadataEXT") && d.hdr && mode > 0) return (PFN_vkVoidFunction)SetHdrMetadata;
    return d.gdpa ? d.gdpa(device, name) : NULL;
}

static VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL GetInstanceProcAddr(VkInstance instance, const char *name)
{
    if (!strcmp(name, "vkGetInstanceProcAddr")) return (PFN_vkVoidFunction)GetInstanceProcAddr;
    if (!strcmp(name, "vkCreateInstance")) return (PFN_vkVoidFunction)CreateInstance;
    if (!strcmp(name, "vkDestroyInstance")) return (PFN_vkVoidFunction)DestroyInstance;
    if (!strcmp(name, "vkCreateDevice")) return (PFN_vkVoidFunction)CreateDevice;
    if (!strcmp(name, "vkGetDeviceProcAddr")) return (PFN_vkVoidFunction)GetDeviceProcAddr;
    if (!instance) return NULL;
    const Inst d = inst(KEY(instance));
    PFN_vkVoidFunction next = d.gipa ? d.gipa(instance, name) : NULL;
    if (next && !strcmp(name, "vkQueuePresentKHR") && mode > 0) return (PFN_vkVoidFunction)QueuePresent;
    if (next && !strcmp(name, "vkCreateSwapchainKHR") && (setPresentMode || mode > 0)) return (PFN_vkVoidFunction)CreateSwapchain;
    if (next && !strcmp(name, "vkSetHdrMetadataEXT") && mode > 0) return (PFN_vkVoidFunction)SetHdrMetadata;
    if (next && !strcmp(name, "vkDestroyDevice")) return (PFN_vkVoidFunction)DestroyDevice;
    return next;
}

EXPORT VKAPI_ATTR VkResult VKAPI_CALL vkNegotiateLoaderLayerInterfaceVersion(VkNegotiateLayerInterface *v)
{
    if (v->loaderLayerInterfaceVersion > 2) v->loaderLayerInterfaceVersion = 2;
    v->pfnGetInstanceProcAddr = GetInstanceProcAddr;
    v->pfnGetDeviceProcAddr = GetDeviceProcAddr;
    v->pfnGetPhysicalDeviceProcAddr = NULL;
    return VK_SUCCESS;
}
