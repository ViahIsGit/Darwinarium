// SPDX-License-Identifier: GPL-3.0-or-later
#ifndef __APPLE__
#define _POSIX_C_SOURCE 200809L
#endif

#include "darwinarium_bridge.h"

#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#ifdef __APPLE__
#include <TargetConditionals.h>
#include <sys/sysctl.h>
#include <sys/types.h>
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
#define DRW_CS_OPS_STATUS 0u
#define DRW_CS_KILL       0x00000200u
#define DRW_CS_DEBUGGED   0x10000000u
#ifndef MAP_JIT
#define MAP_JIT           0x0800
#endif
#endif

static uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] |
           ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) |
           ((uint32_t)p[3] << 24);
}

static void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static void write_u64_le(uint8_t *p, uint64_t v) {
    write_u32_le(p, (uint32_t)(v & 0xFFFFFFFFu));
    write_u32_le(p + 4, (uint32_t)(v >> 32));
}

static void write_f32_le(uint8_t *p, float f) {
    uint32_t u = 0;
    memcpy(&u, &f, sizeof(u));
    write_u32_le(p, u);
}

bool drw_hostlink_parse_header(const uint8_t *buf, size_t len, drw_hostlink_header_t *out_hdr) {
    if (!buf || !out_hdr || len < 16) {
        return false;
    }
    out_hdr->magic = read_u32_le(buf + 0);
    out_hdr->word1 = read_u32_le(buf + 4);
    out_hdr->word2 = read_u32_le(buf + 8);
    out_hdr->word3 = read_u32_le(buf + 12);
    return true;
}

bool drw_hostlink_decode_frame_meta(const drw_hostlink_header_t *hdr, drw_frame_meta_t *out_meta) {
    if (!hdr || !out_meta || hdr->magic != DRW_MAGIC_IDFB) {
        return false;
    }
    uint32_t w = hdr->word1;
    uint32_t h = hdr->word2;
    if (w == 0 || h == 0 || w > 8192 || h > 8192) {
        return false;
    }
    uint64_t bytes = (uint64_t)w * (uint64_t)h * 4ull;
    if (bytes > (256ull << 20)) {
        return false;
    }
    out_meta->width = w;
    out_meta->height = h;
    out_meta->sequence = hdr->word3;
    out_meta->payload_bytes = (size_t)bytes;
    return true;
}

bool drw_hostlink_decode_cursor_pos(const drw_hostlink_header_t *hdr, drw_cursor_pos_t *out_pos) {
    if (!hdr || !out_pos || hdr->magic != DRW_MAGIC_IDCP) {
        return false;
    }
    out_pos->x = (int16_t)(hdr->word1 & 0xFFFFu);
    out_pos->y = (int16_t)((hdr->word1 >> 16) & 0xFFFFu);
    out_pos->width = (uint16_t)(hdr->word2 & 0xFFFFu);
    out_pos->height = (uint16_t)((hdr->word2 >> 16) & 0xFFFFu);
    out_pos->visible = (hdr->word3 & 0x80000000u) != 0;
    out_pos->panel_width = (uint16_t)(hdr->word3 & 0x7FFFu);
    out_pos->panel_height = (uint16_t)((hdr->word3 >> 16) & 0x7FFFu);
    return true;
}

bool drw_hostlink_decode_audio_header(const uint8_t *buf, size_t len, drw_audio_format_t *out_fmt) {
    if (!buf || !out_fmt || len < 16) {
        return false;
    }
    if (read_u32_le(buf) != DRW_MAGIC_IDAU) {
        return false;
    }
    uint32_t rate = read_u32_le(buf + 4);
    uint32_t ch = read_u32_le(buf + 8);
    uint32_t bps = read_u32_le(buf + 12);
    if (rate < 8000 || rate > 192000 || ch == 0 || ch > 8 || (bps != 16 && bps != 32)) {
        return false;
    }
    out_fmt->sample_rate = rate;
    out_fmt->channels = ch;
    out_fmt->bits_per_sample = bps;
    return true;
}

size_t drw_hostlink_encode_touch(uint8_t out20[20], uint32_t finger, uint32_t phase, float x, float y) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDTC);
    write_u32_le(out20 + 4, finger);
    write_u32_le(out20 + 8, phase);
    write_f32_le(out20 + 12, x);
    write_f32_le(out20 + 16, y);
    return 20;
}

size_t drw_hostlink_encode_trackpad(uint8_t out20[20], uint32_t finger, uint32_t phase, float x, float y) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDTP);
    write_u32_le(out20 + 4, finger);
    write_u32_le(out20 + 8, phase);
    write_f32_le(out20 + 12, x);
    write_f32_le(out20 + 16, y);
    return 20;
}

size_t drw_hostlink_encode_pointer(uint8_t out20[20], uint32_t buttons, uint32_t flags, float x, float y) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDPT);
    write_u32_le(out20 + 4, buttons);
    write_u32_le(out20 + 8, flags);
    write_f32_le(out20 + 12, x);
    write_f32_le(out20 + 16, y);
    return 20;
}

size_t drw_hostlink_encode_mouse_report(uint8_t out32[32], uint32_t slot, uint32_t buttons,
                                        float dx, float dy, float wheel_h, float wheel_v) {
    write_u32_le(out32 + 0, DRW_MAGIC_IDMR);
    write_u32_le(out32 + 4, slot);
    write_u32_le(out32 + 8, buttons);
    write_f32_le(out32 + 12, dx);
    write_f32_le(out32 + 16, dy);
    write_f32_le(out32 + 20, wheel_h);
    write_f32_le(out32 + 24, wheel_v);
    write_u32_le(out32 + 28, 0);
    return 32;
}

size_t drw_hostlink_encode_scroll(uint8_t out20[20], float dy, float dx) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDCR);
    write_f32_le(out20 + 4, dy);
    write_f32_le(out20 + 8, dx);
    write_u32_le(out20 + 12, 0);
    write_u32_le(out20 + 16, 0);
    return 20;
}

size_t drw_hostlink_encode_key(uint8_t out20[20], uint32_t slot, uint32_t hid_page, uint32_t hid_usage, bool down) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDKK);
    write_u32_le(out20 + 4, slot);
    write_u32_le(out20 + 8, hid_page);
    write_u32_le(out20 + 12, hid_usage);
    write_u32_le(out20 + 16, down ? 1u : 0u);
    return 20;
}

size_t drw_hostlink_encode_button(uint8_t out20[20], uint32_t hid_page, uint32_t hid_usage, bool down) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDKY);
    write_u32_le(out20 + 4, hid_page);
    write_u32_le(out20 + 8, hid_usage);
    write_u32_le(out20 + 12, down ? 1u : 0u);
    write_u32_le(out20 + 16, 0u);
    return 20;
}

size_t drw_hostlink_encode_timestamp(uint8_t out20[20], uint64_t monotonic_ns) {
    write_u32_le(out20 + 0, DRW_MAGIC_IDTM);
    write_u64_le(out20 + 4, monotonic_ns);
    write_u64_le(out20 + 12, 0ull);
    return 20;
}

size_t drw_hostlink_encode_optin(uint8_t out20[20], uint32_t magic, uint32_t value) {
    memset(out20, 0, 20);
    write_u32_le(out20 + 0, magic);
    write_u32_le(out20 + 4, value);
    return 20;
}

void drw_validate_memory_budget(const drw_budget_request_t *req, drw_budget_result_t *out) {
    if (!req || !out) return;
    memset(out, 0, sizeof(*out));

    // Never assume all physical RAM is available to an iOS app (Jetsam reserve).
    // Reserve at least 512 MiB for SwiftUI + Metal textures + QEMU TCI code cache + audio.
    const uint32_t reserve_mib = (req->exec_mode == DRW_EXEC_TCG_JIT) ? 640u : 512u;
    out->host_reserve_mib = reserve_mib;

    uint32_t avail_mib = (uint32_t)(req->process_available_bytes / (1024ull * 1024ull));
    uint32_t phys_mib = (uint32_t)(req->physical_ram_bytes / (1024ull * 1024ull));

    // Even if process_available_bytes is optimistic (e.g. simulator), cap at 60% of physical RAM
    // on non-jailbroken iOS devices (e.g. max ~4800 MiB on 8 GB iPhone 16).
    uint32_t phys_safe_cap = (phys_mib > 0) ? (phys_mib * 60u) / 100u : 4096u;
    uint32_t effective_avail = (avail_mib > 0 && avail_mib < phys_safe_cap) ? avail_mib : phys_safe_cap;

    if (effective_avail <= reserve_mib + 512u) {
        out->allowed = false;
        out->approved_vm_ram_mib = 0;
        out->approved_vcpus = 1;
        snprintf(out->reason, sizeof(out->reason),
                 "Insufficient process memory headroom (%u MiB available, need > %u MiB)",
                 effective_avail, reserve_mib + 512u);
        return;
    }

    uint32_t max_vm_mib = effective_avail - reserve_mib;
    uint32_t clamped_ram = req->requested_vm_ram_mib;
    if (clamped_ram < 512u) clamped_ram = 512u;
    if (clamped_ram > max_vm_mib) clamped_ram = max_vm_mib;
    // Align down to 128 MiB boundaries for clean guest memory tables
    clamped_ram = (clamped_ram / 128u) * 128u;
    if (clamped_ram < 512u) clamped_ram = 512u;

    uint32_t vcpus = req->requested_vcpus;
    if (vcpus < 1u) vcpus = 1u;
    if (vcpus > 6u) vcpus = 6u;
    // Under no-JIT TCI, >4 vCPUs increases contention without proportional gain on A18
    if (req->exec_mode == DRW_EXEC_TCI_INTERPRETER && vcpus > 4u) {
        vcpus = 4u;
    }

    out->allowed = true;
    out->approved_vm_ram_mib = clamped_ram;
    out->approved_vcpus = vcpus;

    if (clamped_ram < req->requested_vm_ram_mib) {
        snprintf(out->reason, sizeof(out->reason),
                 "Clamped VM RAM from %u MiB to %u MiB (available %u MiB, reserve %u MiB)",
                 req->requested_vm_ram_mib, clamped_ram, effective_avail, reserve_mib);
    } else {
        snprintf(out->reason, sizeof(out->reason),
                 "Approved %u MiB RAM, %u vCPU(s) (available %u MiB, reserve %u MiB)",
                 clamped_ram, vcpus, effective_avail, reserve_mib);
    }
}

size_t drw_format_qemu_cmdline(const drw_vm_launch_spec_t *spec, char *out_buf, size_t out_cap) {
    if (!spec || !out_buf || out_cap == 0) return 0;

    const char *cpu = spec->enable_pauth_impdef ? "max,pauth-impdef=on" : "max,pauth=off";
    const char *accel = (spec->exec_mode == DRW_EXEC_TCG_JIT)
                            ? "tcg,thread=multi,tb-size=128"
                            : "tcg,thread=multi,tb-size=64";
    const char *os_tag = "ios";
    if (spec->guest_os == DRW_GUEST_MACOS) os_tag = "macos";
    else if (spec->guest_os == DRW_GUEST_IPADOS) os_tag = "ipados";

    char net_part[256];
    if (spec->enable_network) {
        snprintf(net_part, sizeof(net_part),
                 "-netdev user,id=net0,hostfwd=tcp:127.0.0.1:%u-:27042,hostfwd=tcp:127.0.0.1:%u-:27043 "
                 "-device virtio-net-device,netdev=net0 ",
                 (unsigned)spec->panel_host_port,
                 (unsigned)spec->audio_host_port);
    } else {
        net_part[0] = '\0';
    }

    char disk_part[512];
    if (spec->disk_image_path && spec->disk_image_path[0]) {
        snprintf(disk_part, sizeof(disk_part),
                 "-drive if=none,file=%s,format=raw,id=hd0,cache=writeback "
                 "-device virtio-blk-device,drive=hd0 ",
                 spec->disk_image_path);
    } else {
        disk_part[0] = '\0';
    }

    int written = snprintf(
        out_buf, out_cap,
        "qemu-system-aarch64 "
        "-machine virt,gic-version=3 "
        "-accel %s "
        "-cpu %s "
        "-smp %u "
        "-m %u "
        "-nographic "
        "-kernel %s "
        "-initrd %s "
        "-append \"console=ttyAMA0 earlycon=pl011,0x09000000 quiet rdinit=/init "
        "darwinarium.os=%s darwinarium.model=%s darwinarium.panel=%ux%u@%u\" "
        "%s%s"
        "-device virtio-serial-device "
        "-chardev stdio,id=con0 "
        "-serial chardev:con0",
        accel,
        cpu,
        (unsigned)spec->vcpus,
        (unsigned)spec->ram_mib,
        spec->kernel_path ? spec->kernel_path : "/kernel/Image",
        spec->initrd_path ? spec->initrd_path : "/rootfs/initramfs.cpio.gz",
        os_tag,
        spec->guest_model ? spec->guest_model : "iPhone14,7",
        (unsigned)spec->panel_width,
        (unsigned)spec->panel_height,
        (unsigned)spec->refresh_hz,
        disk_part,
        net_part);

    if (written < 0 || (size_t)written >= out_cap) {
        return 0;
    }
    return (size_t)written;
}

drw_boot_stage_t drw_parse_boot_stage_line(const char *line, drw_boot_stage_t current) {
    if (!line) return current;
    if (strstr(line, "[DARWINARIUM:STAGE=READY]")) return DRW_BOOT_READY;
    if (strstr(line, "[DARWINARIUM:STAGE=FIRST_FRAME]")) return DRW_BOOT_FIRST_FRAME;
    if (strstr(line, "[DARWINARIUM:STAGE=GUEST_LAUNCHD]") || strstr(line, "/sbin/launchd")) return DRW_BOOT_GUEST_LAUNCHD;
    if (strstr(line, "[DARWINARIUM:STAGE=IKERNEL]") || strstr(line, "ikernel:")) return DRW_BOOT_IKERNEL_START;
    if (strstr(line, "[DARWINARIUM:STAGE=LINUX_INIT]") || strstr(line, "Darwinarium Linux init")) return DRW_BOOT_LINUX_INIT;
    if (strstr(line, "Linux version ") || strstr(line, "Booting Linux on physical CPU")) return DRW_BOOT_LINUX_KERNEL;
    if (strstr(line, "Kernel panic") || strstr(line, "[DARWINARIUM:STAGE=FAILED]")) return DRW_BOOT_FAILED;
    return current;
}

void drw_probe_jit_status(drw_jit_probe_t *out) {
    if (!out) return;
    memset(out, 0, sizeof(*out));
    out->pid = (int32_t)getpid();

#ifdef __APPLE__
    uint32_t flags = 0;
    if (csops(getpid(), DRW_CS_OPS_STATUS, &flags, sizeof(flags)) == 0) {
        out->csops_ok = true;
        out->csops_flags = flags;
        out->cs_debugged = (flags & DRW_CS_DEBUGGED) != 0;
        out->cs_kill_disabled = (flags & DRW_CS_KILL) == 0;
    }

    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    struct kinfo_proc kp;
    memset(&kp, 0, sizeof(kp));
    size_t kpsize = sizeof(kp);
    if (sysctl(mib, 4, &kp, &kpsize, NULL, 0) == 0) {
        out->p_traced = (kp.kp_proc.p_flag & P_TRACED) != 0;
    }

    // Real executable-memory probe: on iOS 18-27, MAP_JIT RWX mapping succeeds only when
    // JIT/debugger/TXM blessing is actually active for this process.
    void *p = mmap(NULL, 16384, PROT_READ | PROT_WRITE | PROT_EXEC,
                   MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
    if (p != MAP_FAILED && p != NULL) {
        out->map_jit_ok = true;
        munmap(p, 16384);
    }

    out->jit_available = out->cs_debugged || out->p_traced || out->map_jit_ok || out->cs_kill_disabled;
    snprintf(out->summary, sizeof(out->summary),
             "PID=%d csops=0x%08x CS_DEBUGGED=%d P_TRACED=%d MAP_JIT=%d -> %s",
             out->pid,
             out->csops_flags,
             out->cs_debugged ? 1 : 0,
             out->p_traced ? 1 : 0,
             out->map_jit_ok ? 1 : 0,
             out->jit_available ? "JIT ACTIVE" : "NO-JIT (TCI)");
#else
    out->jit_available = true;
    snprintf(out->summary, sizeof(out->summary), "PID=%d non-Apple host -> TCG JIT available", out->pid);
#endif
}

typedef int (*drw_qemu_init_fn)(int, const char *[], const char *[]);
typedef void (*drw_qemu_main_loop_fn)(void);
typedef void (*drw_qemu_cleanup_fn)(void);

typedef struct {
    drw_qemu_init_fn init_fn;
    drw_qemu_main_loop_fn loop_fn;
    drw_qemu_cleanup_fn cleanup_fn;
    int argc;
    const char **argv;
    int32_t exit_code;
} drw_qemu_thread_ctx_t;

static pthread_t g_drw_qemu_thread;
static volatile int g_drw_qemu_thread_active = 0;

static void *drw_qemu_thread_entry(void *arg) {
    drw_qemu_thread_ctx_t *ctx = (drw_qemu_thread_ctx_t *)arg;
    g_drw_qemu_thread = pthread_self();
    g_drw_qemu_thread_active = 1;
    signal(SIGPIPE, SIG_IGN);

    const char *empty_env[1] = { NULL };
    int ret = ctx->init_fn(ctx->argc, ctx->argv, empty_env);
    ctx->exit_code = (int32_t)ret;
    if (ret == 0) {
        ctx->loop_fn();
        if (ctx->cleanup_fn) {
            ctx->cleanup_fn();
        }
    }
    g_drw_qemu_thread_active = 0;
    return NULL;
}

int32_t drw_qemu_run_framework(
    const char *dylib_path,
    int argc,
    const char *const *argv,
    char *err_buf,
    size_t err_cap
) {
    if (!dylib_path || !dylib_path[0] || argc <= 0 || !argv) {
        if (err_buf && err_cap > 0) snprintf(err_buf, err_cap, "Invalid QEMU framework launch arguments");
        return -1;
    }

    void *handle = dlopen(dylib_path, RTLD_LOCAL);
    if (!handle) {
        const char *dle = dlerror();
        if (err_buf && err_cap > 0) {
            snprintf(err_buf, err_cap, "dlopen(%s) failed: %s", dylib_path, dle ? dle : "unknown");
        }
        return -2;
    }

    drw_qemu_init_fn init_fn = (drw_qemu_init_fn)dlsym(handle, "qemu_init");
    drw_qemu_main_loop_fn loop_fn = (drw_qemu_main_loop_fn)dlsym(handle, "qemu_main_loop");
    drw_qemu_cleanup_fn cleanup_fn = (drw_qemu_cleanup_fn)dlsym(handle, "qemu_cleanup");

    if (!init_fn || !loop_fn) {
        const char *dle = dlerror();
        if (err_buf && err_cap > 0) {
            snprintf(err_buf, err_cap, "dlsym(qemu_init/qemu_main_loop) failed: %s", dle ? dle : "missing symbol");
        }
        dlclose(handle);
        return -3;
    }

#ifdef __APPLE__
    static int atexit_installed = 0;
    if (!atexit_installed) {
        atexit_installed = 1;
        atexit_b(^{
            if (g_drw_qemu_thread_active && pthread_equal(pthread_self(), g_drw_qemu_thread)) {
                g_drw_qemu_thread_active = 0;
                pthread_exit(NULL);
            }
        });
    }
#endif

    // Copy argv strings so QEMU's getopt/mutators never touch Swift temporary pointers
    const char **argv_copy = (const char **)calloc((size_t)argc + 1, sizeof(char *));
    if (!argv_copy) {
        dlclose(handle);
        return -4;
    }
    for (int i = 0; i < argc; ++i) {
        argv_copy[i] = argv[i] ? strdup(argv[i]) : strdup("");
    }

    drw_qemu_thread_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.init_fn = init_fn;
    ctx.loop_fn = loop_fn;
    ctx.cleanup_fn = cleanup_fn;
    ctx.argc = argc;
    ctx.argv = argv_copy;
    ctx.exit_code = 0;

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 8u * 1024u * 1024u);
#ifdef __APPLE__
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
#endif

    pthread_t th;
    int rc = pthread_create(&th, &attr, drw_qemu_thread_entry, &ctx);
    pthread_attr_destroy(&attr);

    if (rc != 0) {
        if (err_buf && err_cap > 0) snprintf(err_buf, err_cap, "pthread_create failed: %d", rc);
        for (int i = 0; i < argc; ++i) free((void *)argv_copy[i]);
        free(argv_copy);
        dlclose(handle);
        return -5;
    }

    pthread_join(th, NULL);
    for (int i = 0; i < argc; ++i) free((void *)argv_copy[i]);
    free(argv_copy);
    dlclose(handle);
    return ctx.exit_code;
}

struct drw_pcm_ring {
    uint8_t *buf;
    size_t cap;
    size_t head;
    size_t tail;
    size_t used;
    pthread_mutex_t lock;
};

drw_pcm_ring_t *drw_pcm_ring_create(size_t capacity_bytes) {
    if (capacity_bytes == 0) return NULL;
    drw_pcm_ring_t *r = (drw_pcm_ring_t *)calloc(1, sizeof(*r));
    if (!r) return NULL;
    r->buf = (uint8_t *)malloc(capacity_bytes);
    if (!r->buf) {
        free(r);
        return NULL;
    }
    r->cap = capacity_bytes;
    pthread_mutex_init(&r->lock, NULL);
    return r;
}

void drw_pcm_ring_destroy(drw_pcm_ring_t *ring) {
    if (!ring) return;
    pthread_mutex_destroy(&ring->lock);
    free(ring->buf);
    free(ring);
}

size_t drw_pcm_ring_write(drw_pcm_ring_t *ring, const uint8_t *data, size_t len) {
    if (!ring || !data || len == 0) return 0;
    pthread_mutex_lock(&ring->lock);
    size_t avail = ring->cap - ring->used;
    if (len > avail) {
        // Drop oldest frames cleanly rather than splitting PCM sample alignment mid-stream
        size_t drop = len - avail;
        if (drop > ring->used) drop = ring->used;
        ring->tail = (ring->tail + drop) % ring->cap;
        ring->used -= drop;
    }
    if (len > ring->cap) {
        data += (len - ring->cap);
        len = ring->cap;
    }
    size_t first = ring->cap - ring->head;
    if (first > len) first = len;
    memcpy(ring->buf + ring->head, data, first);
    if (len > first) {
        memcpy(ring->buf, data + first, len - first);
    }
    ring->head = (ring->head + len) % ring->cap;
    ring->used += len;
    pthread_mutex_unlock(&ring->lock);
    return len;
}

size_t drw_pcm_ring_read(drw_pcm_ring_t *ring, uint8_t *out, size_t len) {
    if (!ring || !out || len == 0) return 0;
    pthread_mutex_lock(&ring->lock);
    size_t to_read = len < ring->used ? len : ring->used;
    size_t first = ring->cap - ring->tail;
    if (first > to_read) first = to_read;
    memcpy(out, ring->buf + ring->tail, first);
    if (to_read > first) {
        memcpy(out + first, ring->buf, to_read - first);
    }
    ring->tail = (ring->tail + to_read) % ring->cap;
    ring->used -= to_read;
    pthread_mutex_unlock(&ring->lock);
    return to_read;
}

size_t drw_pcm_ring_available(const drw_pcm_ring_t *ring) {
    if (!ring) return 0;
    drw_pcm_ring_t *mutable_ring = (drw_pcm_ring_t *)ring;
    pthread_mutex_lock(&mutable_ring->lock);
    size_t u = mutable_ring->used;
    pthread_mutex_unlock(&mutable_ring->lock);
    return u;
}

void drw_pcm_ring_reset(drw_pcm_ring_t *ring) {
    if (!ring) return;
    pthread_mutex_lock(&ring->lock);
    ring->head = 0;
    ring->tail = 0;
    ring->used = 0;
    pthread_mutex_unlock(&ring->lock);
}
