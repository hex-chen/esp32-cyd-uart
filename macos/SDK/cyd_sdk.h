// CYD 串口显示器 C++ SDK
// 用法：app 编译时自动 #include "cyd_sdk.h"，用户只需写 cyd_main()。
// 所有绘图先写进 240x320 1bit 离屏缓冲，调 cyd_present() 才发送到屏幕。

#ifndef CYD_SDK_H
#define CYD_SDK_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

// 宿主注入的函数表，由 app 在 dlopen 后调用 cyd_bind() 传入
typedef struct {
  void (*clear)(void);
  void (*present)(void);
  void (*pixel)(int x, int y, int on);
  void (*line)(int x1, int y1, int x2, int y2, int on);
  void (*rect)(int x, int y, int w, int h, int on);        // 空心矩形
  void (*fill_rect)(int x, int y, int w, int h, int on);   // 实心矩形
  void (*circle)(int cx, int cy, int r, int on);           // 空心圆
  void (*text)(int x, int y, const char *s, int size, int on);
  void (*put_html)(const char *html);                      // HTML 渲染到整屏
  void (*backlight)(int on);
  int  (*state)(void);                                     // bit0=串口连接 bit1=BOOT按下 bit2=触摸按下
  void (*touch_pos)(int *x, int *y, int *down);            // 当前触摸坐标
  int  (*touch_in)(int x1, int y1, int x2, int y2);        // 区域内是否被按压
  void (*sleep_ms)(int ms);                                // 延时毫秒
  void (*log)(const char *s);                              // 输出到 app 终端
} CydApi;

typedef void (*CydMainFn)(void);
extern "C" void cyd_main();  // 用户实现；C 链接保证 dlsym 可找到
extern CydApi *cyd_api;
void cyd_bind(CydApi *api);

#ifdef __cplusplus
}
#endif

// 便捷封装（C++ inline）
#ifdef __cplusplus
inline void cyd_clear()            { if (cyd_api) cyd_api->clear(); }
inline void cyd_present()          { if (cyd_api) cyd_api->present(); }
inline void cyd_pixel(int x,int y,int on) { if (cyd_api) cyd_api->pixel(x,y,on); }
inline void cyd_line(int x1,int y1,int x2,int y2,int on) { if (cyd_api) cyd_api->line(x1,y1,x2,y2,on); }
inline void cyd_rect(int x,int y,int w,int h,int on) { if (cyd_api) cyd_api->rect(x,y,w,h,on); }
inline void cyd_fill_rect(int x,int y,int w,int h,int on) { if (cyd_api) cyd_api->fill_rect(x,y,w,h,on); }
inline void cyd_circle(int cx,int cy,int r,int on) { if (cyd_api) cyd_api->circle(cx,cy,r,on); }
inline void cyd_text(int x,int y,const char *s,int size,int on) { if (cyd_api) cyd_api->text(x,y,s,size,on); }
inline void cyd_put_html(const char *html) { if (cyd_api) cyd_api->put_html(html); }
inline void cyd_backlight(int on) { if (cyd_api) cyd_api->backlight(on); }
inline int  cyd_state()            { return cyd_api ? cyd_api->state() : 0; }
// 触摸：down=1 表示正在按压，x/y 是 240x320 屏幕坐标
inline void cyd_touch(int *x, int *y, int *down) {
  if (cyd_api) cyd_api->touch_pos(x, y, down); else { *x = *y = *down = 0; }
}
inline int cyd_touch_in(int x1, int y1, int x2, int y2) {
  return cyd_api ? cyd_api->touch_in(x1, y1, x2, y2) : 0;
}
inline void cyd_sleep(int ms) { if (cyd_api) cyd_api->sleep_ms(ms); }
inline void cyd_log(const char *s) { if (cyd_api) cyd_api->log(s); }
#endif

#endif
