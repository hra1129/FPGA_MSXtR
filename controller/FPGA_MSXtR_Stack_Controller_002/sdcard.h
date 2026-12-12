#ifndef SDCARD_H
#define SDCARD_H

#include <stdbool.h>
#include <stdint.h>

typedef enum {
	SDCARD_INIT_READY,
	SDCARD_INIT_NO_RESPONSE,
	SDCARD_INIT_FAILED
} sdcard_init_result_t;

bool sdcard_init_and_mount(void);
sdcard_init_result_t sdcard_init_card( bool quick_probe );
void sdcard_unmount(void);
uint32_t sdcard_get_sector_count(void);
void sdcard_print_root_directory(void);

#endif
