// Grenoble bicycle navigation firmware for Waveshare ESP32-S3-Touch-LCD-1.28.
#include "QMI8658.h"
#include <TFT_eSPI.h>       // Include the graphics library
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <driver/gpio.h>
#include <Wire.h>
#include <Preferences.h>
#include "MapRenderer.h"
#include "ScreenPolicy.h"
#include "DisplaySettings.h"


// Global variables
TFT_eSPI tft = TFT_eSPI();  // Create object "tft"
TFT_eSprite frame = TFT_eSprite(&tft);
bool deviceConnected = false;
enum AppState {
  STATE_HOME,
  STATE_NAVIGATION,
  STATE_ARRIVED
};
AppState currentState = STATE_HOME;

// Waveshare ESP32-S3-Touch-LCD-1.28 touch controller (CST816S).
static const gpio_num_t TOUCH_IRQ_PIN = GPIO_NUM_5;
static const int TOUCH_RESET_PIN = 13;
static const uint8_t TOUCH_I2C_ADDRESS = 0x15;
static const gpio_num_t LCD_BACKLIGHT_PIN = GPIO_NUM_2;
static uint16_t screenTimeoutSeconds = 20;
static const unsigned long TOUCH_POLL_INTERVAL_MS = 25UL;
static bool touchControllerAvailable = false;
static bool screenAwake = true;
static volatile bool displayDirty = true;
static bool touchPressed = false;
static bool swipeAllowed = false;
static bool assistantLongPressSent = false;
static uint16_t touchStartX = 0, touchStartY = 0, touchLastX = 0, touchLastY = 0;
static unsigned long touchStartMillis = 0;
static DisplayPage displayPage = DisplayPage::Map;
static uint8_t screenBrightness = 100;
static bool northUp = false;
static bool highVisibility = false;
static String notificationTitle;
static String notificationMessage;
static uint32_t notificationExpiresAt = 0;
static bool notificationActive = false;
static char mediaTitle[49] = {};
static char mediaArtist[33] = {};
static char mediaSource[21] = {};
static bool mediaPlaying = false;
static bool mediaAvailable = false;
static uint8_t mediaVolume = 50;
static char messageHistoryTitles[4][25] = {};
static char messageHistoryBodies[4][97] = {};
static uint8_t messageHistoryCount = 0;
static DisplayPage pageBeforeMessages = DisplayPage::Map;
static uint16_t mapRadiusM = 150;
static uint16_t turnAlertM = 30;
static const uint16_t ZOOM_CHOICES[] = {75, 150, 300};
static const uint16_t TURN_CHOICES[] = {20, 30, 50};
static SettingItem selectedSetting = SettingItem::Brightness;
static Preferences displayPreferences;
static bool statsValid = false;
static uint32_t tripMeters = 0, totalMeters = 0, elapsedSeconds = 0;
static uint16_t arrivalMinute = 65535;
static unsigned long lastUserActivity = 0;
static unsigned long lastTouchPoll = 0;

// Live telemetry from the phone (BLE TELEMETRY packets) — meters relative to the
// same home origin as the baked map data; frozen at last-known value on disconnect
// rather than reset, since a glanced-at wearable benefits from "last known view"
// over a blank one.
float currentPosX = 0, currentPosY = 0;
float currentHeadingDeg = 0;
bool telemetryReceived = false;
static uint8_t nextTurnCode = 0;
static uint16_t nextTurnDistance = 0;
static uint8_t alertedTurnCode = 0;
static bool largeTurnAlertActive = false;
static uint32_t largeTurnAlertExpiresAt = 0;
static const uint32_t LARGE_TURN_ALERT_DURATION_MS = 10000UL;



// Live route overlay (BLE ROUTE_START/ROUTE_CHUNK/ROUTE_END/ROUTE_CLEAR) — session
// data, not baked map data, so it lives in RAM as a fixed-size buffer rather than
// flash. "build" fills up as chunks arrive; ROUTE_END atomically swaps it into
// "active" so a route is never drawn mid-transfer.
#define ROUTE_MAX_POINTS 1200
RoutePoint routeBuildBuf[ROUTE_MAX_POINTS];
RoutePoint routeActiveBuf[ROUTE_MAX_POINTS];
uint16_t routeBuildCount = 0;
static uint16_t routeExpectedCount = 0, routeNextSequence = 0;
static bool routeBuilding = false;
uint16_t routeActiveCount = 0;
bool routeReady = false;

static void clearPhoneSession() {
  telemetryReceived = false;
  currentState = STATE_HOME;
  routeReady = false;
  routeActiveCount = 0;
  routeBuildCount = 0;
  routeBuilding = false;
  nextTurnCode = 0;
  nextTurnDistance = 0;
  alertedTurnCode = 0;
  largeTurnAlertActive = false;
  displayPage = DisplayPage::Map;
  statsValid = false;
  lastUserActivity = millis();
  displayDirty = true;
}

// Phone Icon
const unsigned char ble_bitmap [] PROGMEM = {
  // '191, 20x20px
  0x07, 0xfe, 0x00, 0x0f, 0x0f, 0x00, 0x0c, 0x03, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 
  0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 
  0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0c, 0x01, 0x00, 0x0f, 0xff, 0x00, 
  0x0f, 0xff, 0x00, 0x0f, 0x9f, 0x00, 0x0f, 0xff, 0x00, 0x07, 0xfe, 0x00
};

String batteryStatus;
unsigned long lastWriteTime = 0;
BLEServer* pServer;
static BLECharacteristic *phoneCharacteristic = nullptr;

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer* pServer) {
    Serial.print("Connected to phone...");
    lastWriteTime = millis();
    deviceConnected = true;
    displayDirty = true;
  }
  void onDisconnect(BLEServer* pServer) {
    Serial.print("Disconnected...");
    pServer->startAdvertising();
    deviceConnected = false;
    clearPhoneSession();
  }
};


// Binary BLE protocol (little-endian, matches ESP32/Xtensa native order — no byte
// swapping needed). First byte of every write is the packet type:
//   0x01 TELEMETRY   {x_cm:i32, y_cm:i32, heading_decideg:i16, mode:u8}      12B
//   0x02 ROUTE_START {total_points:u16}                                      3B
//   0x03 ROUTE_CHUNK {seq:u16, count:u8, (x_cm:i32,y_cm:i32)*count}      4+8*count B
//   0x04 ROUTE_END   {}                                                      1B
//   0x05 ROUTE_CLEAR {}                                                      1B
//   0x06 SCREEN_TIMEOUT {seconds:u16; 0 disables automatic screen-off}     3B
//   0x09 NOTIFICATION {title_len:u8, body_len:u8, title, body}         3+N bytes
//   0x0A NOTIFICATION_CLEAR {}                                              1B
//   0x0B MEDIA_STATE {playing, volume, title_len, artist_len, source_len, text...}
//   0x0C MEDIA_COMMAND {1 toggle, 2 previous, 3 next, 4 volume down, 5 up}
//   0x0A NOTIFICATION_CLEAR {}                                              1B
// Positions are centimeters relative to the same home-origin local frame the
// baked map data uses (see maps/build_map.py) — converted to meters on receipt.
class MyCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *pCharacteristic) override {
    lastWriteTime = millis();
    String value = pCharacteristic->getValue();
    size_t len = value.length();
    if (len < 1) return;
    const uint8_t* d = (const uint8_t*)value.c_str();
    uint8_t type = d[0];

    switch (type) {
      case 0x01: {  // TELEMETRY
        if (len != 12 && len != 15) {
          Serial.println("TELEMETRY: bad length, dropping");
          break;
        }
        int32_t xCm, yCm;
        int16_t headingDd;
        memcpy(&xCm, d + 1, 4);
        memcpy(&yCm, d + 5, 4);
        memcpy(&headingDd, d + 9, 2);
        uint8_t mode = d[11];

        currentPosX = xCm / 100.0f;
        currentPosY = yCm / 100.0f;
        currentHeadingDeg = headingDd / 10.0f;
        telemetryReceived = true;
        const uint8_t incomingTurnCode = len == 15 ? d[12] : 0;
        const uint16_t incomingTurnDistance = len == 15
            ? (uint16_t)d[13] | ((uint16_t)d[14] << 8)
            : 0;
        const bool hasManeuver = incomingTurnCode != 0 &&
            incomingTurnCode != 1 && incomingTurnCode != 16;
        if (!hasManeuver || incomingTurnDistance > turnAlertM) {
          alertedTurnCode = 0;
          largeTurnAlertActive = false;
        } else if (incomingTurnCode != alertedTurnCode) {
          alertedTurnCode = incomingTurnCode;
          largeTurnAlertActive = true;
          largeTurnAlertExpiresAt = millis() + LARGE_TURN_ALERT_DURATION_MS;
        }
        nextTurnCode = incomingTurnCode;
        nextTurnDistance = incomingTurnDistance;

        const AppState previousState = currentState;
        switch (mode) {
          case 0: currentState = STATE_HOME; break;
          case 1: currentState = STATE_NAVIGATION; break;
          case 2: currentState = STATE_ARRIVED; break;
          default:
            Serial.println("TELEMETRY: unknown mode, defaulting to home");
            currentState = STATE_HOME;
        }
        if (previousState != currentState) lastUserActivity = millis();
        displayDirty = true;
        break;
      }

      case 0x02: {  // ROUTE_START — reset the build buffer; active route stays visible
        if (len != 3) {
          Serial.println("ROUTE_START: bad length, dropping");
          break;
        }
        routeBuildCount = 0;
        memcpy(&routeExpectedCount, d + 1, 2);
        routeNextSequence = 0;
        routeBuilding = routeExpectedCount >= 2 && routeExpectedCount <= ROUTE_MAX_POINTS;
        break;
      }

      case 0x03: {  // ROUTE_CHUNK
        if (len < 4) {
          Serial.println("ROUTE_CHUNK: bad length, dropping");
          break;
        }
        uint16_t sequence;
        memcpy(&sequence, d + 1, 2);
        uint8_t count = d[3];
        if (!routeBuilding || sequence != routeNextSequence || count == 0 ||
            routeBuildCount + count > routeExpectedCount) {
          routeBuilding = false;
          break;
        }
        if (len != (size_t)(4 + count * 8)) {
          Serial.println("ROUTE_CHUNK: length mismatch, dropping");
          routeBuilding = false;
          break;
        }
        routeNextSequence++;
        for (uint8_t i = 0; i < count && routeBuildCount < ROUTE_MAX_POINTS; i++) {
          int32_t xCm, yCm;
          memcpy(&xCm, d + 4 + i * 8, 4);
          memcpy(&yCm, d + 4 + i * 8 + 4, 4);
          routeBuildBuf[routeBuildCount].x = xCm / 100.0f;
          routeBuildBuf[routeBuildCount].y = yCm / 100.0f;
          routeBuildCount++;
        }
        break;
      }

      case 0x04: {  // ROUTE_END — atomic swap so a half-received route is never drawn
        if (len != 1 || !routeBuilding || routeBuildCount != routeExpectedCount) {
          routeBuilding = false;
          break;
        }
        routeBuilding = false;
        memcpy(routeActiveBuf, routeBuildBuf, routeBuildCount * sizeof(RoutePoint));
        routeActiveCount = routeBuildCount;
        routeReady = (routeActiveCount >= 2);
        displayDirty = true;
        break;
      }

      case 0x05: {  // ROUTE_CLEAR
        routeActiveCount = 0;
        routeBuildCount = 0;
        routeBuilding = false;
        routeReady = false;
        alertedTurnCode = 0;
        largeTurnAlertActive = false;
        displayDirty = true;
        break;
      }

      case 0x06: {  // SCREEN_TIMEOUT
        if (len != 3) {
          Serial.println("SCREEN_TIMEOUT: bad length, dropping");
          break;
        }
        const uint16_t requestedSeconds = (uint16_t)d[1] | ((uint16_t)d[2] << 8);
        if (requestedSeconds != 0 && (requestedSeconds < 5 || requestedSeconds > 40)) {
          Serial.println("SCREEN_TIMEOUT: unsupported value, keeping current setting");
          break;
        }
        screenTimeoutSeconds = requestedSeconds;
        lastUserActivity = millis();
        Serial.print("Screen timeout set to ");
        Serial.print(screenTimeoutSeconds);
        Serial.println(" seconds");
        break;
      }

      case 0x07: {  // TRIP_STATS: meters, lifetime meters, seconds, arrival minute
        if (len != 15) break;
        memcpy(&tripMeters, d + 1, 4);
        memcpy(&totalMeters, d + 5, 4);
        memcpy(&elapsedSeconds, d + 9, 4);
        memcpy(&arrivalMinute, d + 13, 2);
        statsValid = true;
        if (displayPage == DisplayPage::Trip) displayDirty = true;
        break;
      }

      case 0x08:  // HEARTBEAT: keep the connection alive before the first GPS fix
        break;

      case 0x0B: {  // MEDIA_STATE: playing, title, artist, source app
        if (len < 6 || d[3] > 48 || d[4] > 32 || d[5] > 20 ||
            len != (size_t)(6 + d[3] + d[4] + d[5])) break;
        memset(mediaTitle, 0, sizeof(mediaTitle));
        memset(mediaArtist, 0, sizeof(mediaArtist));
        memset(mediaSource, 0, sizeof(mediaSource));
        mediaVolume = d[2] > 100 ? 100 : d[2];
        memcpy(mediaTitle, d + 6, d[3]);
        memcpy(mediaArtist, d + 6 + d[3], d[4]);
        memcpy(mediaSource, d + 6 + d[3] + d[4], d[5]);
        mediaPlaying = d[1] != 0;
        mediaAvailable = d[3] != 0 || d[4] != 0;
        displayDirty = true;
        break;
      }

      case 0x09: {  // NOTIFICATION: title/message UTF-8, shown transiently
        if (len < 3 || d[1] > 24 || d[2] > 96 ||
            len != (size_t)(3 + d[1] + d[2])) break;
        notificationTitle = "";
        notificationMessage = "";
        for (uint8_t i = 0; i < d[1]; ++i) notificationTitle += (char)d[3 + i];
        for (uint8_t i = 0; i < d[2]; ++i) notificationMessage += (char)d[3 + d[1] + i];
        notificationExpiresAt = millis() + 8000UL;
        for (int i = 3; i > 0; --i) {
          memcpy(messageHistoryTitles[i], messageHistoryTitles[i - 1], sizeof(messageHistoryTitles[i]));
          memcpy(messageHistoryBodies[i], messageHistoryBodies[i - 1], sizeof(messageHistoryBodies[i]));
        }
        memset(messageHistoryTitles[0], 0, sizeof(messageHistoryTitles[0]));
        memset(messageHistoryBodies[0], 0, sizeof(messageHistoryBodies[0]));
        memcpy(messageHistoryTitles[0], d + 3, d[1]);
        memcpy(messageHistoryBodies[0], d + 3 + d[1], d[2]);
        if (messageHistoryCount < 4) messageHistoryCount++;
        notificationActive = true;
        displayDirty = true;
        break;
      }

      case 0x0A:  // NOTIFICATION_CLEAR
        notificationActive = false;
        notificationTitle = "";
        notificationMessage = "";
        displayDirty = true;
        break;

      default:
        Serial.print("Unknown BLE packet type: ");
        Serial.println(type);
    }
  }
};

void setupBLE() {
  BLEDevice::init("ESP32");
  BLEDevice::setMTU(517);  // request the max ATT MTU — default (~20B usable) would make ROUTE_CHUNK transfer crawl
  pServer = BLEDevice::createServer();
  pServer->setCallbacks(new ServerCallbacks());

  BLEService *pService = pServer->createService("12345678-1234-1234-1234-1234567890ab");
  phoneCharacteristic = pService->createCharacteristic(
      "87654321-4321-4321-4321-ba0987654321",
      BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR |
      BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
  phoneCharacteristic->addDescriptor(new BLE2902());
  phoneCharacteristic->setCallbacks(new MyCallbacks());

  pService->start();

  BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
  pAdvertising->addServiceUUID(pService->getUUID());
  pAdvertising->setScanResponse(true);
  pAdvertising->setMinPreferred(0x06);
  pAdvertising->setMaxPreferred(0x12);
  pAdvertising->start();

  Serial.println("BLE ready.");
}

void drawCenteredText(String text, int y, int textsize, uint16_t color = TFT_WHITE) {
  frame.setTextColor(color);
  frame.setTextFont(2);
  frame.setTextSize(textsize);
  int16_t h = frame.fontHeight();
  int16_t w = frame.textWidth(text);
  frame.setCursor((240 - w) / 2, y - (h / 2));
  frame.print(text);
}

static void initializeTouchController() {
  // The factory example uses GPIO13 for CST816S reset and I2C address 0x15.
  pinMode(TOUCH_RESET_PIN, OUTPUT);
  digitalWrite(TOUCH_RESET_PIN, HIGH);
  delay(50);
  digitalWrite(TOUCH_RESET_PIN, LOW);
  delay(5);
  digitalWrite(TOUCH_RESET_PIN, HIGH);
  delay(50);

  Wire.beginTransmission(TOUCH_I2C_ADDRESS);
  touchControllerAvailable = (Wire.endTransmission() == 0);
  Serial.println(touchControllerAvailable ? "Touch controller CST816S ready" : "Touch controller CST816S not found");
}

static bool readTouch(uint16_t &x, uint16_t &y, bool &isPressed) {
  // CST816S registers 0x02..0x06: finger count, X high/low, Y high/low.
  Wire.beginTransmission(TOUCH_I2C_ADDRESS);
  Wire.write((uint8_t)0x02);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(TOUCH_I2C_ADDRESS, (uint8_t)5, (uint8_t)true) != 5) return false;

  const uint8_t fingers = Wire.read();
  const uint8_t xHigh = Wire.read();
  const uint8_t xLow = Wire.read();
  const uint8_t yHigh = Wire.read();
  const uint8_t yLow = Wire.read();
  isPressed = (fingers & 0x0F) != 0;
  x = ((uint16_t)(xHigh & 0x0F) << 8) | xLow;
  y = ((uint16_t)(yHigh & 0x0F) << 8) | yLow;
  return true;
}

// -------------------------------------------------------------------------
// Setup
// -------------------------------------------------------------------------
void setup(void) {
  Serial.begin(115200);
  delay(5000);
  Serial.println("Board On!");
  Wire.begin(6, 7);   // SDA=6, SCL=7
  delay(200);
  QMI8658_init();      // starts IMU
  initializeTouchController();
  Serial.println("IMU On");
  tft.init();
  pinMode((int)LCD_BACKLIGHT_PIN, OUTPUT);
  digitalWrite((int)LCD_BACKLIGHT_PIN, HIGH);
  tft.setRotation(0);
  tft.fillScreen(COLOR_BG);
  displayPreferences.begin("velo-display", false);
  screenBrightness = displayPreferences.getUChar("brightness", 100);
  if (screenBrightness != 25 && screenBrightness != 50 &&
      screenBrightness != 75 && screenBrightness != 100) screenBrightness = 100;
  northUp = displayPreferences.getBool("north-up", false);
  highVisibility = displayPreferences.getBool("high-vis", false);
  mapRadiusM = displayPreferences.getUShort("map-radius", 150);
  if (mapRadiusM != 75 && mapRadiusM != 150 && mapRadiusM != 300) mapRadiusM = 150;
  turnAlertM = displayPreferences.getUShort("turn-alert", 30);
  if (turnAlertM != 20 && turnAlertM != 30 && turnAlertM != 50) turnAlertM = 30;
  DEV_SET_Backlight(screenBrightness);
  Serial.println("Screen On!");
  frame.createSprite(240, 240);
  setupBLE();
  lastWriteTime = millis();
  lastUserActivity = millis();
}


// -------------------------------------------------------------------------
// Main loop
// -------------------------------------------------------------------------


// The map is the universal screen now — STATE_NAVIGATION/STATE_ARRIVED just change
// what's overlaid on top of it (route, "ARRIVED" text) rather than swapping to a
// separate screen, so BLE-icon/battery drawing isn't duplicated three times.
// Draw the same simple, high-contrast turn symbol at two sizes.
static void drawTurnArrow(int cx, int cy, int size, uint8_t code) {
  const float k = size / 40.0f;
  auto xx = [=](int x) { return (int16_t)(cx + x * k); };
  auto yy = [=](int y) { return (int16_t)(cy + y * k); };
  auto line = [&](int x1, int y1, int x2, int y2) {
    frame.drawWideLine(xx(x1), yy(y1), xx(x2), yy(y2), 5 * k, TFT_WHITE);
  };
  auto head = [&](int ax, int ay, int bx, int by, int tx, int ty) {
    frame.fillTriangle(xx(ax), yy(ay), xx(bx), yy(by), xx(tx), yy(ty), TFT_WHITE);
  };
  if (code == 2 || code == 3 || code == 4 || code == 8 || code == 14 || code == 17 || code == 18 ||
      code == 5 || code == 6 || code == 7 || code == 9) {
    const int d = (code == 2 || code == 3 || code == 4 || code == 8 || code == 14 || code == 17) ? -1 : 1;
    line(-5*d, 17, -5*d, -5);
    line(-5*d, -5, 10*d, -5);
    head(6*d, -16, 6*d, 6, 19*d, -5);
  } else if (code == 10 || code == 11 || code == 15) {
    line(-10, 17, -10, -9);
    line(-10, -9, 8, -9);
    line(8, -9, 8, 3);
    head(-2, 1, 18, 1, 8, 15);
  } else if (code == 13) {
    frame.drawCircle(cx, cy, (int)(12*k), TFT_WHITE);
    line(0, 17, 0, 10);
    line(-8, -7, 8, -7);
    head(5, -15, 5, 1, 17, -7);
  } else {
    line(0, 17, 0, -8);
    head(-11, -5, 11, -5, 0, -19);
  }
}

static void drawTurnIndicator() {
  if (currentState != STATE_NAVIGATION || !telemetryReceived || !nextTurnCode) return;
  if (largeTurnAlertActive && (int32_t)(millis() - largeTurnAlertExpiresAt) >= 0) {
    largeTurnAlertActive = false;
  }
  if (largeTurnAlertActive && alertedTurnCode == nextTurnCode) {
    frame.fillRoundRect(74, 66, 92, 102, 15, TFT_BLACK);
    drawTurnArrow(120, 110, 63, nextTurnCode);
    drawCenteredText(String(nextTurnDistance) + " m", 151, 1);
  } else {
    frame.fillRoundRect(75, 31, 90, 32, 12, TFT_BLACK);
    drawTurnArrow(92, 47, 24, nextTurnCode);
    frame.setTextColor(TFT_WHITE, TFT_BLACK);
    frame.setTextFont(2);
    frame.setTextSize(1);
    frame.setCursor(108, 40);
    frame.print(String(nextTurnDistance) + " m");
  }
}

static String formatKm(uint32_t meters) {
  String value = String(meters / 1000.0f, 1);
  value.replace(".", ",");
  return value + " km";
}

static void drawTextAt(String text, int x, int y, int size, uint16_t color) {
  frame.setTextFont(2);
  frame.setTextSize(size);
  frame.setTextColor(color);
  frame.setCursor(x - frame.textWidth(text) / 2, y - frame.fontHeight() / 2);
  frame.print(text);
}

static void drawTripStats() {
  const uint16_t bg = RGB565(0x17, 0x1C, 0x24);
  const uint16_t muted = RGB565(0xA9, 0xB5, 0xC5);
  const uint16_t accent = RGB565(0x7E, 0xE1, 0xBB);
  const uint16_t divider = RGB565(0x34, 0x41, 0x4E);
  frame.fillSprite(bg);
  drawTextAt("TRAJET", 120, 35, 1, accent);
  drawTextAt(formatKm(tripMeters), 120, 70, 2, TFT_WHITE);
  drawTextAt("parcourus", 120, 96, 1, muted);
  frame.drawFastHLine(48, 114, 144, divider);
  String duration = elapsedSeconds < 3600
      ? String(elapsedSeconds / 60) + " min"
      : String(elapsedSeconds / 3600) + "h " + String((elapsedSeconds / 60) % 60);
  String arrival = "--";
  if (arrivalMinute < 1440) {
    char value[8];
    snprintf(value, sizeof(value), "%02u:%02u",
             (unsigned)(arrivalMinute / 60), (unsigned)(arrivalMinute % 60));
    arrival = value;
  }
  drawTextAt(duration, 77, 134, 1, TFT_WHITE);
  drawTextAt(arrival, 162, 134, 1, TFT_WHITE);
  drawTextAt("Ecoule", 77, 151, 1, muted);
  drawTextAt("Arrivee", 162, 151, 1, muted);
  drawTextAt(formatKm(totalMeters), 120, 176, 1, accent);
  drawTextAt("tous trajets", 120, 191, 1, muted);
  frame.drawCircle(106, 207, 3, accent);
  frame.drawCircle(120, 207, 3, accent);
  frame.fillCircle(134, 207, 3, accent);
}

static String fitNotificationText(String value, uint8_t font, uint16_t maxWidth) {
  frame.setTextFont(font);
  frame.setTextSize(1);
  if (frame.textWidth(value) <= maxWidth) return value;

  const String suffix = "...";
  while (value.length() > 0 && frame.textWidth(value + suffix) > maxWidth) {
    int lastCharacter = value.length() - 1;
    while (lastCharacter > 0 &&
           (((uint8_t)value[lastCharacter] & 0xC0) == 0x80)) {
      --lastCharacter;
    }
    value.remove(lastCharacter);
  }
  return value + suffix;
}

static void sendMediaCommand(uint8_t command) {
  if (!deviceConnected || phoneCharacteristic == nullptr) return;
  const uint8_t packet[] = {0x0C, command};
  phoneCharacteristic->setValue(packet, sizeof(packet));
  phoneCharacteristic->notify();
}

static void drawMediaPage() {
  const uint16_t bg = RGB565(0x17, 0x1C, 0x24);
  const uint16_t accent = RGB565(0x7E, 0xE1, 0xBB);
  const uint16_t muted = RGB565(0xA9, 0xB5, 0xC5);
  const uint16_t button = RGB565(0x31, 0x3D, 0x49);
  frame.fillSprite(bg);
  drawTextAt("MUSIQUE", 120, 27, 1, accent);
  drawTextAt(String("VOLUME ") + String(mediaVolume) + "%", 120, 48, 1, muted);

  if (mediaAvailable) {
    drawTextAt(fitNotificationText(String(mediaTitle), 2, 208),
               120, 78, 1, TFT_WHITE);
    drawTextAt(fitNotificationText(String(mediaArtist), 1, 208),
               120, 99, 1, muted);
    drawTextAt(mediaPlaying ? "EN LECTURE" : "EN PAUSE",
               120, 119, 1, accent);
  } else {
    drawTextAt("Aucun morceau", 120, 80, 2, TFT_WHITE);
    drawTextAt("Ouvre ton lecteur", 120, 101, 1, muted);
  }

  // Volume has its own row so it cannot crowd the three transport controls.
  frame.drawCircle(35, 145, 13, button);
  drawTextAt("-", 35, 145, 1, TFT_WHITE);
  frame.drawFastHLine(56, 145, 128, RGB565(0x3A, 0x48, 0x58));
  const int16_t volumeWidth = (128 * mediaVolume) / 100;
  if (volumeWidth > 0) frame.drawFastHLine(56, 145, volumeWidth, accent);
  frame.fillCircle(56 + volumeWidth, 145, 5, accent);
  frame.drawCircle(205, 145, 13, button);
  drawTextAt("+", 205, 145, 1, TFT_WHITE);

  frame.drawCircle(70, 174, 19, button);
  frame.fillTriangle(79, 164, 79, 184, 66, 174, TFT_WHITE);
  frame.drawFastVLine(61, 164, 20, TFT_WHITE);
  frame.fillCircle(120, 174, 23, accent);
  if (mediaPlaying) {
    frame.fillRoundRect(112, 165, 5, 18, 2, bg);
    frame.fillRoundRect(123, 165, 5, 18, 2, bg);
  } else {
    frame.fillTriangle(115, 163, 115, 185, 131, 174, bg);
  }
  frame.drawCircle(170, 174, 19, button);
  frame.fillTriangle(161, 164, 161, 184, 174, 174, TFT_WHITE);
  frame.drawFastVLine(179, 164, 20, TFT_WHITE);
  drawTextAt("Prec.", 70, 201, 1, muted);
  drawTextAt("Suiv.", 170, 201, 1, muted);
  drawTextAt("Balayer vers le bas", 120, 218, 1, muted);
}

static void drawNotificationOverlay() {
  if (!notificationActive) return;
  // The message-history page already shows the received text. Never cover its
  // heading or first entry with the transient notification card.
  if (displayPage == DisplayPage::Messages) return;
  if (currentState == STATE_NAVIGATION && nextTurnCode != 0 &&
      nextTurnCode != 1 && nextTurnCode != 16 && nextTurnDistance <= turnAlertM) return;

  // Keep the card inside the circle's safe area. Near the top edge the round
  // display is too narrow for a wide banner, so center it in the upper third.
  const int16_t x = 36, y = 40, width = 168, height = 60;
  const uint16_t panel = RGB565(0x12, 0x19, 0x22);
  const uint16_t outline = RGB565(0x3A, 0x48, 0x58);
  String contact = notificationTitle;
  const bool isWhatsApp = notificationTitle.startsWith("WhatsApp");
  const uint16_t sourceColor = isWhatsApp
      ? RGB565(0x25, 0xD3, 0x66)
      : RGB565(0x43, 0xC8, 0xE8);
  String source = isWhatsApp ? "WHATSAPP" : "SMS";
  const int16_t separator = notificationTitle.indexOf("·");
  if (separator >= 0) {
    source = notificationTitle.substring(0, separator);
    source.trim();
    source.toUpperCase();
    contact = notificationTitle.substring(separator + 2);
    contact.trim();
  }
  if (contact.isEmpty()) contact = "Inconnu";

  frame.fillRoundRect(x, y, width, height, 12, panel);
  frame.drawRoundRect(x, y, width, height, 12, outline);
  frame.fillCircle(53, 70, 12, sourceColor);
  frame.setTextFont(2);
  frame.setTextSize(1);
  frame.setTextColor(TFT_BLACK, sourceColor);
  frame.setTextDatum(MC_DATUM);
  frame.drawString(isWhatsApp ? "W" : "S", 53, 70);

  frame.setTextDatum(TL_DATUM);
  frame.setTextFont(1);
  frame.setTextColor(sourceColor, panel);
  frame.drawString(fitNotificationText(source, 1, 126), 68, 48);

  frame.setTextFont(2);
  frame.setTextColor(TFT_WHITE, panel);
  frame.drawString(fitNotificationText(contact, 126, 2), 68, 59);

  frame.setTextFont(1);
  frame.setTextColor(RGB565(0xB8, 0xC2, 0xCE), panel);
  frame.drawString(fitNotificationText(notificationMessage, 1, 126), 68, 83);
}

static void drawMessageHistory() {
  const uint16_t bg = RGB565(0x17, 0x1C, 0x24);
  const uint16_t accent = RGB565(0x7E, 0xE1, 0xBB);
  const uint16_t muted = RGB565(0xA9, 0xB5, 0xC5);
  frame.fillSprite(bg);
  drawTextAt("MESSAGES", 120, 27, 1, accent);
  if (messageHistoryCount == 0) {
    drawTextAt("Aucun message", 120, 111, 1, muted);
  } else {
    for (uint8_t i = 0; i < messageHistoryCount; ++i) {
      const int y = 44 + i * 41;
      frame.fillRoundRect(23, y, 194, 37, 7, RGB565(0x25, 0x32, 0x3D));
      frame.setTextFont(1);
      frame.setTextSize(1);
      frame.setTextColor(TFT_WHITE, RGB565(0x25, 0x32, 0x3D));
      frame.setCursor(30, y + 5);
      frame.print(messageHistoryTitles[i]);
      frame.setTextColor(muted, RGB565(0x25, 0x32, 0x3D));
      frame.setCursor(30, y + 20);
      frame.print(messageHistoryBodies[i]);
    }
  }
  drawTextAt("Glisser pour revenir", 120, 218, 1, muted);
}

static void drawDisplaySettings() {
  const uint16_t bg = RGB565(0x17, 0x1C, 0x24);
  const uint16_t accent = RGB565(0x7E, 0xE1, 0xBB);
  const uint16_t muted = RGB565(0xA9, 0xB5, 0xC5);
  const uint16_t button = RGB565(0x34, 0x41, 0x4E);
  const char *names[] = {"Luminosite", "Orientation", "Zoom carte", "Alerte virage", "Visibilite"};
  String value;
  switch (selectedSetting) {
    case SettingItem::Brightness: value = String(screenBrightness) + "%"; break;
    case SettingItem::Orientation: value = northUp ? "Nord" : "Trajet"; break;
    case SettingItem::Zoom: value = String(mapRadiusM) + " m"; break;
    case SettingItem::TurnDistance: value = String(turnAlertM) + " m"; break;
    case SettingItem::Visibility: value = highVisibility ? "Forte" : "Normale"; break;
    default: value = ""; break;
  }
  frame.fillSprite(bg);
  drawTextAt("REGLAGES", 120, 32, 1, accent);
  drawTextAt(String((int)selectedSetting + 1) + " / 5", 120, 50, 1, muted);
  drawTextAt(names[(int)selectedSetting], 120, 79, 1, TFT_WHITE);
  frame.fillRoundRect(53, 96, 32, 32, 8, button);
  frame.fillRoundRect(155, 96, 32, 32, 8, button);
  drawTextAt("-", 69, 112, 1, TFT_WHITE);
  drawTextAt("+", 171, 112, 1, TFT_WHITE);
  drawTextAt(value, 120, 112, 1, TFT_WHITE);
  frame.fillRoundRect(48, 150, 66, 30, 8, button);
  frame.fillRoundRect(126, 150, 66, 30, 8, button);
  drawTextAt("Prec.", 81, 165, 1, TFT_WHITE);
  drawTextAt("Suiv.", 159, 165, 1, TFT_WHITE);
  if (statsValid) {
    frame.fillCircle(106, 207, 3, accent);
    frame.drawCircle(120, 207, 3, accent);
    frame.drawCircle(134, 207, 3, accent);
  } else {
    frame.fillCircle(113, 207, 3, accent);
    frame.drawCircle(127, 207, 3, accent);
  }
}

static void handleSettingsTap(uint16_t x, uint16_t y) {
  if (y >= 145 && y <= 185 && x >= 43 && x <= 197) {
    selectedSetting = nextSetting(selectedSetting, x < 120 ? -1 : 1);
    displayDirty = true;
    return;
  }
  if (y < 92 || y > 133 || !((x >= 48 && x <= 88) || (x >= 152 && x <= 192))) return;
  const int direction = x < 120 ? -1 : 1;
  switch (selectedSetting) {
    case SettingItem::Brightness: {
      const uint8_t value = stepBrightness(screenBrightness, direction);
      if (value != screenBrightness) {
        screenBrightness = value;
        displayPreferences.putUChar("brightness", value);
        DEV_SET_Backlight(value);
      }
      break;
    }
    case SettingItem::Orientation:
      northUp = direction < 0;
      displayPreferences.putBool("north-up", northUp);
      break;
    case SettingItem::Zoom: {
      const uint16_t value = stepChoice(mapRadiusM, ZOOM_CHOICES, 3, direction);
      if (value != mapRadiusM) {
        mapRadiusM = value;
        displayPreferences.putUShort("map-radius", value);
      }
      break;
    }
    case SettingItem::TurnDistance: {
      const uint16_t value = stepChoice(turnAlertM, TURN_CHOICES, 3, direction);
      if (value != turnAlertM) {
        turnAlertM = value;
        displayPreferences.putUShort("turn-alert", value);
      }
      break;
    }
    case SettingItem::Visibility:
      highVisibility = direction > 0;
      displayPreferences.putBool("high-vis", highVisibility);
      break;
    default: break;
  }
  displayDirty = true;
}

void drawHomeScreen() {
  const bool onMap = displayPage == DisplayPage::Map ||
                     (displayPage == DisplayPage::Trip && !statsValid);
  if (displayPage == DisplayPage::Messages) {
    drawMessageHistory();
  } else if (displayPage == DisplayPage::Media) {
    drawMediaPage();
  } else if (displayPage == DisplayPage::Settings) {
    drawDisplaySettings();
  } else if (displayPage == DisplayPage::Trip && statsValid) {
    drawTripStats();
  } else {
    frame.fillSprite(highVisibility ? TFT_BLACK : COLOR_BG);
    if (!telemetryReceived) {
      drawMap(frame, 0, 0, 0, mapRadiusM, nullptr, 0, false, northUp, highVisibility);
      drawCenteredText("ATTENTE GPS...", 120, 1);
    } else {
      drawMap(frame, currentPosX, currentPosY, currentHeadingDeg, mapRadiusM,
              routeReady ? routeActiveBuf : nullptr,
              routeReady ? routeActiveCount : 0, true, northUp, highVisibility);
      if (currentState == STATE_ARRIVED) {
        drawCenteredText("ARRIVE", 120, 2, COLOR_RED);
      }
    }

    if (deviceConnected) {
      frame.drawBitmap(110, 215, ble_bitmap, 20, 20, TFT_WHITE);
    } else if (telemetryReceived) {
      drawCenteredText("Reconnecting...", 225, 1);
    }
    drawTurnIndicator();
    if (onMap && !nextTurnCode) {
      const uint16_t accent = RGB565(0x7E, 0xE1, 0xBB);
      if (statsValid) {
        frame.drawCircle(106, 207, 3, accent);
        frame.fillCircle(120, 207, 3, accent);
        frame.drawCircle(134, 207, 3, accent);
      } else {
        frame.drawCircle(113, 207, 3, accent);
        frame.fillCircle(127, 207, 3, accent);
      }
    }
    if (onMap && !notificationActive) drawCenteredText(batteryStatus, 15, 1);
  }
  drawNotificationOverlay();
  frame.pushSprite(0, 0);
}

static unsigned long lastBatteryUpdate = 0;
static float filteredBatteryPercent = 0.0f;
static bool batteryPercentInitialized = false;

// Approximate discharge curve for a single-cell Li-ion/LiPo pack. The Waveshare
// board exposes only battery voltage to the ESP32, so this is an estimate, not
// a fuel-gauge reading. Voltage changes with load and cell age.
struct BatteryCurvePoint { float voltage; float percent; };
static const BatteryCurvePoint BATTERY_CURVE[] = {
  {3.00f, 0.0f}, {3.30f, 5.0f}, {3.50f, 10.0f}, {3.60f, 20.0f},
  {3.65f, 30.0f}, {3.70f, 40.0f}, {3.75f, 50.0f}, {3.80f, 60.0f},
  {3.85f, 70.0f}, {3.90f, 80.0f}, {4.00f, 90.0f}, {4.10f, 97.0f},
  {4.20f, 100.0f}
};

static float estimateBatteryPercent(float voltage) {
  const size_t count = sizeof(BATTERY_CURVE) / sizeof(BATTERY_CURVE[0]);
  if (voltage <= BATTERY_CURVE[0].voltage) return 0.0f;
  if (voltage >= BATTERY_CURVE[count - 1].voltage) return 100.0f;
  for (size_t i = 1; i < count; ++i) {
    if (voltage <= BATTERY_CURVE[i].voltage) {
      const BatteryCurvePoint &low = BATTERY_CURVE[i - 1];
      const BatteryCurvePoint &high = BATTERY_CURVE[i];
      const float ratio = (voltage - low.voltage) / (high.voltage - low.voltage);
      return low.percent + ratio * (high.percent - low.percent);
    }
  }
  return 100.0f;
}

static float readBatteryVoltage() {
  uint32_t millivolts = 0;
  for (int i = 0; i < 8; ++i) millivolts += DEC_ADC_Read();
  // The board's 200k/100k divider scales battery voltage by one third.
  return (millivolts / 8.0f) * 3.0f / 1000.0f;
}

static void wakeScreen() {
  if (screenAwake) return;
  screenAwake = true;
  displayDirty = true;
  DEV_SET_Backlight(screenBrightness);
  tft.fillScreen(COLOR_BG);
  lastUserActivity = millis();
  Serial.println("Screen on");
}

static void pollTouchControls() {
  const unsigned long now = millis();
  if (!touchControllerAvailable || now - lastTouchPoll < TOUCH_POLL_INTERVAL_MS) return;
  lastTouchPoll = now;

  uint16_t x = 0, y = 0;
  bool isPressed = false;
  if (!readTouch(x, y, isPressed)) return;

  if (isPressed && !touchPressed) {
    touchPressed = true;
    touchStartX = touchLastX = x;
    touchStartY = touchLastY = y;
    touchStartMillis = now;
    assistantLongPressSent = false;
    swipeAllowed = screenAwake;
    lastUserActivity = now;
    if (!screenAwake) wakeScreen();
  }
  if (isPressed && touchPressed) {
    touchLastX = x;
    touchLastY = y;
    // Let the user hold anywhere on the map. The old small center target was
    // difficult to hit on the 1.28-inch round display. Allow normal touch
    // sensor jitter while still rejecting an intentional swipe.
    const bool heldOnMap = displayPage == DisplayPage::Map && swipeAllowed &&
        abs((int)x - (int)touchStartX) < 35 &&
        abs((int)y - (int)touchStartY) < 35;
    if (heldOnMap && !assistantLongPressSent && now - touchStartMillis >= 3000UL) {
      sendMediaCommand(6);  // Request the phone's default voice assistant.
      assistantLongPressSent = true;
    }
  }
  if (!isPressed && touchPressed) {
    touchPressed = false;
    lastUserActivity = now;
    const int dx = (int)touchLastX - (int)touchStartX;
    const int dy = (int)touchLastY - (int)touchStartY;
    if (assistantLongPressSent) {
      // The assistant request was already sent while the finger was held.
    } else if (swipeAllowed && displayPage == DisplayPage::Messages &&
        leavesMessageHistory(dx, dy)) {
      displayPage = pageBeforeMessages;
      displayDirty = true;
    } else if (swipeAllowed && displayPage == DisplayPage::Media &&
               leavesMediaPage(dx, dy)) {
      displayPage = DisplayPage::Map;
      displayDirty = true;
    } else if (swipeAllowed && displayPage != DisplayPage::Messages &&
               displayPage != DisplayPage::Media &&
               opensMessageHistory(dx, dy)) {
      pageBeforeMessages = displayPage;
      displayPage = DisplayPage::Messages;
      displayDirty = true;
    } else if (swipeAllowed && displayPage != DisplayPage::Messages &&
               displayPage != DisplayPage::Media && opensMediaPage(dx, dy)) {
      displayPage = DisplayPage::Media;
      displayDirty = true;
    } else if (swipeAllowed && abs(dx) >= 25 && abs(dx) > abs(dy) * 1.15f) {
      displayPage = swipeDisplayPage(displayPage, dx < 0, statsValid);
      displayDirty = true;
    } else if (swipeAllowed && displayPage == DisplayPage::Media &&
               abs(dx) < 15 && abs(dy) < 15 && touchStartY >= 130 &&
               touchStartY <= 198) {
      if (touchStartY < 160) {
        if (touchStartX < 52) sendMediaCommand(4);      // Volume down
        else if (touchStartX > 188) sendMediaCommand(5); // Volume up
      } else {
        if (touchStartX < 98) sendMediaCommand(2);      // Previous
        else if (touchStartX > 142) sendMediaCommand(3); // Next
        else sendMediaCommand(1);                       // Play / pause
      }
    } else if (swipeAllowed && displayPage == DisplayPage::Settings &&
               abs(dx) < 15 && abs(dy) < 15) {
      handleSettingsTap(touchStartX, touchStartY);
    }
    swipeAllowed = false;
  }
}

void loop() {
  pollTouchControls();

  if (currentState == STATE_NAVIGATION && !screenAwake) wakeScreen();
  if (shouldDimScreen(screenAwake, touchPressed, currentState == STATE_NAVIGATION,
                      screenTimeoutSeconds, millis(), lastUserActivity)) {
    DEV_SET_Backlight(0);
    screenAwake = false;
    Serial.println("Display idle; touch to wake");
  }
  if (deviceConnected && millis() - lastWriteTime > 10000) {
    Serial.println("No write received for 10s — disconnecting client");
    pServer->disconnect(pServer->getConnId());
    deviceConnected = false;
    clearPhoneSession();
  }
  if (notificationActive && (int32_t)(millis() - notificationExpiresAt) >= 0) {
    notificationActive = false;
    notificationTitle = "";
    notificationMessage = "";
    displayDirty = true;
  }
  if (millis() - lastBatteryUpdate >= 1000) {  // every 1 second
    lastBatteryUpdate = millis();
    const float measuredPercent = estimateBatteryPercent(readBatteryVoltage());
    if (!batteryPercentInitialized) {
      filteredBatteryPercent = measuredPercent;
      batteryPercentInitialized = true;
    } else {
      // Smooth small ADC/voltage fluctuations so the displayed value is steady.
      filteredBatteryPercent += 0.18f * (measuredPercent - filteredBatteryPercent);
    }
    String newStatus = String((int)roundf(filteredBatteryPercent)) + "%";
    if (newStatus != batteryStatus) {
      batteryStatus = newStatus;
      displayDirty = true;
      Serial.println(batteryStatus);
    }
  }
  // Keep BLE and touch polling alive while the display backlight is off.
  if (screenAwake && displayDirty) {
    displayDirty = false;
    drawHomeScreen();
  } else {
    delay(5);
  }
}
