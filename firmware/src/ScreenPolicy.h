#pragma once
#include <stdint.h>

// Unsigned subtraction also handles millis() wrapping around.
static inline bool shouldDimScreen(bool awake, bool touching, bool navigating,
                                   uint16_t seconds, uint32_t now,
                                   uint32_t lastActivity) {
  return awake && !touching && !navigating && seconds > 0 &&
         (uint32_t)(now - lastActivity) >= (uint32_t)seconds * 1000U;
}
