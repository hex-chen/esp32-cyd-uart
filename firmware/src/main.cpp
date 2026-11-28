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
 *   0x04 PING       PAYLOAD=0，回复 PONG
 *   0x05 STATUS     PAYLOAD=0，回复 ST <bit0=BOOT按下 bit2=触摸按下>
 *   0x06 TOUCH_POS  PAYLOAD=0，回复 TP <down> <x> <y>
 *   0x07 TOUCH_IN   PAYLOAD=8（x1,y1,x2,y2 uint16 LE），回复 TI <0/1>
 *   0x08 TOUCH_RAW  PAYLOAD=0，回复 TR <rx> <ry> <down>
 *   0x09 TOUCH_CAL  PAYLOAD=10（xmin,xmax,ymin,ymax uint16 LE + flags）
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

// XPT2046 触摸屏（共用屏幕 SPI 引脚，单独 CS）
#define TOUCH_CS   33
#define TOUCH_IRQ  36
#define TOUCH_CLK  14
#define TOUCH_MOSI 13
#define TOUCH_MISO 12

#define SYNC1 0xA5
#define SYNC2 0x5A
#define CMD_DRAW  0x01
#define CMD_CLEAR 0x02
#define CMD_BL    0x03
#define CMD_PING  0x04
#define CMD_STAT  0x05
#define CMD_TPOS  0x06
#define CMD_TIN   0x07
#define CMD_TRAW  0x08
#define CMD_TCAL  0x09

TFT_eSPI tft = TFT_eSPI();
static uint8_t payload[FULL_BYTES];
static uint16_t g_len = 0;

static bool bootDown = false;
static bool bootLast = HIGH;
static bool pressing = false;
static uint32_t pressAt = 0;
static bool longFired = false;
static bool blOn = true;
static uint32_t splashUntil = 0;
static bool splash = true;

// 触摸校准（默认值，实测后用 CMD_TCAL 覆盖）
static uint16_t calXMin = 200, calXMax = 3700;
static uint16_t calYMin = 200, calYMax = 3900;
static uint8_t calFlags = 0;                   // bit0=交换XY bit1=X翻转 bit2=Y翻转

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

// ---- XPT2046 软件 SPI ----
static uint16_t xpt_read(uint8_t cmd) {
  uint16_t val = 0;
  digitalWrite(TOUCH_CS, LOW);
  for (int i = 7; i >= 0; i--) {
    digitalWrite(TOUCH_CLK, LOW);
    digitalWrite(TOUCH_MOSI, (cmd >> i) & 1);
    digitalWrite(TOUCH_CLK, HIGH);
  }
  delayMicroseconds(12);
  for (int i = 0; i < 16; i++) {
    digitalWrite(TOUCH_CLK, LOW);
    digitalWrite(TOUCH_CLK, HIGH);
    if (i >= 4 && i < 16) val = (val << 1) | digitalRead(TOUCH_MISO);
  }
  digitalWrite(TOUCH_CS, HIGH);
  return val;
}

static bool touch_raw(uint16_t *rx, uint16_t *ry) {
  bool down = (digitalRead(TOUCH_IRQ) == LOW);
  *rx = xpt_read(0xD0);    // X
  *ry = xpt_read(0x90);    // Y
  return down;
}

static bool touch_pos(int *x, int *y) {
  uint16_t rx, ry;
  bool down = touch_raw(&rx, &ry);
  int vx = (int)rx, vy = (int)ry;
  if (calFlags & 0x01) { int t = vx; vx = vy; vy = t; }
  vx = (vx - calXMin) * SCREEN_W / (int)(calXMax - calXMin);
  vy = (vy - calYMin) * SCREEN_H / (int)(calYMax - calYMin);
  if (calFlags & 0x02) vx = SCREEN_W - 1 - vx;
  if (calFlags & 0x04) vy = SCREEN_H - 1 - vy;
  *x = constrain(vx, 0, SCREEN_W - 1);
  *y = constrain(vy, 0, SCREEN_H - 1);
  return down;
}

// 读一帧；成功返回 CMD，失败返回 -1
static int read_frame() {
  uint8_t c;
  if (!Serial.available()) return -1;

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
    case CMD_STAT: {
      ok = (len == 0);
      int tx, ty;
      bool td = touch_pos(&tx, &ty);
      if (ok) Serial.printf("ST %d\n", (bootDown ? 1 : 0) | (td ? 4 : 0));
      break;
    }
    case CMD_TPOS: {
      ok = (len == 0);
      int tx, ty;
      bool td = touch_pos(&tx, &ty);
      if (ok) Serial.printf("TP %d %d %d\n", td ? 1 : 0, tx, ty);
      break;
    }
    case CMD_TIN: {
      ok = (len == 8);
      if (ok) {
        uint16_t x1 = payload[0] | (payload[1] << 8);
        uint16_t y1 = payload[2] | (payload[3] << 8);
        uint16_t x2 = payload[4] | (payload[5] << 8);
        uint16_t y2 = payload[6] | (payload[7] << 8);
        int tx, ty;
        bool td = touch_pos(&tx, &ty);
        bool in = td && tx >= x1 && tx <= x2 && ty >= y1 && ty <= y2;
        Serial.printf("TI %d\n", in ? 1 : 0);
      }
      break;
    }
    case CMD_TRAW: {
      ok = (len == 0);
      uint16_t rx, ry;
      bool td = touch_raw(&rx, &ry);
      if (ok) Serial.printf("TR %u %u %d\n", rx, ry, td ? 1 : 0);
      break;
    }
    case CMD_TCAL:
      ok = (len == 10);
      if (ok) {
        calXMin = payload[0] | (payload[1] << 8);
        calXMax = payload[2] | (payload[3] << 8);
        calYMin = payload[4] | (payload[5] << 8);
        calYMax = payload[6] | (payload[7] << 8);
        calFlags = payload[8];
      }
      break;
  }
  if (cmd != CMD_PING && cmd != CMD_STAT && cmd != CMD_TPOS &&
      cmd != CMD_TIN && cmd != CMD_TRAW)
    Serial.printf(ok ? "OK %02X\n" : "ERR %02X\n", cmd);
}

static void on_short() { backlight(!blOn); }
static void on_long() { clear_screen(); }

void setup() {
  Serial.begin(115200);
  Serial.setTimeout(FRAME_TIMEOUT_MS);

  pinMode(BL_PIN, OUTPUT);
  backlight(true);
  pinMode(BOOT_PIN, INPUT_PULLUP);
  pinMode(TOUCH_CS, OUTPUT);
  digitalWrite(TOUCH_CS, HIGH);
  pinMode(TOUCH_CLK, OUTPUT);
  pinMode(TOUCH_MOSI, OUTPUT);
  pinMode(TOUCH_MISO, INPUT);
  pinMode(TOUCH_IRQ, INPUT);

  tft.init();
  tft.setRotation(0);
  show_splash();
}

void loop() {
  int cmd = read_frame();
  if (cmd >= 0) handle_cmd(cmd, g_len);

  if (splash && millis() >= splashUntil) clear_screen();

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
