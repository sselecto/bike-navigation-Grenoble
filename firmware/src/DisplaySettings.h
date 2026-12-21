#pragma once
#include <stdint.h>
#include <stdlib.h>

enum class DisplayPage : uint8_t { Map, Trip, Settings, Messages, Media };

static inline DisplayPage swipeDisplayPage(DisplayPage page, bool left, bool tripAvailable) {
  if (page == DisplayPage::Map) {
    if (left) return tripAvailable ? DisplayPage::Trip : DisplayPage::Map;
    return DisplayPage::Settings;
  }
  if (page == DisplayPage::Settings && left) return DisplayPage::Map;
  if (page == DisplayPage::Trip && !left) return DisplayPage::Map;
  return page;
}

static inline uint8_t stepBrightness(uint8_t current, int direction) {
  int value = (int)current + (direction > 0 ? 25 : -25);
  if (value < 25) value = 25;
  if (value > 100) value = 100;
  return (uint8_t)value;
}

enum class SettingItem : uint8_t { Brightness, Orientation, Zoom, TurnDistance, Visibility, Count };

static inline SettingItem nextSetting(SettingItem item, int direction) {
  const int count = (int)SettingItem::Count;
  return (SettingItem)(((int)item + (direction > 0 ? 1 : count - 1)) % count);
}

static inline uint16_t stepChoice(uint16_t current, const uint16_t *choices,
                                  uint8_t count, int direction) {
  if (!count) return current;
  int index = 0;
  for (int i = 0; i < count; ++i) if (choices[i] == current) index = i;
  index += direction > 0 ? 1 : -1;
  if (index < 0) index = 0;
  if (index >= count) index = count - 1;
  return choices[index];
}

static inline bool opensMessageHistory(int16_t dx, int16_t dy) {
  return dy >= 25 && dy > (int32_t)abs(dx) * 1.15f;
}

static inline bool opensMediaPage(int16_t dx, int16_t dy) {
  return dy <= -25 && -dy > (int32_t)abs(dx) * 1.15f;
}

static inline bool leavesMediaPage(int16_t dx, int16_t dy) {
  return dy >= 25 && dy > (int32_t)abs(dx) * 1.15f;
}

static inline bool leavesMessageHistory(int16_t dx, int16_t dy) {
  const int32_t ax = abs(dx), ay = abs(dy);
  return (ax >= 25 && ax > ay * 1.15f) ||
         (ay >= 25 && ay > ax * 1.15f);
}
