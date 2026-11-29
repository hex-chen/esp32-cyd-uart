// 示例：点、线、矩形、圆、文字、HTML、状态查询
// app 会自动在前面加 #include "cyd_sdk.h"，不用自己写。

void cyd_main() {
  cyd_clear();

  // 单点与线
  cyd_pixel(10, 10, 1);
  cyd_line(0, 0, 239, 319, 1);

  // 矩形与圆
  cyd_rect(20, 40, 80, 40, 1);
  cyd_fill_rect(20, 90, 80, 10, 1);
  cyd_circle(120, 160, 40, 1);

  // 文字（坐标是左上角，size 是字号）
  cyd_text(20, 140, "C++ 控制屏幕", 20, 1);
  cyd_text(20, 175, "点线矩形圆 + HTML", 14, 1);

  // 状态：bit0=串口已连接, bit1=BOOT 按下
  int st = cyd_state();
  char buf[64];
  snprintf(buf, sizeof(buf), "state=%d connected=%d boot=%d", st, st & 1, (st >> 1) & 1);
  cyd_log(buf);

  // 触摸：返回按压坐标 / 区域内是否按压
  int tx = 0, ty = 0, down = 0;
  cyd_touch(&tx, &ty, &down);
  if (down) cyd_fill_rect(tx - 3, ty - 3, 6, 6, 1);
  if (cyd_touch_in(20, 20, 100, 100)) cyd_fill_rect(200, 20, 20, 20, 1);

  cyd_present();  // 真正发送到屏幕

  // 延时动画：sleep 毫秒，每次移动一个方块并刷新
  for (int x = 0; x < 200; x += 20) {
    cyd_clear();
    cyd_fill_rect(x, 280, 16, 16, 1);
    cyd_present();
    cyd_sleep(100);
  }

  // HTML 整屏渲染（会覆盖上面的图）
  // cyd_put_html("<h1>你好</h1><p style='font-size:18px'>HTML 直接上屏</p>");
  // cyd_present();
}
