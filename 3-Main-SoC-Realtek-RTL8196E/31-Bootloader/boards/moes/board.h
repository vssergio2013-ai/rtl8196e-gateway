/*
 * board.h — MOES NH-GWZ1 REV1.0.1
 * Based on verified DDR register values from the original MOES bootloader.
 */
#ifndef __BOARD_H__
#define __BOARD_H__

#define BOARD_DRAM_BANNER "32MB"
#define BOARD_DRAM_TOP_KSEG1 0xA2000000
#define BOARD_STAGE2_MAX_SIZE 0x00100000

#define BOARD_DDR_REG_1004 0x54480000
#define BOARD_DDR_REG_1008 0x90E36920

#endif /* __BOARD_H__ */
