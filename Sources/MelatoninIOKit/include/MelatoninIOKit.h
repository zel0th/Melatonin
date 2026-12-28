#ifndef MELATONIN_IOKIT_H
#define MELATONIN_IOKIT_H
#include <stdint.h>
/* Bridge SDK function-like macros that Swift cannot import. */
uint32_t MelatoninCanSystemSleepMessage(void);
uint32_t MelatoninSystemWillSleepMessage(void);
#endif
