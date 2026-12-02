#include "jarvis_nes.h"

#include <libretro.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

static const size_t kMaxWidth = 1024;
static const size_t kMaxHeight = 480;
static const size_t kMaxAudioFrames = 16384;

static uint32_t framebuffer[1024 * 480];
static int32_t frame_width;
static int32_t frame_height;
static int16_t audio_buffer[16384 * 2];
static int32_t audio_frames;
static double sample_rate;
static atomic_uint_least16_t button_state[2];
static bool core_ready;
static bool game_loaded;
static char system_directory[4096];
static char rom_path[4096];

static void log_message(enum retro_log_level level, const char *fmt, ...) {
    (void)level;
    (void)fmt;
}

static void input_poll(void) {}

static int16_t input_state(unsigned port, unsigned device, unsigned index, unsigned id) {
    uint16_t state;
    (void)index;
    if (port > 1 || (device & RETRO_DEVICE_MASK) != RETRO_DEVICE_JOYPAD) {
        return 0;
    }
    state = atomic_load_explicit(&button_state[port], memory_order_relaxed);
    if (id == RETRO_DEVICE_ID_JOYPAD_MASK) {
        return (int16_t)state;
    }
    if (id < 16) {
        return (int16_t)((state >> id) & 1);
    }
    return 0;
}

static void video_refresh(const void *data, unsigned width, unsigned height, size_t pitch) {
    unsigned y;
    const uint8_t *source;
    if (!data || width == 0 || height == 0 || width > kMaxWidth || height > kMaxHeight) {
        return;
    }
    source = data;
    for (y = 0; y < height; y++) {
        memcpy(framebuffer + (size_t)y * width, source + (size_t)y * pitch, (size_t)width * 4);
    }
    frame_width = (int32_t)width;
    frame_height = (int32_t)height;
}

static void audio_sample(int16_t left, int16_t right) {
    if ((size_t)audio_frames >= kMaxAudioFrames) {
        return;
    }
    audio_buffer[audio_frames * 2] = left;
    audio_buffer[audio_frames * 2 + 1] = right;
    audio_frames++;
}

static size_t audio_batch(const int16_t *data, size_t frames) {
    size_t used = frames;
    if ((size_t)audio_frames + used > kMaxAudioFrames) {
        used = kMaxAudioFrames - (size_t)audio_frames;
    }
    if (used == 0) {
        return 0;
    }
    memcpy(audio_buffer + audio_frames * 2, data, used * 2 * sizeof(int16_t));
    audio_frames += (int32_t)used;
    return used;
}

static bool environment(unsigned cmd, void *data) {
    unsigned command = cmd & 0xFFFF;
    switch (command) {
    case RETRO_ENVIRONMENT_GET_CAN_DUPE:
        if (!data) return false;
        *(bool *)data = true;
        return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
        if (!data) return false;
        return *(enum retro_pixel_format *)data == RETRO_PIXEL_FORMAT_XRGB8888;
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
    case RETRO_ENVIRONMENT_GET_CONTENT_DIRECTORY:
        if (!data || system_directory[0] == '\0') return false;
        *(const char **)data = system_directory;
        return true;
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
        if (!data) return false;
        ((struct retro_log_callback *)data)->log = log_message;
        return true;
    case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS & 0xFFFF:
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
        if (!data) return false;
        *(bool *)data = false;
        return true;
    case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO:
        if (!data) return false;
        sample_rate = ((struct retro_system_av_info *)data)->timing.sample_rate;
        return true;
    case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:
    case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
    case RETRO_ENVIRONMENT_SET_VARIABLES:
    case RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME:
    case RETRO_ENVIRONMENT_SET_PERFORMANCE_LEVEL:
    case RETRO_ENVIRONMENT_SET_SUPPORT_ACHIEVEMENTS & 0xFFFF:
    case RETRO_ENVIRONMENT_SET_GEOMETRY:
    case RETRO_ENVIRONMENT_SET_MESSAGE:
        return true;
    default:
        return false;
    }
}

static void shutdown_core(void) {
    if (!core_ready) return;
    if (game_loaded) retro_unload_game();
    retro_deinit();
    core_ready = false;
    game_loaded = false;
    frame_width = 0;
    frame_height = 0;
    audio_frames = 0;
}

int jarvis_nes_load(const char *path, const char *save_directory) {
    struct retro_game_info info;
    struct retro_system_av_info av;
    if (!path || path[0] == '\0' || strlen(path) >= sizeof(rom_path)) return 1;

    shutdown_core();
    system_directory[0] = '\0';
    if (save_directory && save_directory[0] != '\0' && strlen(save_directory) < sizeof(system_directory)) {
        snprintf(system_directory, sizeof(system_directory), "%s", save_directory);
    }
    snprintf(rom_path, sizeof(rom_path), "%s", path);
    atomic_store_explicit(&button_state[0], 0, memory_order_relaxed);
    atomic_store_explicit(&button_state[1], 0, memory_order_relaxed);
    frame_width = 0;
    frame_height = 0;
    audio_frames = 0;
    sample_rate = 48000;

    retro_set_environment(environment);
    retro_set_video_refresh(video_refresh);
    retro_set_audio_sample(audio_sample);
    retro_set_audio_sample_batch(audio_batch);
    retro_set_input_poll(input_poll);
    retro_set_input_state(input_state);
    retro_init();
    core_ready = true;

    memset(&info, 0, sizeof(info));
    info.path = rom_path;
    if (!retro_load_game(&info)) {
        shutdown_core();
        return 2;
    }
    game_loaded = true;
    retro_get_system_av_info(&av);
    if (av.timing.sample_rate > 0) sample_rate = av.timing.sample_rate;
    retro_set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
    retro_set_controller_port_device(1, RETRO_DEVICE_JOYPAD);
    return 0;
}

void jarvis_nes_unload(void) {
    shutdown_core();
}

void jarvis_nes_set_buttons(uint16_t buttons) {
    jarvis_nes_set_player_buttons(0, buttons);
}

void jarvis_nes_set_player_buttons(unsigned player, uint16_t buttons) {
    if (player > 1) return;
    atomic_store_explicit(&button_state[player], buttons, memory_order_relaxed);
}

void jarvis_nes_run_frame(void) {
    if (!game_loaded) return;
    audio_frames = 0;
    retro_run();
}

const uint32_t *jarvis_nes_framebuffer(int32_t *width, int32_t *height) {
    if (width) *width = frame_width;
    if (height) *height = frame_height;
    if (frame_width <= 0 || frame_height <= 0) return NULL;
    return framebuffer;
}

const int16_t *jarvis_nes_audio(int32_t *frames) {
    if (frames) *frames = audio_frames;
    if (audio_frames <= 0) return NULL;
    return audio_buffer;
}

double jarvis_nes_sample_rate(void) {
    return sample_rate;
}

uint8_t *jarvis_nes_save_ram(size_t *size) {
    void *ram;
    size_t ram_size;
    if (!game_loaded) {
        if (size) *size = 0;
        return NULL;
    }
    ram = retro_get_memory_data(RETRO_MEMORY_SAVE_RAM);
    ram_size = retro_get_memory_size(RETRO_MEMORY_SAVE_RAM);
    if (!ram || ram_size == 0) {
        if (size) *size = 0;
        return NULL;
    }
    if (size) *size = ram_size;
    return ram;
}
