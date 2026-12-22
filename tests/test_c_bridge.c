// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

#include "darwinarium_bridge.h"

static void test_hostlink_frame_and_cursor(void) {
    uint8_t fb_hdr[16] = {
        'I', 'D', 'F', 'B',
        0x92, 0x04, 0x00, 0x00, // 1170
        0xE4, 0x09, 0x00, 0x00, // 2532
        0x07, 0x00, 0x00, 0x00  // seq 7
    };
    drw_hostlink_header_t hdr;
    assert(drw_hostlink_parse_header(fb_hdr, sizeof(fb_hdr), &hdr));
    assert(hdr.magic == DRW_MAGIC_IDFB);

    drw_frame_meta_t meta;
    assert(drw_hostlink_decode_frame_meta(&hdr, &meta));
    assert(meta.width == 1170);
    assert(meta.height == 2532);
    assert(meta.sequence == 7);
    assert(meta.payload_bytes == (size_t)1170 * 2532 * 4);

    // Test cursor position decode
    drw_hostlink_header_t chdr;
    chdr.magic = DRW_MAGIC_IDCP;
    chdr.word1 = (uint32_t)(uint16_t)(int16_t)320 | ((uint32_t)(uint16_t)(int16_t)240 << 16);
    chdr.word2 = 32u | (32u << 16);
    chdr.word3 = 0x80000000u | 1280u | (800u << 16);
    drw_cursor_pos_t pos;
    assert(drw_hostlink_decode_cursor_pos(&chdr, &pos));
    assert(pos.visible == true);
    assert(pos.x == 320 && pos.y == 240);
    assert(pos.width == 32 && pos.height == 32);
    assert(pos.panel_width == 1280 && pos.panel_height == 800);

    // Test audio header decode
    uint8_t au_hdr[16] = {
        'I', 'D', 'A', 'U',
        0x80, 0xBB, 0x00, 0x00, // 48000 Hz
        0x02, 0x00, 0x00, 0x00, // 2 channels
        0x20, 0x00, 0x00, 0x00  // 32-bit float
    };
    drw_audio_format_t afmt;
    assert(drw_hostlink_decode_audio_header(au_hdr, sizeof(au_hdr), &afmt));
    assert(afmt.sample_rate == 48000 && afmt.channels == 2 && afmt.bits_per_sample == 32);
}

static void test_hostlink_input_encoders(void) {
    uint8_t pkt20[20];
    uint8_t pkt32[32];

    assert(drw_hostlink_encode_touch(pkt20, 1, 0, 0.5f, 0.25f) == 20);
    assert(memcmp(pkt20, "IDTC", 4) == 0);

    assert(drw_hostlink_encode_trackpad(pkt20, 0, 1, 0.2f, 0.8f) == 20);
    assert(memcmp(pkt20, "IDTP", 4) == 0);

    assert(drw_hostlink_encode_pointer(pkt20, 1, 1, 0.5f, 0.5f) == 20);
    assert(memcmp(pkt20, "IDPT", 4) == 0);

    assert(drw_hostlink_encode_mouse_report(pkt32, 0, 2, 4.0f, -3.0f, 0.0f, 1.0f) == 32);
    assert(memcmp(pkt32, "IDMR", 4) == 0);

    assert(drw_hostlink_encode_scroll(pkt20, -2.5f, 0.0f) == 20);
    assert(memcmp(pkt20, "IDCR", 4) == 0);

    assert(drw_hostlink_encode_key(pkt20, 0, 0x07, 0x04, true) == 20);
    assert(memcmp(pkt20, "IDKK", 4) == 0);

    assert(drw_hostlink_encode_button(pkt20, 0x0C, 0xE9, true) == 20);
    assert(memcmp(pkt20, "IDKY", 4) == 0);

    assert(drw_hostlink_encode_optin(pkt20, DRW_MAGIC_IDCU, 1) == 20);
    assert(memcmp(pkt20, "IDCU", 4) == 0);
}

static void test_memory_budget_jetsam_safety(void) {
    // iPhone 16: 8 GiB physical, realistic ~3.2 GiB available without increased-memory-limit
    drw_budget_request_t req = {
        .physical_ram_bytes = 8ull << 30,
        .process_available_bytes = 3200ull << 20,
        .requested_vm_ram_mib = 4096,
        .requested_vcpus = 6,
        .exec_mode = DRW_EXEC_TCI_INTERPRETER
    };
    drw_budget_result_t res;
    drw_validate_memory_budget(&req, &res);
    assert(res.allowed == true);
    // Must clamp safely below available - reserve (3200 - 512 = 2688 -> aligned 128 = 2688)
    assert(res.approved_vm_ram_mib <= 2688);
    assert(res.approved_vm_ram_mib >= 2048);
    // Under TCI no-JIT, vCPUs clamped to 4
    assert(res.approved_vcpus == 4);

    // Extreme low memory condition must refuse cleanly instead of Jetsam crash
    req.process_available_bytes = 700ull << 20;
    drw_validate_memory_budget(&req, &res);
    assert(res.allowed == false);
    assert(res.approved_vm_ram_mib == 0);
}

static void test_qemu_cmdline_and_boot_stages(void) {
    drw_vm_launch_spec_t spec = {
        .guest_os = DRW_GUEST_MACOS,
        .exec_mode = DRW_EXEC_TCI_INTERPRETER,
        .ram_mib = 2048,
        .vcpus = 2,
        .panel_host_port = 27042,
        .audio_host_port = 27043,
        .ssh_or_diag_port = 0,
        .kernel_path = "/app/kernel/Image",
        .initrd_path = "/app/rootfs/initramfs.cpio.gz",
        .disk_image_path = "/app/instances/mac/disk.img",
        .guest_model = "MacBookAir10,1",
        .panel_width = 1280,
        .panel_height = 800,
        .refresh_hz = 60,
        .enable_network = true,
        .enable_pauth_impdef = false
    };
    char cmd[2048];
    size_t n = drw_format_qemu_cmdline(&spec, cmd, sizeof(cmd));
    assert(n > 100);
    assert(strstr(cmd, "-machine virt,gic-version=3") != NULL);
    assert(strstr(cmd, "hostfwd=tcp:127.0.0.1:27042-:27042") != NULL);
    assert(strstr(cmd, "darwinarium.model=MacBookAir10,1") != NULL);
    assert(strstr(cmd, "virtio-blk-device") != NULL);

    drw_boot_stage_t st = DRW_BOOT_STARTING_VM;
    st = drw_parse_boot_stage_line("Linux version 6.8.0-arm64", st);
    assert(st == DRW_BOOT_LINUX_KERNEL);
    st = drw_parse_boot_stage_line("[DARWINARIUM:STAGE=LINUX_INIT]", st);
    assert(st == DRW_BOOT_LINUX_INIT);
    st = drw_parse_boot_stage_line("[DARWINARIUM:STAGE=IKERNEL]", st);
    assert(st == DRW_BOOT_IKERNEL_START);
    st = drw_parse_boot_stage_line("[DARWINARIUM:STAGE=GUEST_LAUNCHD]", st);
    assert(st == DRW_BOOT_GUEST_LAUNCHD);
    st = drw_parse_boot_stage_line("[DARWINARIUM:STAGE=READY]", st);
    assert(st == DRW_BOOT_READY);
}

static void test_pcm_ring_buffer(void) {
    drw_pcm_ring_t *r = drw_pcm_ring_create(16);
    assert(r != NULL);
    uint8_t in1[10] = {1,2,3,4,5,6,7,8,9,10};
    uint8_t in2[10] = {11,12,13,14,15,16,17,18,19,20};
    drw_pcm_ring_write(r, in1, sizeof(in1));
    assert(drw_pcm_ring_available(r) == 10);
    // Overflow cleanly drops oldest 4 bytes
    drw_pcm_ring_write(r, in2, sizeof(in2));
    assert(drw_pcm_ring_available(r) == 16);
    uint8_t out[16] = {0};
    assert(drw_pcm_ring_read(r, out, 16) == 16);
    assert(out[0] == 5 && out[15] == 20);
    assert(drw_pcm_ring_available(r) == 0);
    drw_pcm_ring_destroy(r);
}

int main(void) {
    test_hostlink_frame_and_cursor();
    test_hostlink_input_encoders();
    test_memory_budget_jetsam_safety();
    test_qemu_cmdline_and_boot_stages();
    test_pcm_ring_buffer();
    printf("[PASS] All CDarwinariumBridge C unit tests succeeded.\n");
    return 0;
}
