#include "MelatoninIOKit.h"
#include <IOKit/IOMessage.h>
uint32_t MelatoninCanSystemSleepMessage(void) {
    return (uint32_t)kIOMessageCanSystemSleep;
}
uint32_t MelatoninSystemWillSleepMessage(void) {
    return (uint32_t)kIOMessageSystemWillSleep;
}
