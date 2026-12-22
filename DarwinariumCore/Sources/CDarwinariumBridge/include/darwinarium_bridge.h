// SPDX-License-Identifier: GPL-3.0-or-later
// DarwinariumCore C ABI Bridge — HostLink wire protocol, QEMU ARM64 TCI/JIT
// argument synthesis, iOS Jetsam memory budget validation, and PCM ring buffer.

#ifndef DARWINARIUM_BRIDGE_H
#define DARWINARIUM_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Project metadata
#define DARWINARIUM_APP_NAME      "Darwinarium"
#define DARWINARIUM_DEVELOPER     "DKLabs"
#define DARWINARIUM_VERSION_STR   "0.1.0-alpha"
#define DARWINARIUM_CODENAME_STR  "Nebula"
#define DARWINARIUM_BUNDLE_ID     "space.dksocial.darwinarium"

// iDroid HostLink magic tags (little-endian 4CC, matching kernel/hostlink.h)
#define DRW_MAGIC_IDFB 0x42464449u  // 'IDFB' Framebuffer RGBA8888
#define DRW_MAGIC_IDPW 0x57504449u  // 'IDPW' Panel power / refresh / brightness
#define DRW_MAGIC_IDCB 0x42434449u  // 'IDCB' Hardware cursor RGBA8888 bitmap
#define DRW_MAGIC_IDCP 0x50434449u  // 'IDCP' Hardware cursor position & visibility
#define DRW_MAGIC_IDCX 0x58434449u  // 'IDCX' Display 3x3 linear RGB color matrix
#define DRW_MAGIC_IDSR 0x52534449u  // 'IDSR' Motion sensor requested interval
#define DRW_MAGIC_IDTS 0x53544449u  // 'IDTS' Clock sample
#define DRW_MAGIC_IDAU 0x55414449u  // 'IDAU' Audio stream format header
#define DRW_MAGIC_IDVL 0x4C564449u  // 'IDVL' Guest speaker volume

// Client -> Server magic tags
#define DRW_MAGIC_IDTC 0x43544449u  // 'IDTC' Multitouch contact
#define DRW_MAGIC_IDTP 0x50544449u  // 'IDTP' Relative trackpad contact
#define DRW_MAGIC_IDTM 0x4D544449u  // 'IDTM' Monotonic timestamp (ns)
#define DRW_MAGIC_IDKY 0x594B4449u  // 'IDKY' Phone hardware button
#define DRW_MAGIC_IDKB 0x424B4449u  // 'IDKB' External keyboard device info
#define DRW_MAGIC_IDMD 0x444D4449u  // 'IDMD' External mouse device info
#define DRW_MAGIC_IDKK 0x4B4B4449u  // 'IDKK' Keyboard HID key event
#define DRW_MAGIC_IDMR 0x524D4449u  // 'IDMR' External mouse report (32 bytes)
#define DRW_MAGIC_IDPT 0x54504449u  // 'IDPT' Pointer event (abs/rel)
#define DRW_MAGIC_IDCR 0x52434449u  // 'IDCR' Scroll / crown delta
#define DRW_MAGIC_IDCU 0x55434449u  // 'IDCU' Opt-in to hardware cursor packets
#define DRW_MAGIC_IDCO 0x4F434449u  // 'IDCO' Opt-in to display color matrix
#define DRW_MAGIC_IDNP 0x504E4449u  // 'IDNP' Frame delivery preference

typedef enum {
    DRW_BACKEND_EMBEDDED_LINUX_QEMU = 0,
    DRW_BACKEND_DARWIN_NATIVE_DIAGNOSTIC = 1
} drw_backend_kind_t;

typedef enum {
    DRW_EXEC_TCI_INTERPRETER = 0,   // Default on non-jailbroken iOS (no JIT required)
    DRW_EXEC_TCG_JIT = 1            // Optional when legitimately enabled via debugger/entitlement
} drw_exec_mode_t;

typedef enum {
    DRW_GUEST_IOS = 0,
    DRW_GUEST_MACOS = 1,
    DRW_GUEST_IPADOS = 2
} drw_guest_os_t;

typedef enum {
    DRW_BOOT_IDLE = 0,
    DRW_BOOT_VALIDATING_BUDGET = 1,
    DRW_BOOT_STARTING_VM = 2,
    DRW_BOOT_LINUX_KERNEL = 3,
    DRW_BOOT_LINUX_INIT = 4,
    DRW_BOOT_IKERNEL_START = 5,
    DRW_BOOT_GUEST_LAUNCHD = 6,
    DRW_BOOT_FIRST_FRAME = 7,
    DRW_BOOT_READY = 8,
    DRW_BOOT_STALLED = 9,
    DRW_BOOT_FAILED = 10
} drw_boot_stage_t;

typedef struct {
    uint32_t magic;
    uint32_t word1;
    uint32_t word2;
    uint32_t word3;
} drw_hostlink_header_t;

typedef struct {
    uint32_t width;
    uint32_t height;
    uint32_t sequence;
    size_t payload_bytes;
} drw_frame_meta_t;

typedef struct {
    int16_t x;
    int16_t y;
    uint16_t width;
    uint16_t height;
    uint16_t panel_width;
    uint16_t panel_height;
    bool visible;
} drw_cursor_pos_t;

typedef struct {
    uint32_t sample_rate;
    uint32_t channels;
    uint32_t bits_per_sample;
} drw_audio_format_t;

typedef struct {
    uint64_t physical_ram_bytes;
    uint64_t process_available_bytes;
    uint32_t requested_vm_ram_mib;
    uint32_t requested_vcpus;
    drw_exec_mode_t exec_mode;
} drw_budget_request_t;

typedef struct {
    bool allowed;
    uint32_t approved_vm_ram_mib;
    uint32_t approved_vcpus;
    uint32_t host_reserve_mib;
    char reason[256];
} drw_budget_result_t;

typedef struct {
    drw_guest_os_t guest_os;
    drw_exec_mode_t exec_mode;
    uint32_t ram_mib;
    uint32_t vcpus;
    uint16_t panel_host_port;
    uint16_t audio_host_port;
    uint16_t ssh_or_diag_port;
    const char *kernel_path;
    const char *initrd_path;
    const char *disk_image_path;
    const char *guest_model;
    uint32_t panel_width;
    uint32_t panel_height;
    uint32_t refresh_hz;
    bool enable_network;
    bool enable_pauth_impdef;
} drw_vm_launch_spec_t;

// HostLink wire parsing / encoding
bool drw_hostlink_parse_header(const uint8_t *buf, size_t len, drw_hostlink_header_t *out_hdr);
bool drw_hostlink_decode_frame_meta(const drw_hostlink_header_t *hdr, drw_frame_meta_t *out_meta);
bool drw_hostlink_decode_cursor_pos(const drw_hostlink_header_t *hdr, drw_cursor_pos_t *out_pos);
bool drw_hostlink_decode_audio_header(const uint8_t *buf, size_t len, drw_audio_format_t *out_fmt);

size_t drw_hostlink_encode_touch(uint8_t out20[20], uint32_t finger, uint32_t phase, float x, float y);
size_t drw_hostlink_encode_trackpad(uint8_t out20[20], uint32_t finger, uint32_t phase, float x, float y);
size_t drw_hostlink_encode_pointer(uint8_t out20[20], uint32_t buttons, uint32_t flags, float x, float y);
size_t drw_hostlink_encode_mouse_report(uint8_t out32[32], uint32_t slot, uint32_t buttons,
                                        float dx, float dy, float wheel_h, float wheel_v);
size_t drw_hostlink_encode_scroll(uint8_t out20[20], float dy, float dx);
size_t drw_hostlink_encode_key(uint8_t out20[20], uint32_t slot, uint32_t hid_page, uint32_t hid_usage, bool down);
size_t drw_hostlink_encode_button(uint8_t out20[20], uint32_t hid_page, uint32_t hid_usage, bool down);
size_t drw_hostlink_encode_timestamp(uint8_t out20[20], uint64_t monotonic_ns);
size_t drw_hostlink_encode_optin(uint8_t out20[20], uint32_t magic, uint32_t value);

// Memory budget validator (safe against iOS Jetsam)
void drw_validate_memory_budget(const drw_budget_request_t *req, drw_budget_result_t *out);

// QEMU ARM64 command-line synthesizer (returns number of bytes written, or 0 on overflow)
size_t drw_format_qemu_cmdline(const drw_vm_launch_spec_t *spec, char *out_buf, size_t out_cap);

// Boot stage parser from Linux serial / darwinarium-agent output line
drw_boot_stage_t drw_parse_boot_stage_line(const char *line, drw_boot_stage_t current);

// Real iOS / Darwin JIT capability probe (csops CS_DEBUGGED, CS_KILL, sysctl P_TRACED, mmap MAP_JIT)
typedef struct {
    int32_t pid;
    uint32_t csops_flags;
    bool csops_ok;
    bool cs_debugged;
    bool cs_kill_disabled;
    bool p_traced;
    bool map_jit_ok;
    bool jit_available;
    char summary[256];
} drw_jit_probe_t;

void drw_probe_jit_status(drw_jit_probe_t *out);

// Launches an embedded QEMU ARM64 framework binary (e.g. qemu-aarch64-softmmu or qemu-aarch64-softmmu-jit)
// on a dedicated pthread with atexit_b exit() trapping so QEMU termination never kills the iOS host app.
// Returns 0 on clean VM poweroff, non-zero on error, writing error details into err_buf if provided.
int32_t drw_qemu_run_framework(
    const char *dylib_path,
    int argc,
    const char *const *argv,
    char *err_buf,
    size_t err_cap
);

// Lock-safe PCM ring buffer for AVAudioEngine sink
typedef struct drw_pcm_ring drw_pcm_ring_t;
drw_pcm_ring_t *drw_pcm_ring_create(size_t capacity_bytes);
void drw_pcm_ring_destroy(drw_pcm_ring_t *ring);
size_t drw_pcm_ring_write(drw_pcm_ring_t *ring, const uint8_t *data, size_t len);
size_t drw_pcm_ring_read(drw_pcm_ring_t *ring, uint8_t *out, size_t len);
size_t drw_pcm_ring_available(const drw_pcm_ring_t *ring);
void drw_pcm_ring_reset(drw_pcm_ring_t *ring);

#ifdef __cplusplus
}
#endif

#endif // DARWINARIUM_BRIDGE_H
