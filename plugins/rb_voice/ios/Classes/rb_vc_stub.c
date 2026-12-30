//
//  rb_vc_stub.c — 7.0：变声引擎（MeanVC2 / ONNX / 局域网变声旁路）已整体剥离。
//
//  这里只提供同名空实现，保证 RbVoicePlugin.m 里的音频 I/O、日志、来电事件
//  代码路径原样编译、行为退化为「纯直通」：引擎永远 not ready，插件内部所有
//  变声分支自动走原声分支，不会加载任何模型、不会创建 ONNX 会话。
//
#include "RbMeanvc2.h"
#include "rb_sidecar.h"
#include <stddef.h>

static const char *kStubErr = "voice changer removed in 7.0 (stub)";

int rb_meanvc2_platform_supported(void) { return 0; }
int rb_meanvc2_is_ready(rb_meanvc2 *ctx) { (void)ctx; return 0; }
rb_meanvc2 *rb_meanvc2_create(const char *modelsDir, const char *voiceId) {
  (void)modelsDir; (void)voiceId; return NULL;
}
int rb_meanvc2_process(rb_meanvc2 *ctx, const float *in48, int frames,
                       float *out48, int outCap) {
  (void)ctx; (void)in48; (void)frames; (void)out48; (void)outCap; return 0;
}
int rb_meanvc2_pending(rb_meanvc2 *ctx) { (void)ctx; return 0; }
int rb_meanvc2_partial(rb_meanvc2 *ctx) { (void)ctx; return 0; }
int rb_meanvc2_flush(rb_meanvc2 *ctx) { (void)ctx; return 0; }
void rb_meanvc2_reset_ring(rb_meanvc2 *ctx) { (void)ctx; }
void rb_meanvc2_reset(rb_meanvc2 *ctx) { (void)ctx; }
void rb_meanvc2_destroy(rb_meanvc2 *ctx) { (void)ctx; }
void rb_meanvc2_set_gain(rb_meanvc2 *ctx, float gain) { (void)ctx; (void)gain; }
int rb_meanvc2_set_speaker(rb_meanvc2 *ctx, const char *modelsDir, const char *voiceId) {
  (void)ctx; (void)modelsDir; (void)voiceId; return 0;
}
void rb_meanvc2_stats(rb_meanvc2 *ctx, double *avgMs, double *maxMs, int *blocks) {
  (void)ctx; if (avgMs) *avgMs = 0; if (maxMs) *maxMs = 0; if (blocks) *blocks = 0;
}
void rb_meanvc2_reset_stats(rb_meanvc2 *ctx) { (void)ctx; }
void rb_meanvc2_sections(rb_meanvc2 *ctx, double *contentMs, int *contentN,
                         double *ditMs, int *ditN, double *vocMs, int *vocN,
                         int reset) {
  (void)ctx; (void)reset;
  if (contentMs) *contentMs = 0; if (contentN) *contentN = 0;
  if (ditMs) *ditMs = 0; if (ditN) *ditN = 0;
  if (vocMs) *vocMs = 0; if (vocN) *vocN = 0;
}
const char *rb_meanvc2_last_error(rb_meanvc2 *ctx) { (void)ctx; return kStubErr; }

/* ---- 局域网变声旁路：全部空实现 ---- */
int rb_sidecar_start(const char *ip, int port) { (void)ip; (void)port; return -1; }
void rb_sidecar_stop(void) {}
int rb_sidecar_active(void) { return 0; }
void rb_sidecar_push(const float *pcm, int frames) { (void)pcm; (void)frames; }
int rb_sidecar_pull(float *out, int frames) { (void)out; (void)frames; return 0; }
void rb_sidecar_stats(long *tx, long *rx, long *drop, int *bufMs) {
  if (tx) *tx = 0; if (rx) *rx = 0; if (drop) *drop = 0; if (bufMs) *bufMs = 0;
}
void rb_sidecar_set_pull(int on) { (void)on; }
