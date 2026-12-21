#include "../src/ScreenPolicy.h"
#include <assert.h>

int main() {
  const uint16_t delays[] = {5, 10, 15, 20, 30, 40};
  for (auto seconds : delays) {
    const uint32_t deadline = seconds * 1000U;
    assert(!shouldDimScreen(true, false, false, seconds, 100 + deadline - 1, 100));
    assert(shouldDimScreen(true, false, false, seconds, 100 + deadline, 100));
    assert(!shouldDimScreen(true, true, false, seconds, 100 + deadline, 100));
    assert(!shouldDimScreen(true, false, true, seconds, 100 + deadline, 100));
    assert(!shouldDimScreen(false, false, false, seconds, 100 + deadline, 100));
  }
  assert(!shouldDimScreen(true, false, false, 0, 90000, 0));
  assert(shouldDimScreen(true, false, false, 5, 2500, UINT32_MAX - 3000));
}
