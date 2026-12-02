#pragma once

#include <stddef.h>
#include <stdint.h>

// One NES session for the process. The FCEUmm core behind this API is global.
// Buttons use the libretro joypad bit positions: B=0, Y/turbo B=1, Select=2,
// Start=3, Up=4, Down=5, Left=6, Right=7, A=8, X/turbo A=9.
// Player 0 is the first controller port. Player 1 is the second port.
// jarvis_nes_set_buttons writes player 0.

int jarvis_nes_load(const char *path, const char *save_directory);
void jarvis_nes_unload(void);
void jarvis_nes_set_buttons(uint16_t buttons);
void jarvis_nes_set_player_buttons(unsigned player, uint16_t buttons);
void jarvis_nes_run_frame(void);
const uint32_t *jarvis_nes_framebuffer(int32_t *width, int32_t *height);
const int16_t *jarvis_nes_audio(int32_t *frames);
double jarvis_nes_sample_rate(void);
uint8_t *jarvis_nes_save_ram(size_t *size);
