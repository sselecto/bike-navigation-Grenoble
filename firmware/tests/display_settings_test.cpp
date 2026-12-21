#include "../src/DisplaySettings.h"
#include <assert.h>

int main() {
  using P = DisplayPage;
  assert(swipeDisplayPage(P::Map, true, true) == P::Trip);
  assert(swipeDisplayPage(P::Map, true, false) == P::Map);
  assert(swipeDisplayPage(P::Settings, true, true) == P::Map);
  assert(swipeDisplayPage(P::Settings, false, true) == P::Settings);
  assert(swipeDisplayPage(P::Map, false, true) == P::Settings);
  assert(swipeDisplayPage(P::Map, false, false) == P::Settings);
  assert(swipeDisplayPage(P::Trip, false, true) == P::Map);
  assert(swipeDisplayPage(P::Trip, true, true) == P::Trip);
  assert(stepBrightness(25, -1) == 25);
  assert(stepBrightness(100, 1) == 100);
  assert(stepBrightness(50, -1) == 25);
  assert(stepBrightness(50, 1) == 75);
  using S = SettingItem;
  assert(nextSetting(S::Brightness, -1) == S::Visibility);
  assert(nextSetting(S::Visibility, 1) == S::Brightness);
  assert(nextSetting(S::Zoom, 1) == S::TurnDistance);
  const uint16_t zoom[] = {75, 150, 300};
  const uint16_t turns[] = {20, 30, 50};
  assert(stepChoice(75, zoom, 3, -1) == 75);
  assert(stepChoice(150, zoom, 3, 1) == 300);
  assert(stepChoice(30, turns, 3, -1) == 20);
  assert(stepChoice(50, turns, 3, 1) == 50);
  assert(opensMessageHistory(0, 30));
  assert(opensMessageHistory(15, 25));
  assert(!opensMessageHistory(50, 55));
  assert(!opensMessageHistory(0, 24));
  assert(leavesMessageHistory(0, -30));
  assert(leavesMessageHistory(0, 30));
  assert(leavesMessageHistory(-30, 0));
  assert(leavesMessageHistory(30, 0));
  assert(!leavesMessageHistory(0, 24));
  assert(!leavesMessageHistory(10, -20));
}
