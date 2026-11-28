/* CYD (ESP32-2432S028R) 串口显示器固件
 *
 * USB 串口收 1bit 点阵帧，直接画到 240x320 屏。板子不带任何字库。
 *
 * 帧格式（小端）：
 *   A5 5A | CMD(1) | LEN(2) | PAYLOAD(LEN) | CHK(1)
 *   CHK = (CMD + LEN_LO + LEN_HI + 所有 PAYLOAD 字节) & 0xFF
 *   回复：OK <CMD>\n  或  ERR <CMD>\n
 *
 * CMD:
 *   0x01 DRAW_FULL  PAYLOAD=9600 字节，240x320 1bpp，MSB first，行优先，1=白
 *   0x02 CLEAR      PAYLOAD=0，整屏黑
 *   0x03 BL         PAYLOAD=1 字节，0=熄屏 1=亮屏
 *   0x04 PING       PAYLOAD=0，回复 PONG\n *   0x05 STATUS     PAYLOAD=0，回复 ST <bit0=BOOT按下>\n
 *
 * 超时 2s 未收满一帧 -> 丢弃并重新同步。
 * BOOT 按键：短按切换背光；长按 >=1s 清屏。
 */

#include <Arduino.h>
#include <TFT_eSPI.h>

#define BL_PIN     21
#define BOOT_PIN   0
#define SCREEN_W   240
#define SCREEN_H   320
#define FULL_BYTES (SCREEN_W * SCREEN_H / 8)   // 9600
#define FRAME_TIMEOUT_MS 2000
#define HOLD_MS    1000

#define SYNC1 0xA5
#define SYNC2 0x5A
#define CMD_DRAW  0x01
#define CMD_CLEAR 0x02
#define CMD_BL    0x03
#define CMD_PING  0x04
#define CMD_STAT  0x05

TFT_eSPI tft = TFT_eSPI();
static uint8_t payload[FULL_BYTES];
static uint16_t g_len = 0;

static bool bootDown = false;       // BOOT 当前是否按下（供 STATUS 查询）
static bool bootLast = HIGH;
static bool pressing = false;
static uint32_t pressAt = 0;
static bool longFired = false;
static bool blOn = true;
static uint32_t splashUntil = 0;
static bool splash = true;

static void backlight(bool on) {
  blOn = on;
  digitalWrite(BL_PIN, on ? HIGH : LOW);
}

static void clear_screen() {
  tft.fillScreen(TFT_BLACK);
  splash = false;
}

static void draw_full(const uint8_t *bmp) {
  tft.drawBitmap(0, 0, bmp, SCREEN_W, SCREEN_H, TFT_WHITE);
  splash = false;
}

static void show_splash() {
  tft.fillScreen(TFT_BLACK);
  tft.setTextDatum(MC_DATUM);
  tft.setTextColor(TFT_WHITE, TFT_BLACK);
  tft.setTextSize(2);
  tft.drawString("SERIAL DISPLAY", SCREEN_W / 2, SCREEN_H / 2 - 30);
  tft.setTextSize(1);
  tft.setTextColor(TFT_CYAN, TFT_BLACK);
  tft.drawString("240x320  115200", SCREEN_W / 2, SCREEN_H / 2);
  tft.drawString("waiting for frames...", SCREEN_W / 2, SCREEN_H / 2 + 20);
  splash = true;
  splashUntil = millis() + 2000;
}

// 读一帧；成功返回 CMD，失败返回 -1（超时/长度/校验错误）
static int read_frame() {
  uint8_t c;
  if (!Serial.available()) return -1;   // 空闲时不阻塞，保证按键响应

  // 找帧头
  while (Serial.readBytes(&c, 1) == 1) {
    if (c == SYNC1) break;
  }
  if (Serial.readBytes(&c, 1) != 1 || c != SYNC2) return -1;

  uint8_t cmd, lo, hi;
  if (Serial.readBytes(&cmd, 1) != 1) return -1;
  if (Serial.readBytes(&lo, 1) != 1) return -1;
  if (Serial.readBytes(&hi, 1) != 1) return -1;
  uint16_t len = (uint16_t)lo | ((uint16_t)hi << 8);
  if (len > FULL_BYTES) {
    Serial.printf("ERR len %u\n", len);
    return -1;
  }
  if (len && Serial.readBytes(payload, len) != len) {
    Serial.println("ERR timeout payload");
    return -1;
  }
  g_len = len;
  uint8_t chk;
  if (Serial.readBytes(&chk, 1) != 1) return -1;

  uint8_t sum = (uint8_t)(cmd + lo + hi);
  for (uint16_t i = 0; i < len; i++) sum = (uint8_t)(sum + payload[i]);
  if (sum != chk) {
    Serial.printf("ERR chk got=%02x want=%02x\n", chk, sum);
    return -1;
  }
  return cmd;
}

static void handle_cmd(int cmd, uint16_t len) {
  bool ok = false;
  switch (cmd) {
    case CMD_DRAW:
      ok = (len == FULL_BYTES);
      if (ok) draw_full(payload);
      break;
    case CMD_CLEAR:
      ok = (len == 0);
      if (ok) clear_screen();
      break;
    case CMD_BL:
      ok = (len == 1);
      if (ok) backlight(payload[0] != 0);
      break;
    case CMD_PING:
      ok = (len == 0);
      if (ok) Serial.println("PONG");
      break;
    case CMD_STAT:
      ok = (len == 0);
      if (ok) Serial.printf("ST %d\n", bootDown ? 1 : 0);
      break;
  }
  if (cmd != CMD_PING && cmd != CMD_STAT)
    Serial.printf(ok ? "OK %02X\n" : "ERR %02X\n", cmd);
}

static void on_short() {
  backlight(!blOn);
}

static void on_long() {
  clear_screen();
}

void setup() {
  Serial.begin(115200);
  Serial.setTimeout(FRAME_TIMEOUT_MS);
  Serial.println("\n=== CYD Serial Display ===");
  Serial.println("240x320 1bpp MSB-first, 115200");

  pinMode(BL_PIN, OUTPUT);
  backlight(true);
  pinMode(BOOT_PIN, INPUT_PULLUP);

  tft.init();
  tft.setRotation(0);
  show_splash();
}

void loop() {
  int cmd = read_frame();
  if (cmd >= 0) handle_cmd(cmd, g_len);

  if (splash && millis() >= splashUntil) {
    clear_screen();
  }

  bool b = digitalRead(BOOT_PIN);
  bootDown = (b == LOW);
  if (bootLast == HIGH && b == LOW) {
    delay(40);
    if (digitalRead(BOOT_PIN) == LOW) {
      pressing = true;
      pressAt = millis();
      longFired = false;
    }
  }
  if (pressing && !longFired && millis() - pressAt >= HOLD_MS) {
    on_long();
    longFired = true;
  }
  if (bootLast == LOW && b == HIGH && pressing) {
    pressing = false;
    if (!longFired) on_short();
  }
  bootLast = b;
}
