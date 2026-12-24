// Diablo2Native: the recompiled game as a native macOS app. The game runs on its own thread (recompiled code +
// Win32 layer); this file provides the window, the Metal renderer consuming the game's D3D7 command stream in-process
// (src/renderer), and input (mouse/keyboard -> Windows messages and key state, relative mouse like the original).
//   Diablo2Native --exe <Game.exe (the copy recompiled with)> --game <Diablo II folder> --data <folder for C: and saved files>
#import <AppKit/AppKit.h>
#import <GameController/GameController.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#ifndef DS_BUILD
#define DS_BUILD "dev"
#endif
#include <spawn.h>
#include <arpa/inet.h>
#include <pthread.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <fcntl.h>
#include <errno.h>
#include <unistd.h>
#include <sys/file.h>
#import "../../src/renderer/renderer.h"
#include "../../src/dsr/dsr_proto.h"
#include "../../src/dsr/dsr_shm.h"
#include "../runtime/win32/w32.h"

int  w32_prepare(const char *exe, const char *game_dir, const char *drive_c, const char *overlay);
uint32_t w32_run(char *msg, size_t cap);
void dsr_attach_consumer(DsrShmHeader *h);
void dsr_mode_size(uint32_t *w, uint32_t *h);
void w32_post(uint32_t tid, uint32_t hwnd, uint32_t msg, uint32_t wp, uint32_t lp);
void w32_set_cursor(int x, int y);
uint32_t w32_window_tid(uint32_t hwnd);
extern uint8_t w32_keys[256];
extern int w32_screen_w, w32_screen_h; extern double w32_screen_scale;
extern void (*w32_host_window_created)(uint32_t, int, int, int, int, uint32_t);
extern void (*w32_host_window_changed)(uint32_t, int, int, int, int, int);
extern char dsr_snapshot_path[1024];

static DsrShmHeader *H; static uint8_t *ring;
static CAMetalLayer *layer; static NSWindow *win; static uint32_t game_hwnd;
static volatile int game_running = 1;
static const char *script_tick(uint32_t fno);
static int test_mode;                  // DS_TEST=1: ordinary background window, never captures the mouse or takes focus
#include "frame_trace.h"
static DSFrameTrace frame_trace;       // DS_FRAME_TRACE=<file.csv>: every presented frame's timing, written when the game ends (the Linux port's format)
static const int lab_mode = 0;          // (the DS2 port's Test Lab window mode; not in this port)

// ---------------------------------------------------------------- rendering
void w32_crash_init(const char *data_dir, const char *build); void w32_crash_thread(const char *name);
void w32_crash_heartbeat(int which); const char *w32_crash_last_path(void);
const char *w32_crash_report(const char *kind, const char *reason, Ctx *c, uint32_t guest_pc);
static void *render_thread(void *arg)
{
    (void)arg; w32_crash_thread("renderer");
    @autoreleasepool {
        DSRRenderer *r = dsr_renderer_create(layer.device);
        dsr_renderer_set_readback(r, (uint8_t *)H + DSR_READBACK_OFFSET, DSR_READBACK_SIZE, &H->readback_done);
        uint32_t rpos = H->read_pos, frames = 0, spins = 0;
        __atomic_store_n(&H->host_ready, 1, __ATOMIC_RELEASE);
        for (;;) {
            uint32_t wpos = __atomic_load_n(&H->write_pos, __ATOMIC_ACQUIRE);
            if (rpos == wpos) { if (++spins < 2000) { __asm__ volatile("yield"); continue; } usleep(50); continue; }
            spins = 0;
            @autoreleasepool {
                while (rpos != wpos) {
                    uint32_t off = rpos % DSR_RING_SIZE;
                    if (DSR_RING_SIZE - off < 8) { rpos += DSR_RING_SIZE - off; continue; }
                    uint32_t op = *(uint32_t *)(ring + off), size = *(uint32_t *)(ring + off + 4);
                    if (op == DSR_WRAP) { rpos += 8 + size; continue; }
                    int present = dsr_renderer_exec(r, op, ring + off + 8, size);
                    rpos += 8 + size;
                    __atomic_store_n(&H->read_pos, rpos, __ATOMIC_RELEASE);
                    if (!present) continue;
                    uint32_t w, h; dsr_renderer_presented_size(r, &w, &h);
                    if (w && h) {
                        /* the drawable: the window's own pixels at the picture's aspect ratio, so the present shader does
                         * the scaling with the chosen filter (DSR_FILTER; DSR_FILTER=layer: the picture's size, scaled by
                         * Core Animation as before) */
                        static int layer_scaling = -1; if (layer_scaling < 0) layer_scaling = getenv("DSR_FILTER") && !strcmp(getenv("DSR_FILTER"), "layer");
                        CGSize b = layer.bounds.size; double sc = layer.contentsScale > 0 ? layer.contentsScale : 1;
                        double vw = b.width * sc, vh = b.height * sc, k = fmin(vw / w, vh / h);
                        uint32_t dw = w, dh = h;
                        if (!layer_scaling && vw >= 1 && vh >= 1 && k > 0) { dw = (uint32_t)lround(w * k); dh = (uint32_t)lround(h * k); }
                        if (dw > 8192) dw = 8192; if (dh > 8192) dh = 8192;
                        if (layer.drawableSize.width != dw || layer.drawableSize.height != dh) {
                            [CATransaction begin]; [CATransaction setDisableActions:YES]; layer.drawableSize = CGSizeMake(dw, dh); [CATransaction commit];
                        }
                    }
                    uint32_t fno = ++frames;
                    if (test_mode) {   // one line per second: frames presented, the mode, GPU time per frame and frame-time spikes
                        static double t0, last; double now = CACurrentMediaTime(); static uint32_t f0; static double worst; static int spikes;
                        if (!t0) t0 = now;
                        if (last) { double ft = now - last; if (ft > worst) worst = ft; if (ft > 0.025) spikes++; } last = now;
                        if (now - t0 >= 1.0) {
                            extern long dsr_stat[8]; extern double dsr_gpu_ms[100000]; extern int dsr_frame;
                            double gsum = 0, gmax = 0; int gn = 0;   // frames whose command buffers have completed (two behind)
                            for (int k = (int)f0 - 2; k < dsr_frame - 2; k++) if (k >= 0 && k < 100000) { gsum += dsr_gpu_ms[k]; if (dsr_gpu_ms[k] > gmax) gmax = dsr_gpu_ms[k]; gn++; }
                            fprintf(stderr, "Diablo2Native: frame %u (%ux%u) %.1f fps; draws %ld, dropped %ld/%ld/%ld/%ld; gpu %.2f ms (max %.2f); longest frame %.1f ms, %d over 25 ms\n",
                                    fno, w, h, (fno - f0) / (now - t0), dsr_stat[0], dsr_stat[1], dsr_stat[2], dsr_stat[3], dsr_stat[4],
                                    gn ? gsum / gn : 0, gmax, worst * 1000, spikes);
                            t0 = now; f0 = fno; worst = 0; spikes = 0; }
                    }
                    {   // DS_SHOT=<path>,<frame>: save that frame as a PNG (development)
                        static long shot_at = -2; static char shot_path[1024];
                        if (shot_at == -2) { const char *e = test_mode ? getenv("DS_SHOT") : 0; shot_at = -1;   /* test mode only: it writes anywhere */ if (e) { const char *cm = strrchr(e, ','); if (cm) { snprintf(shot_path, sizeof shot_path, "%.*s", (int)(cm - e), e); shot_at = atol(cm + 1); } } }
                        const char *sp = test_mode ? script_tick(fno) : 0;
                        if (sp) { snprintf(shot_path, sizeof shot_path, "%s", sp); shot_at = fno; }
                        {   /* DSR_FLASHLOG with DSR_FLASHDIR: a frame the renderer flagged (white, flash): the next one saved */
                            extern volatile int dsr_flash_frame; static int seen; const char *dir = getenv("DSR_FLASHDIR");
                            if (test_mode && dir && dsr_flash_frame != seen && shot_at < (long)fno) { seen = dsr_flash_frame;
                                snprintf(shot_path, sizeof shot_path, "%s/flash-%d.png", dir, seen); shot_at = fno; }
                        }
                        if ((long)fno == shot_at) {
                            id<MTLTexture> tex = dsr_renderer_presented(r); dsr_renderer_flush(r, 1);
                            /* Optional final display-pass capture, including gamma. Existing
                             * palette-exact tests keep the raw framebuffer by default. */
                            if (tex && getenv("DS_SHOT_PRESENTED")) {
                                MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:tex.width height:tex.height mipmapped:NO];
                                desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
                                id<MTLTexture> shown = [layer.device newTextureWithDescriptor:desc];
                                if (shown) { dsr_renderer_present_to(r, shown); dsr_renderer_flush(r, 1); tex = shown; }
                            }
                            if (tex && tex.pixelFormat == MTLPixelFormatBGRA8Unorm) {
                                NSUInteger tw = tex.width, th = tex.height;
                                id<MTLBuffer> buf = [layer.device newBufferWithLength:tw * th * 4 options:MTLResourceStorageModeShared];
                                id<MTLCommandQueue> q = [layer.device newCommandQueue]; id<MTLCommandBuffer> cbs = [q commandBuffer];
                                id<MTLBlitCommandEncoder> bl = [cbs blitCommandEncoder];
                                [bl copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(tw, th, 1)
                                           toBuffer:buf destinationOffset:0 destinationBytesPerRow:tw * 4 destinationBytesPerImage:tw * th * 4];
                                [bl endEncoding]; [cbs commit]; [cbs waitUntilCompleted];
                                uint8_t *px = malloc(tw * th * 4); memcpy(px, buf.contents, tw * th * 4);
                                CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
                                CGContextRef cg = CGBitmapContextCreate(px, tw, th, 8, tw * 4, cs, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
                                CGImageRef img = CGBitmapContextCreateImage(cg);
                                NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:img];
                                [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[NSString stringWithUTF8String:shot_path] atomically:YES];
                                CGImageRelease(img); CGContextRelease(cg); CGColorSpaceRelease(cs); free(px);
                                fprintf(stderr, "Diablo2Native: frame %u saved to %s\n", fno, shot_path);
                                {   /* the 8-bit picture's palette beside it (<shot>.pal: 256 lines of RRGGBB), for the tests */
                                    int dsr_frame_palette_get(uint32_t out[256]); uint32_t pal[256];
                                    if (dsr_frame_palette_get(pal)) {
                                        char pp[1100]; snprintf(pp, sizeof pp, "%s.pal", shot_path); FILE *pf = fopen(pp, "w");
                                        if (pf) { for (int k = 0; k < 256; k++) fprintf(pf, "%06x\n", pal[k]); fclose(pf); }
                                    }
                                }
                            } else if (tex) fprintf(stderr, "Diablo2Native: screenshot: unexpected pixel format %lu\n", (unsigned long)tex.pixelFormat);
                        }
                    }
                    uint64_t t_ready = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                    id<CAMetalDrawable> d = [layer nextDrawable];
                    id<MTLCommandBuffer> cb = d ? dsr_renderer_present_to(r, d.texture) : nil;
                    size_t ti = ds_trace_add(&frame_trace, t_ready, clock_gettime_nsec_np(CLOCK_UPTIME_RAW), 0, w, h);
                    if (cb) {
                        [cb presentDrawable:d]; w32_crash_heartbeat(3);
                        [cb addCompletedHandler:^(id<MTLCommandBuffer> c) { (void)c; __atomic_store_n(&H->frames_done, fno, __ATOMIC_RELEASE);
                            ds_trace_complete(&frame_trace, ti, clock_gettime_nsec_np(CLOCK_UPTIME_RAW)); }];
                        dsr_renderer_flush(r, 0);
                    } else { dsr_renderer_flush(r, 0); __atomic_store_n(&H->frames_done, fno, __ATOMIC_RELEASE); }
                }
            }
        }
    }
    return 0;
}

// ---------------------------------------------------------------- test scripting (DS_SCRIPT, test mode only)
// DS_SCRIPT="1900:click:400,150;2100:shot:/tmp/a.png;2200:key:13" : at a presented frame, act through the same message
// path as real input. Coordinates are in the game's current display mode.
typedef struct { uint32_t frame; double at; char kind[8]; int x, y; char path[512]; } Act;   // at > 0: seconds from start
static Act acts[256]; static int nacts;
static double vcur_x, vcur_y;          // virtual cursor in game (display mode) pixels
static void post(uint32_t msg, uint32_t wp, uint32_t lp);
static void rel_motion(double gx, double gy);   /* relative motion in game pixels, the real-input path */
static uint32_t pos_lp(void);
static void parse_script(void)
{
    const char *e = getenv("DS_SCRIPT"); if (!e) return;
    char *s = strdup(e), *save, *tok = strtok_r(s, ";", &save);
    while (tok && nacts < 256) {
        Act *a = &acts[nacts]; char kind[8] = "", rest[600] = "";
        int ok = tok[0] == '@' ? sscanf(tok + 1, "%lf:%7[a-z]:%599[^\n]", &a->at, kind, rest) : sscanf(tok, "%u:%7[a-z]:%599[^\n]", &a->frame, kind, rest);
        if (tok[0] == '@') a->frame = 0xffffffffu;
        if (ok >= 2) {
            snprintf(a->kind, sizeof a->kind, "%s", kind);
            if (!strcmp(kind, "shot") || !strcmp(kind, "type") || !strcmp(kind, "peek")) snprintf(a->path, sizeof a->path, "%s", rest); else sscanf(rest, "%d,%d", &a->x, &a->y);
            nacts++;
        }
        tok = strtok_r(0, ";", &save);
    }
    free(s);
}
/* The game moves its own cursor by the distance of the OS cursor from the window centre each frame (then re-centres
 * it), so a scripted click is mouse motion: pin to the top-left corner, then move by the target offset in steps. */
static int mot_dx, mot_dy, mot_home;
/* Diablo II reads the cursor's absolute position (GetCursorPos): a scripted move puts it at the target and sends
 * WM_MOUSEMOVE there for a few frames */
static void motion_tick(void)
{
    if (mot_home <= 0) return;
    mot_home--;
    vcur_x = mot_dx; vcur_y = mot_dy; w32_set_cursor(mot_dx, mot_dy);
    post(0x200, 0, ((uint32_t)mot_dy << 16) | ((uint32_t)mot_dx & 0xffff));
}
/* "type" action: each character as a keyDown/keyUp NSEvent sent to the window; {esc} {enter} {bs} for keys */
static void type_text(NSString *text);
/* DS_CMDFILE=<path> (test mode): lines appended to the file while the game runs ("click:400,290", "type:Name",
 * "key:13", "shot:/tmp/a.png", ...) are carried out from the next frame on: for tests driven from outside.
 * "lag:100,20" sets the DP8_LAG simulator; "peek:7a05fc,a8,13" prints game memory: the dword at the first (hex) address, then each further offset added to the
 * previous value and read again (a pointer chain) */
static void cmdfile_poll(uint32_t fno)
{
    static const char *path; static off_t pos; static int init;
    if (!init) { init = 1; path = getenv("DS_CMDFILE"); }
    if (!path || fno % 15) return;
    {   /* finished actions make room (a long test sends thousands): every kind is done within 100 frames of its start,
         * a held key after its own length */
        int n = 0;
        for (int k = 0; k < nacts; k++) {
            Act *a = &acts[k]; uint32_t len = !strcmp(a->kind, "hold") ? (uint32_t)a->y + 100 : 100;
            if (a->frame != 0xffffffffu && fno > a->frame + len) continue;
            if (n != k) acts[n] = *a;
            n++;
        }
        nacts = n;
    }
    FILE *f = fopen(path, "r"); if (!f) return;
    fseeko(f, pos, SEEK_SET); char line[700];
    while (nacts < 256 && fgets(line, sizeof line, f)) {
        size_t l = strlen(line); if (!l || line[l - 1] != '\n') break;       /* a line still being written */
        pos += (off_t)l; line[l - 1] = 0;
        Act *a = &acts[nacts]; char kind[8] = "", rest[600] = "";
        if (sscanf(line, "%7[a-z]:%599[^\n]", kind, rest) < 1 || !kind[0]) continue;
        memset(a, 0, sizeof *a); a->frame = fno + 1; snprintf(a->kind, sizeof a->kind, "%s", kind);
        if (!strcmp(kind, "shot") || !strcmp(kind, "type") || !strcmp(kind, "peek")) snprintf(a->path, sizeof a->path, "%s", rest); else sscanf(rest, "%d,%d", &a->x, &a->y);
        nacts++; fprintf(stderr, "Diablo2Native: command %s\n", line);
    }
    fclose(f);
}
/* DS_PEEKFILE=<path> (test mode): "7a05fc,a8,13" lines appended to the file are read like the "peek" command, on a
 * thread of their own: game memory can be looked at while the game shows no frames (a stall). "watch:<chain>" resolves
 * the chain to an address, then reports each change of the dword there with the lifted functions on the game thread's
 * stack; "<chain>=<hex>" writes the dword (experiments) */
static pthread_t game_pt;
/* "find:<text>" lists the guest addresses (readable memory below 0x80000000) holding that ASCII text, and the same
 * text as UTF-16; "find:#<hex dword>" a dword value; "dump:<chain>,<length>" prints the bytes at a chain's address
 * (development: locating game state) */
static void peek_find_dump(const char *line)
{
    extern uint8_t *G_MEM;
    if (!strncmp(line, "dump:", 5)) {
        char buf[256]; snprintf(buf, sizeof buf, "%s", line + 5); char *lc = strrchr(buf, ','); if (!lc) return; *lc = 0;
        uint32_t len = (uint32_t)strtoul(lc + 1, 0, 16); if (len > 0x1000) len = 0x1000;
        char *e = buf; uint32_t at = (uint32_t)strtoul(e, &e, 16), v;
        while (*e == ',' && at >= 0x10000u) { memcpy(&v, G_MEM + at, 4); at = v + (uint32_t)strtoul(e + 1, &e, 16); }
        if (at < 0x10000u) { fprintf(stderr, "Diablo2Native: dump %s: null\n", line + 5); return; }
        for (uint32_t o = 0; o < len; o += 16) {
            char hex[64] = "", asc[20] = ""; int hp = 0;
            for (uint32_t j = 0; j < 16 && o + j < len; j++) { uint8_t b = G_MEM[at + o + j]; hp += snprintf(hex + hp, sizeof hex - (size_t)hp, "%02x", b); asc[j] = b >= 32 && b < 127 ? (char)b : '.'; }
            fprintf(stderr, "Diablo2Native: dump %08x: %-32s %s\n", at + o, hex, asc);
        }
        return;
    }
    uint8_t pat[2][128]; size_t pl[2]; int npat;
    if (line[5] == '#') { uint32_t v = (uint32_t)strtoul(line + 6, 0, 16); memcpy(pat[0], &v, 4); pl[0] = 4; npat = 1; }
    else {
        size_t n = strlen(line + 5); if (n > 60) n = 60; memcpy(pat[0], line + 5, n); pl[0] = n;
        for (size_t k = 0; k < n; k++) { pat[1][2 * k] = (uint8_t)line[5 + k]; pat[1][2 * k + 1] = 0; } pl[1] = 2 * n; npat = 2;
    }
    int found = 0; mach_vm_address_t a = (mach_vm_address_t)(uintptr_t)G_MEM; const mach_vm_address_t end = a + 0x80000000ull;
    while (a < end && found < 64) {
        mach_vm_size_t sz = 0; vm_region_basic_info_data_64_t info; mach_msg_type_number_t cnt = VM_REGION_BASIC_INFO_COUNT_64; mach_port_t obj;
        if (mach_vm_region(mach_task_self(), &a, &sz, VM_REGION_BASIC_INFO_64, (vm_region_info_t)&info, &cnt, &obj)) break;
        if (a >= end) break;
        if (info.protection & VM_PROT_READ) {
            const uint8_t *p = (const uint8_t *)(uintptr_t)a; mach_vm_size_t n = sz; if (a + n > end) n = end - a;
            for (int k = 0; k < npat; k++)
                for (const uint8_t *q = p; found < 64 && (q = memmem(q, (size_t)(p + n - q), pat[k], pl[k])); q++, found++)
                    fprintf(stderr, "Diablo2Native: find %s: %08x%s\n", line + 5, (uint32_t)(q - G_MEM), k ? " (utf-16)" : "");
        }
        a += sz;
    }
    fprintf(stderr, "Diablo2Native: find %s: %d found\n", line + 5, found);
}
static void *peek_thread(void *arg)
{
    const char *path = arg; off_t pos = 0; char line[256]; extern uint8_t *G_MEM;
    uint32_t watch_at[8]; uint32_t watch_v[8]; int nwatch = 0;
    for (int tick = 0;; tick++) {
        for (int k = 0; k < nwatch; k++) {
            uint32_t v; memcpy(&v, G_MEM + watch_at[k], 4); if (v == watch_v[k]) continue;
            mach_port_t th = pthread_mach_thread_np(game_pt); arm_thread_state64_t st; mach_msg_type_number_t n = ARM_THREAD_STATE64_COUNT;
            uintptr_t pcs[64]; int npc = 0;   /* only raw reads while the game thread is stopped: it may hold a lock dladdr needs */
            thread_suspend(th);
            if (!thread_get_state(th, ARM_THREAD_STATE64, (thread_state_t)&st, &n)) {
                uintptr_t fp = (uintptr_t)arm_thread_state64_get_fp(st); pcs[npc++] = (uintptr_t)arm_thread_state64_get_pc(st);
                while (npc < 64 && fp && !(fp & 7)) { uintptr_t *f = (uintptr_t *)fp; if (!f[1]) break; pcs[npc++] = f[1]; fp = f[0]; }
            }
            thread_resume(th);
            fprintf(stderr, "Diablo2Native: watch %08x: 0x%08x -> 0x%08x in", watch_at[k], watch_v[k], v); const char *last = "";
            for (int d = 0; d < npc; d++) { Dl_info di = {0}; dladdr((void *)pcs[d], &di); const char *nm = di.dli_sname ? di.dli_sname : "?";
                if (!strncmp(nm, "f_", 2) && strcmp(nm, last)) { fprintf(stderr, " %s", nm + 2); last = nm; } }
            fprintf(stderr, "\n");
            watch_v[k] = v;
        }
        usleep(nwatch ? 100 : 250000); if (nwatch && tick % 2500) continue;
        FILE *f = fopen(path, "r"); if (!f) continue;
        fseeko(f, pos, SEEK_SET);
        while (fgets(line, sizeof line, f)) {
            size_t l = strlen(line); if (!l || line[l - 1] != '\n') break;
            pos += (off_t)l; line[l - 1] = 0;
            if (!strncmp(line, "find:", 5) || !strncmp(line, "dump:", 5)) { peek_find_dump(line); continue; }
            int w = !strncmp(line, "watch:", 6); char *e = line + (w ? 6 : 0); uint32_t at = (uint32_t)strtoul(e, &e, 16), v = 0;
            for (;;) { if (at < 0x10000u) { v = 0; break; } memcpy(&v, G_MEM + at, 4); if (*e != ',') break; at = v + (uint32_t)strtoul(e + 1, &e, 16); }
            if (*e == '=' && at >= 0x10000u) { uint32_t nv = (uint32_t)strtoul(e + 1, 0, 16); memcpy(G_MEM + at, &nv, 4);   /* "<chain>=<hex>": write */
                fprintf(stderr, "Diablo2Native: poke %08x = 0x%08x (was 0x%08x)\n", at, nv, v); continue; }
            if (w && at >= 0x10000u && nwatch < 8) { watch_at[nwatch] = at; watch_v[nwatch++] = v; fprintf(stderr, "Diablo2Native: watching %08x (now 0x%08x)\n", at, v); continue; }
            fprintf(stderr, "Diablo2Native: peek %s = 0x%08x (byte 0x%02x)\n", line, v, v & 0xff);
        }
        fclose(f);
    }
    return 0;
}
static const char *script_tick(uint32_t fno)       /* returns a screenshot path if one is due */
{
    const char *shot = 0;
    cmdfile_poll(fno);
    static double t0; double now = CACurrentMediaTime(); if (!t0) t0 = now;
    for (int k = 0; k < nacts; k++) if (acts[k].at > 0 && acts[k].frame == 0xffffffffu && now - t0 >= acts[k].at) acts[k].frame = fno;   /* timed steps start now */
    motion_tick();
    for (int k = 0; k < nacts; k++) {
        Act *a = &acts[k];
        if (!strcmp(a->kind, "click") || !strcmp(a->kind, "rclick")) {
            int r = a->kind[0] == 'r';
            if (fno == a->frame) { mot_home = 8; mot_dx = a->x; mot_dy = a->y; }
            if (fno == a->frame + 20) post(r ? 0x204 : 0x201, r ? 2 : 1, pos_lp());
            if (fno == a->frame + 24) post(r ? 0x205 : 0x202, 0, pos_lp());
        } else if (!strcmp(a->kind, "dclick")) {         /* a double click, as Windows sends it: down, up, double-click, up */
            if (fno == a->frame) { mot_home = 8; mot_dx = a->x; mot_dy = a->y; }
            if (fno == a->frame + 20) post(0x201, 1, pos_lp());
            if (fno == a->frame + 22) post(0x202, 0, pos_lp());
            if (fno == a->frame + 24) post(0x203, 1, pos_lp());
            if (fno == a->frame + 26) post(0x202, 0, pos_lp());
        } else if (!strcmp(a->kind, "press")) {           /* press:x,y: the left button pressed and held (until a later click) */
            if (fno == a->frame) { mot_home = 8; mot_dx = a->x; mot_dy = a->y; }
            if (fno == a->frame + 20) post(0x201, 1, pos_lp());
        } else if (!strcmp(a->kind, "move") && fno == a->frame) { mot_home = 8; mot_dx = a->x; mot_dy = a->y; }
        else if (!strcmp(a->kind, "rel") && fno >= a->frame && fno < a->frame + 60) rel_motion(a->x / 60.0, a->y / 60.0);   /* x,y over 60 frames, like a trackpad swipe */
        else if (!strcmp(a->kind, "key")) {
            if (fno == a->frame) { w32_keys[a->x & 0xff] = 0x80; post(0x100, (uint32_t)a->x, 1); }
            if (fno == a->frame + 3) { w32_keys[a->x & 0xff] = 0; post(0x101, (uint32_t)a->x, 0xc0000001u); }
        } else if (!strcmp(a->kind, "hold")) {            /* hold:vk,frames: a key held down (the modifier of a chord) */
            if (fno == a->frame) { w32_keys[a->x & 0xff] = 0x80; post(0x100, (uint32_t)a->x, 1); }
            if (fno == a->frame + (uint32_t)a->y) { w32_keys[a->x & 0xff] = 0; post(0x101, (uint32_t)a->x, 0xc0000001u); }
        } else if (!strcmp(a->kind, "shot") && fno == a->frame) shot = a->path;
        else if (!strcmp(a->kind, "peek") && fno == a->frame) {
            extern uint8_t *G_MEM; char *e = a->path; uint32_t at = (uint32_t)strtoul(e, &e, 16), v = 0;
            for (;;) { if (at < 0x10000u) { v = 0; break; } memcpy(&v, G_MEM + at, 4); if (*e != ',') break; at = v + (uint32_t)strtoul(e + 1, &e, 16); }
            fprintf(stderr, "Diablo2Native: peek %s = 0x%08x (byte 0x%02x)\n", a->path, v, v & 0xff);
        }
        else if (!strcmp(a->kind, "wheel") && fno >= a->frame && fno < a->frame + (uint32_t)abs(a->x)) {   /* x notches, as the wheel's (zoom first) */
            int d2zoom_wheel(double notches);
            if (!d2zoom_wheel(a->x > 0 ? 1 : -1)) post(0x20a, ((uint32_t)(int16_t)(a->x > 0 ? 120 : -120) << 16), pos_lp());
        }
        else if (!strcmp(a->kind, "type") && fno == a->frame) {   /* real NSEvents through the window (keyboard path) */
            NSString *text = @(a->path);
            dispatch_async(dispatch_get_main_queue(), ^{ type_text(text); });
        }
    }
    return shot;
}

// ---------------------------------------------------------------- input
typedef struct { uint8_t vk, scan, ext; } Key;
static Key keymap[128];
static void init_keymap(void)
{
    static const uint8_t t[][4] = {   // macOS keycode, VK, scan, extended
        {0x00,'A',0x1e,0},{0x01,'S',0x1f,0},{0x02,'D',0x20,0},{0x03,'F',0x21,0},{0x04,'H',0x23,0},{0x05,'G',0x22,0},{0x06,'Z',0x2c,0},
        {0x07,'X',0x2d,0},{0x08,'C',0x2e,0},{0x09,'V',0x2f,0},{0x0b,'B',0x30,0},{0x0c,'Q',0x10,0},{0x0d,'W',0x11,0},{0x0e,'E',0x12,0},
        {0x0f,'R',0x13,0},{0x10,'Y',0x15,0},{0x11,'T',0x14,0},{0x12,'1',0x02,0},{0x13,'2',0x03,0},{0x14,'3',0x04,0},{0x15,'4',0x05,0},
        {0x16,'6',0x07,0},{0x17,'5',0x06,0},{0x18,0xbb,0x0d,0},{0x19,'9',0x0a,0},{0x1a,'7',0x08,0},{0x1b,0xbd,0x0c,0},{0x1c,'8',0x09,0},
        {0x1d,'0',0x0b,0},{0x1e,0xdd,0x1b,0},{0x1f,'O',0x18,0},{0x20,'U',0x16,0},{0x21,0xdb,0x1a,0},{0x22,'I',0x17,0},{0x23,'P',0x19,0},
        {0x24,0x0d,0x1c,0},{0x25,'L',0x26,0},{0x26,'J',0x24,0},{0x27,0xde,0x28,0},{0x28,'K',0x25,0},{0x29,0xba,0x27,0},{0x2a,0xdc,0x2b,0},
        {0x2b,0xbc,0x33,0},{0x2c,0xbf,0x35,0},{0x2d,'N',0x31,0},{0x2e,'M',0x32,0},{0x2f,0xbe,0x34,0},{0x30,0x09,0x0f,0},{0x31,0x20,0x39,0},
        {0x32,0xc0,0x29,0},{0x33,0x08,0x0e,0},{0x35,0x1b,0x01,0},{0x38,0x10,0x2a,0},{0x39,0x14,0x3a,0},{0x3a,0x12,0x38,0},{0x3b,0x11,0x1d,0},
        {0x3c,0x10,0x36,0},{0x3d,0x12,0x38,1},{0x3e,0x11,0x1d,1},{0x7a,0x70,0x3b,0},{0x78,0x71,0x3c,0},{0x63,0x72,0x3d,0},{0x76,0x73,0x3e,0},
        {0x60,0x74,0x3f,0},{0x61,0x75,0x40,0},{0x62,0x76,0x41,0},{0x64,0x77,0x42,0},{0x65,0x78,0x43,0},{0x6d,0x79,0x44,0},{0x67,0x7a,0x57,0},
        {0x6f,0x7b,0x58,0},{0x73,0x24,0x47,1},{0x74,0x21,0x49,1},{0x75,0x2e,0x53,1},{0x77,0x23,0x4f,1},{0x79,0x22,0x51,1},{0x7b,0x25,0x4b,1},
        {0x7c,0x27,0x4d,1},{0x7d,0x28,0x50,1},{0x7e,0x26,0x48,1},{0x52,0x60,0x52,0},{0x53,0x61,0x4f,0},{0x54,0x62,0x50,0},{0x55,0x63,0x51,0},
        {0x56,0x64,0x4b,0},{0x57,0x65,0x4c,0},{0x58,0x66,0x4d,0},{0x59,0x67,0x47,0},{0x5b,0x68,0x48,0},{0x5c,0x69,0x49,0},{0x41,0x6e,0x53,0},
        {0x43,0x6a,0x37,0},{0x45,0x6b,0x4e,0},{0x4e,0x6d,0x4a,0},{0x4b,0x6f,0x35,1},{0x4c,0x0d,0x1c,1}};
    for (size_t k = 0; k < sizeof t / sizeof *t; k++) { keymap[t[k][0]].vk = t[k][1]; keymap[t[k][0]].scan = t[k][2]; keymap[t[k][0]].ext = t[k][3]; }
}
static uint32_t buttons;               // MK_ flags
static void post(uint32_t msg, uint32_t wp, uint32_t lp) { if (game_hwnd) w32_post(w32_window_tid(game_hwnd), game_hwnd, msg, wp, lp); }
static uint32_t mk(void)
{
    NSEventModifierFlags f = NSEvent.modifierFlags;
    return buttons | ((f & NSEventModifierFlagShift) ? 4 : 0) | ((f & NSEventModifierFlagControl) ? 8 : 0);
}
void w32_move_cursor(int dx, int dy, int w, int h, int *ox, int *oy); void w32_get_cursor(int *x, int *y);
static uint32_t pos_lp(void) { int x, y; w32_get_cursor(&x, &y); return ((uint32_t)y << 16) | ((uint32_t)x & 0xffff); }
static void key_event(uint16_t code, int down, int repeat)
{
    if (code >= 128 || !keymap[code].vk) return;
    Key k = keymap[code]; int alt = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
    uint32_t prev = (w32_keys[k.vk] & 0x80) ? 1 : 0;
    w32_keys[k.vk] = down ? (uint8_t)(0x80 | ((w32_keys[k.vk] & 1) ^ (repeat ? 0 : 1))) : (uint8_t)(w32_keys[k.vk] & 1);
    if (k.vk == 0x10) w32_keys[code == 0x3c ? 0xa1 : 0xa0] = w32_keys[0x10];
    if (k.vk == 0x11) w32_keys[k.ext ? 0xa3 : 0xa2] = w32_keys[0x11];
    if (k.vk == 0x12) w32_keys[k.ext ? 0xa5 : 0xa4] = w32_keys[0x12];
    uint32_t lp = 1u | ((uint32_t)k.scan << 16) | ((uint32_t)k.ext << 24) | (prev << 30) | (down ? 0 : 0x80000000u);
    int sys = alt || k.vk == 0x12;
    post(down ? (sys ? 0x104u : 0x100u) : (sys ? 0x105u : 0x101u), k.vk, lp);
}

/* A borderless window cannot become the key window by default, so it would get no keyboard events (only the mouse,
 * which goes to the window under the pointer). */
static void capture(int on);
/* The full-screen window's frame. AppKit asks a full-screen window for it through these four (private) methods, and
 * the same answer from all of them keeps it across hiding and showing the app too: the area below the notch (AppKit
 * would move the window below it without making it shorter, its bottom off the screen). The launcher's Notch row
 * around (DS_NOTCH=around), the whole display with the camera housing over the picture's top centre, is borderless(). */
static int notch_around(void) { static int v = -1; if (v < 0) v = getenv("DS_NOTCH") && !strcmp(getenv("DS_NOTCH"), "around"); return v; }
/* macOS full screen keeps a window below the camera housing whatever it asks for, so around the notch the game is a
 * screen-sized borderless window instead (the Dock and menu bar hidden while it is in front) */
static int borderless(void) { return getenv("DS_BORDERLESS") || notch_around(); }
@interface GameWindow : NSWindow @end
@implementation GameWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
- (NSRect)constrainFrameRect:(NSRect)r toScreen:(NSScreen *)sc { return borderless() ? r : [super constrainFrameRect:r toScreen:sc]; }   /* over the menu bar and notch */
/* Keys are the game's view's even when the window itself has become the first responder (after the switch to full
 * screen): there AppKit would take Esc to leave full screen (cancelOperation:), dropping the game to a desktop
 * window, before the game sees it (skip a movie, its menus) */
- (BOOL)performKeyEquivalent:(NSEvent *)e
{
    if (e.type == NSEventTypeKeyDown && e.keyCode == 0x35 && !(e.modifierFlags & NSEventModifierFlagCommand)) { [self.contentView keyDown:e]; return YES; }
    return [super performKeyEquivalent:e];
}
- (void)keyDown:(NSEvent *)e { if (e.modifierFlags & NSEventModifierFlagCommand) [super keyDown:e]; else [self.contentView keyDown:e]; }
- (void)keyUp:(NSEvent *)e { [self.contentView keyUp:e]; }
- (void)flagsChanged:(NSEvent *)e { [self.contentView flagsChanged:e]; }
- (void)cancelOperation:(id)sender { (void)sender; }
- (NSRect)gameFrame
{
    NSRect f = (self.screen ?: NSScreen.mainScreen).frame;
    if (@available(macOS 12.0, *)) if (!notch_around()) f.size.height -= (self.screen ?: NSScreen.mainScreen).safeAreaInsets.top;
    return f;
}
- (NSRect)_frameForFullScreenMode { return self.gameFrame; }
- (NSRect)_tileFrameForFullScreen { return self.gameFrame; }
- (NSRect)_fullScreenTileFrame { return self.gameFrame; }
- (NSRect)_visibleTileFrameForFullScreen { return self.gameFrame; }
@end
@interface GameView : NSView @end
@implementation GameView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)wantsUpdateLayer { return YES; }
- (CALayer *)makeBackingLayer { return layer; }
- (void)moved:(NSEvent *)e
{
    /* Relative motion, applied to the game's cursor: the game reads it every frame, moves its own pointer by the
     * distance from the window centre and re-centres it (SetCursorPos). One scale for both axes: the picture is
     * shown aspect-correct (the 800x600 menus with bars at the sides). */
    uint32_t mw, mh; dsr_mode_size(&mw, &mh);
    double s = fmax(mw / self.bounds.size.width, mh / self.bounds.size.height);
    rel_motion(e.deltaX * s, e.deltaY * s);
}
- (void)mouseMoved:(NSEvent *)e { [self moved:e]; }
@end
static void rel_motion(double gx, double gy)
{
    static double fx, fy; fx += gx; fy += gy;
    int dx = (int)fx, dy = (int)fy; fx -= dx; fy -= dy;
    if (!dx && !dy) return;
    uint32_t mw, mh; dsr_mode_size(&mw, &mh);
    int x, y; w32_move_cursor(dx, dy, (int)mw, (int)mh, &x, &y); vcur_x = x; vcur_y = y;
    post(0x200, mk(), pos_lp());
}
@implementation GameView (Drag)
- (void)mouseDragged:(NSEvent *)e { [self moved:e]; }
- (void)rightMouseDragged:(NSEvent *)e { [self moved:e]; }
- (void)otherMouseDragged:(NSEvent *)e { [self moved:e]; }
- (void)mouseDown:(NSEvent *)e { if (lab_mode) capture(1);                           /* lab: a click in the game takes the mouse */
                               buttons |= 1; w32_keys[1] = 0x80; post(e.clickCount == 2 ? 0x203 : 0x201, mk(), pos_lp()); }
- (void)mouseUp:(NSEvent *)e { buttons &= ~1u; w32_keys[1] = 0; post(0x202, mk(), pos_lp()); }
- (void)rightMouseDown:(NSEvent *)e { buttons |= 2; w32_keys[2] = 0x80; post(e.clickCount == 2 ? 0x206 : 0x204, mk(), pos_lp()); }
- (void)rightMouseUp:(NSEvent *)e { buttons &= ~2u; w32_keys[2] = 0; post(0x205, mk(), pos_lp()); }
- (void)otherMouseDown:(NSEvent *)e { buttons |= 0x10; w32_keys[4] = 0x80; post(0x207, mk(), pos_lp()); }
- (void)otherMouseUp:(NSEvent *)e { buttons &= ~0x10u; w32_keys[4] = 0; post(0x208, mk(), pos_lp()); }
/* a trackpad's pinch zooms too: spreading the fingers comes closer (like a notch up), pinching sees more; a whole pinch
 * (magnification about 1) is ten notches */
- (void)magnifyWithEvent:(NSEvent *)e { int d2zoom_wheel(double notches); d2zoom_wheel(e.magnification * 10); }
- (void)scrollWheel:(NSEvent *)e
{
    int d2zoom_wheel(double notches);                                 /* zoom (runtime/win32/d2zoom.c), when the launch window turned it on */
    if (d2zoom_wheel(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 10.0 : e.scrollingDeltaY)) return;
    static double acc; acc += e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 10.0 : e.scrollingDeltaY;
    while (acc >= 1 || acc <= -1) { int d = acc > 0 ? 1 : -1; acc -= d; post(0x20a, ((uint32_t)(int16_t)(120 * d) << 16) | mk(), pos_lp()); }
}
- (void)keyDown:(NSEvent *)e
{
    if (e.modifierFlags & NSEventModifierFlagCommand) { [super keyDown:e]; return; }
    if (lab_mode && e.keyCode == 0x6f) { capture(0); return; }       /* F12: the mouse back, for the Test Lab's window */
    key_event(e.keyCode, 1, e.ARepeat);
    NSString *s = e.characters;
    for (NSUInteger k = 0; k < s.length; k++) {
        unichar ch = [s characterAtIndex:k]; uint8_t b; uint16_t w = ch;
        if (ch >= 0xf700) continue;                                   // function keys
        if (w32_wide_to_mb(1252, &w, 1, &b, 1) == 1) post(0x102, b, 1);
    }
}
- (void)keyUp:(NSEvent *)e { key_event(e.keyCode, 0, 0); }
- (void)flagsChanged:(NSEvent *)e
{
    static const struct { uint16_t code; NSEventModifierFlags flag; } mods[] = {
        {0x38, NSEventModifierFlagShift}, {0x3c, NSEventModifierFlagShift}, {0x3b, NSEventModifierFlagControl}, {0x3e, NSEventModifierFlagControl},
        {0x3a, NSEventModifierFlagOption}, {0x3d, NSEventModifierFlagOption}, {0x39, NSEventModifierFlagCapsLock}};
    for (size_t k = 0; k < sizeof mods / sizeof *mods; k++) if (mods[k].code == e.keyCode)
        key_event(e.keyCode, (e.modifierFlags & mods[k].flag) != 0, 0);
}
@end

// ---------------------------------------------------------------- window + capture
static void capture(int on)
{
    static int captured;
    if (test_mode) return;
    if (on == captured) return;
    captured = on;
    if (on) { [NSCursor hide]; CGAssociateMouseAndMouseCursorPosition(false); }
    else { CGAssociateMouseAndMouseCursorPosition(true); [NSCursor unhide]; }
}
/* The game runs in macOS full screen (a Space of its own), which is what turns on Game Mode (the CPU and GPU kept for
 * the game, Bluetooth latency halved) for an app that declares itself a game (install.sh: Info.plist). On a Mac with a
 * notch a full-screen window sits below the camera housing, so the screen size given to the game leaves that band out. */
static void enter_fullscreen(void) { if (win && !(win.styleMask & NSWindowStyleMaskFullScreen)) [win toggleFullScreen:nil]; }
static void leave_fullscreen(void) { if (win && (win.styleMask & NSWindowStyleMaskFullScreen)) [win toggleFullScreen:nil]; }
/* The game's window is presented once the app's activation has finished (activation is asynchronous: full screen or
 * the screen-sized window before it can land on another Space, out of sight), and only then does the launch window,
 * kept up until now so the app keeps its activation and its Space, go (ds_launcher_game_shown, the launcher). */
static int awaiting_game_activation;
static void check_shown(void);
static void finish_game_presentation(void)
{
    if (!awaiting_game_activation || !win || !NSApp.active) return;
    awaiting_game_activation = 0;
    [win makeKeyAndOrderFront:nil]; capture(1);
    if (borderless()) {   /* a screen-sized window, the Dock and menu bar hidden: around the notch, or DS_BORDERLESS */
        [NSApp setPresentationOptions:NSApplicationPresentationHideDock | NSApplicationPresentationHideMenuBar];
        [win setFrame:(win.screen ?: NSScreen.mainScreen).frame display:YES];
    }
    else enter_fullscreen();
    check_shown();
    void ds_launcher_game_shown(void); ds_launcher_game_shown();
}
static void window_created(uint32_t hwnd, int x, int y, int w, int h, uint32_t style)
{
    (void)x; (void)y; (void)w; (void)h; (void)style;
    if (game_hwnd) return;                                            // the game has one top-level window
    game_hwnd = hwnd;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSRect f = NSScreen.mainScreen.frame;
        NSWindowStyleMask sm = NSWindowStyleMaskBorderless;
        if (test_mode) { f = NSMakeRect(80, 80, 960, 620); sm = NSWindowStyleMaskTitled | NSWindowStyleMaskMiniaturizable; }
        else if (lab_mode) {                                          /* the left of the screen; the Test Lab's window takes the right */
            NSRect v = NSScreen.mainScreen.visibleFrame; CGFloat w = floor(v.size.width - 560), h = floor(fmin(v.size.height - 40, w * 0.625));
            f = NSMakeRect(v.origin.x + 10, NSMaxY(v) - h - 30, w - 20, h);
            sm = NSWindowStyleMaskTitled | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
        }
        win = [[GameWindow alloc] initWithContentRect:f styleMask:sm backing:NSBackingStoreBuffered defer:NO];
        win.releasedWhenClosed = NO;   /* ARC owns it (AppKit's default releases a closed window once more) */
        f.origin = NSZeroPoint;
        win.title = @"Diablo II"; win.backgroundColor = NSColor.blackColor; win.acceptsMouseMovedEvents = YES;
        GameView *v = [[GameView alloc] initWithFrame:f]; v.wantsLayer = YES;
        win.contentView = v; [win makeFirstResponder:v];
        win.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
        if (!test_mode && !lab_mode) win.collectionBehavior |= NSWindowCollectionBehaviorMoveToActiveSpace;
        [win setLevel:NSNormalWindowLevel];
    });
}
static int winlog(void) { static int v = -1; if (v < 0) v = getenv("DS_WINLOG") != NULL; return v; }
/* DS_WINLOG: whether the game's window is really on screen (occlusion: what the window server composites) */
static void check_shown(void)
{
    if (!winlog()) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (win) fprintf(stderr, "win: check: occlusion visible=%d fullscreen=%d first responder %s\n", (win.occlusionState & NSWindowOcclusionStateVisible) != 0,
                         (int)!!(win.styleMask & NSWindowStyleMaskFullScreen), NSStringFromClass([win.firstResponder class]).UTF8String);
    });
}
static void window_changed(uint32_t hwnd, int x, int y, int w, int h, int visible)
{
    (void)x; (void)y; (void)w; (void)h;
    if (hwnd != game_hwnd) return;
    if (winlog()) fprintf(stderr, "win: game shows=%d (%d,%d %dx%d)\n", visible, x, y, w, h);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (winlog()) fprintf(stderr, "win: main: shows=%d visible=%d fullscreen=%d key=%d active=%d onActiveSpace=%d\n", visible, win.visible,
                              (int)!!(win.styleMask & NSWindowStyleMaskFullScreen), win.keyWindow, NSApp.active, win.onActiveSpace);
        if (!win) return;
        if (visible && !win.visible) {
            if (test_mode) [win orderBack:nil];
            else if (lab_mode) { [win makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; void ds_launcher_game_shown(void); ds_launcher_game_shown(); }
            else {
                awaiting_game_activation = 1;
                [win makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
                dispatch_async(dispatch_get_main_queue(), ^{ finish_game_presentation(); });   /* (already active: no notification comes) */
            }
        }
        else if (!visible) { awaiting_game_activation = 0; if (win.visible) { leave_fullscreen(); [win orderOut:nil]; capture(0); } }
    });
}


static void type_text(NSString *text)
{
    static const struct { unichar ch; uint16_t code; } letters[] = {{'a',0},{'s',1},{'d',2},{'f',3},{'h',4},{'g',5},{'z',6},{'x',7},{'c',8},{'v',9},
        {'b',11},{'q',12},{'w',13},{'e',14},{'r',15},{'y',16},{'t',17},{'1',18},{'2',19},{'3',20},{'4',21},{'6',22},{'5',23},{'9',25},{'7',26},
        {'8',28},{'0',29},{'o',31},{'u',32},{'i',34},{'p',35},{'l',37},{'j',38},{'k',40},{'n',45},{'m',46},{' ',49},
        {'.',47},{',',43},{'-',27},{'=',24},{'/',44},{';',41},{'\'',39}};
    void (^send)(NSString *, uint16_t) = ^(NSString *chars, uint16_t code) {
        for (int up = 0; up < 2; up++) {
            NSEvent *ev = [NSEvent keyEventWithType:up ? NSEventTypeKeyUp : NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                                       windowNumber:win.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:code];
            [win sendEvent:ev];
        }
    };
    for (NSUInteger k = 0; k < text.length; k++) {
        if ([[text substringFromIndex:k] hasPrefix:@"{esc}"]) { send(@"\x1b", 0x35); k += 4; continue; }
        if ([[text substringFromIndex:k] hasPrefix:@"{enter}"]) { send(@"\r", 0x24); k += 6; continue; }
        if ([[text substringFromIndex:k] hasPrefix:@"{bs}"]) { send(@"\x7f", 0x33); k += 3; continue; }
        unichar ch = [text characterAtIndex:k], lo = (unichar)tolower(ch); uint16_t code = 0xffff;
        for (size_t j = 0; j < sizeof letters / sizeof *letters; j++) if (letters[j].ch == lo) code = letters[j].code;
        if (code != 0xffff) send([NSString stringWithCharacters:&ch length:1], code);
    }
}

// ---------------------------------------------------------------- the game list (Battle.net's stand-in, runtime/win32/d2net.c)
/* When the game's Join Game box opens, a list of the games found (on the DHT game list, the local network and this Mac)
 * comes up over it. Join types the chosen game's address into the box and confirms it, as a player would; Enter an
 * Address leaves the box to the player. D2_GAMELIST_AUTO=1 (test mode) joins the first game listed by itself. */
@interface GameListPanel : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property NSPanel *panel; @property NSTableView *table; @property NSTextField *status; @property NSButton *join;
@property NSArray<NSValue *> *rows; @property NSTimer *timer;
@end
static GameListPanel *game_list;
static NSString *gl_where(const D2NetGame *g)
{
    uint32_t ip = ntohl(g->ip); char a[32]; struct in_addr ia = {g->ip}; inet_ntop(AF_INET, &ia, a, sizeof a);
    if ((ip >> 24) == 127 && getenv("D2_RELAY") && *getenv("D2_RELAY")) return @"Online server (relay)";   /* the room (relay.c) */
    return (ip >> 24) == 127 ? @"This Mac" : g->local ? [NSString stringWithFormat:@"Local network (%s)", a] : [NSString stringWithFormat:@"Internet (%s)", a];
}
@implementation GameListPanel
- (NSInteger)numberOfRowsInTableView:(NSTableView *)t { (void)t; return (NSInteger)self.rows.count; }
- (id)tableView:(NSTableView *)t objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)r
{
    (void)t; D2NetGame g; [self.rows[(NSUInteger)r] getValue:&g];
    static NSString *const cls[] = {@"Amazon", @"Sorceress", @"Necromancer", @"Paladin", @"Barbarian", @"Druid", @"Assassin"};
    static NSString *const diff[] = {@"Normal", @"Nightmare", @"Hell"};
    NSString *k = col.identifier;
    if ([k isEqualToString:@"name"]) return g.name[0] ? @(g.name) : @"Diablo II game";
    if ([k isEqualToString:@"hero"]) return g.level ? [NSString stringWithFormat:@"%@, level %d", cls[g.cls % 7], g.level] : @"";
    if ([k isEqualToString:@"diff"]) return g.level ? diff[g.difficulty % 3] : @"";
    if ([k isEqualToString:@"players"]) return [NSString stringWithFormat:@"%d / %d", g.players ? g.players : 1, g.max ? g.max : 8];
    return gl_where(&g);
}
- (void)tableViewSelectionDidChange:(NSNotification *)n { (void)n; self.join.enabled = self.table.selectedRow >= 0; }
- (void)refresh
{
    D2NetGame g[64]; int n = d2net_games(g, 64); NSMutableArray *a = [NSMutableArray array];
    for (int k = 0; k < n; k++) [a addObject:[NSValue valueWithBytes:&g[k] objCType:@encode(D2NetGame)]];
    uint32_t sel = 0; if (self.table.selectedRow >= 0 && self.table.selectedRow < (NSInteger)self.rows.count) { D2NetGame s; [self.rows[(NSUInteger)self.table.selectedRow] getValue:&s]; sel = s.ip; }
    self.rows = a; [self.table reloadData];
    for (NSUInteger k = 0; k < a.count; k++) { D2NetGame s; [a[k] getValue:&s]; if (s.ip == sel) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:k] byExtendingSelection:NO]; }
    if (self.table.selectedRow < 0 && a.count) [self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
    self.join.enabled = self.table.selectedRow >= 0;
    const char *grp = getenv("D2_P2P_GROUP");
    self.status.stringValue = n ? [NSString stringWithFormat:@"%d game%@ found%@", n, n == 1 ? @"" : @"s", grp && *grp ? @" in your group" : @""]
                                : [NSString stringWithFormat:@"Looking for games%@… a hosted game shows up here within a few seconds.", grp && *grp ? @" in your group" : @""];
    if (n && test_mode && getenv("D2_GAMELIST_AUTO")) [self joinClicked:nil];
}
- (void)closeKeepingBox
{
    [self.timer invalidate]; self.timer = nil; [self.panel orderOut:nil]; d2net_search(0);
    [win makeKeyAndOrderFront:nil]; if (!lab_mode) capture(1);
}
- (void)joinClicked:(id)sender
{
    (void)sender; NSInteger r = self.table.selectedRow; if (r < 0 || r >= (NSInteger)self.rows.count) return;
    D2NetGame g; [self.rows[(NSUInteger)r] getValue:&g]; struct in_addr ia = {g.ip}; char a[32]; inet_ntop(AF_INET, &ia, a, sizeof a);
    fprintf(stderr, "d2net: joining %s (%s)\n", a, g.name);
    [self closeKeepingBox];
    /* the box's own text: cleared, then the address and Enter, as typed */
    NSString *keys = [@"{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}{bs}" stringByAppendingFormat:@"%s{enter}", a];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ type_text(keys); });
}
- (void)addressClicked:(id)sender { (void)sender; [self closeKeepingBox]; }
- (void)show
{
    if (!self.panel) {
        NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 640, 380) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow
                                                 backing:NSBackingStoreBuffered defer:NO];
        p.title = @"Diablo II — Join a Game"; p.releasedWhenClosed = NO; p.level = NSStatusWindowLevel; p.hidesOnDeactivate = NO;
        p.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorCanJoinAllSpaces;
        p.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        NSView *cv = p.contentView;
        NSTextField *head = [NSTextField labelWithString:@"Games hosted by other players (no Battle.net needed)"]; head.font = [NSFont boldSystemFontOfSize:13];
        head.frame = NSMakeRect(16, 346, 600, 20); [cv addSubview:head];
        NSScrollView *sc = [[NSScrollView alloc] initWithFrame:NSMakeRect(16, 72, 608, 266)]; sc.hasVerticalScroller = YES; sc.borderType = NSBezelBorder;
        NSTableView *t = [[NSTableView alloc] initWithFrame:sc.bounds]; t.usesAlternatingRowBackgroundColors = YES; t.allowsEmptySelection = YES;
        struct { NSString *id, *title; CGFloat w; } cols[] = {{@"name", @"Host", 130}, {@"hero", @"Character", 150}, {@"diff", @"Difficulty", 80}, {@"players", @"Players", 60}, {@"where", @"Where", 170}};
        for (size_t k = 0; k < 5; k++) { NSTableColumn *c = [[NSTableColumn alloc] initWithIdentifier:cols[k].id]; c.title = cols[k].title; c.width = cols[k].w; [t addTableColumn:c]; }
        t.dataSource = self; t.delegate = self; t.target = self; t.doubleAction = @selector(joinClicked:);
        sc.documentView = t; [cv addSubview:sc];
        NSTextField *st = [NSTextField labelWithString:@""]; st.frame = NSMakeRect(16, 44, 608, 18); st.textColor = NSColor.secondaryLabelColor; [cv addSubview:st];
        NSButton *j = [NSButton buttonWithTitle:@"Join" target:self action:@selector(joinClicked:)]; j.keyEquivalent = @"\r"; j.frame = NSMakeRect(524, 8, 100, 32); [cv addSubview:j];
        NSButton *ad = [NSButton buttonWithTitle:@"Enter an Address" target:self action:@selector(addressClicked:)]; ad.keyEquivalent = @"\x1b"; ad.frame = NSMakeRect(370, 8, 150, 32); [cv addSubview:ad];
        self.panel = p; self.table = t; self.status = st; self.join = j;
    }
    d2net_search(1); self.rows = @[]; [self.table reloadData];
    capture(0);
    [self.panel center]; [NSApp activateIgnoringOtherApps:YES]; [self.panel makeKeyAndOrderFront:nil];
    [self refresh];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
}
@end
/* the runtime's word that the Join Game box opened (1) or closed (0) (d2net.c, from the game's hook) */
static void game_list_open(int open)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!game_list) game_list = [GameListPanel new];
        if (open && !game_list.panel.visible) [game_list show];
        else if (!open && game_list.panel.visible) [game_list closeKeepingBox];
    });
}

@interface AppDelegate : NSObject <NSApplicationDelegate> @end
@implementation AppDelegate
- (void)applicationDidBecomeActive:(NSNotification *)n { (void)n; dispatch_async(dispatch_get_main_queue(), ^{ finish_game_presentation(); }); if (test_mode) return; if (winlog()) fprintf(stderr, "win: app active\n"); if (win.visible && !lab_mode) capture(1); post(0x1c, 1, 0);
                                                                 post(0x112, 0xf120, 0); }   /* SC_RESTORE: the game minimized itself when it lost the focus */
- (void)applicationDidResignActive:(NSNotification *)n { (void)n; if (test_mode) return; if (winlog()) fprintf(stderr, "win: app inactive\n"); capture(0); post(0x1c, 0, 0); }
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)s { (void)s; ds_trace_save(&frame_trace); return NSTerminateNow; }
@end

/* After a crash: say so, and offer the report (not in test mode). */
static void show_report_alert_plain(NSString *title, NSString *path)
{
    NSAlert *al = [NSAlert new]; al.alertStyle = NSAlertStyleWarning; al.messageText = title;
    al.informativeText = [NSString stringWithFormat:@"A report was saved:\n%@\n\nIt says what the game was doing, so the problem can be found and fixed.", path];
    [al addButtonWithTitle:@"Show Report"]; [al addButtonWithTitle:@"OK"];
    [NSApp activateIgnoringOtherApps:YES];
    if ([al runModal] == NSAlertFirstButtonReturn) [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
}
#define CRASHLOG_GAME @"Diablo II"
#define CRASHLOG_REPO @"Joshspeakman/diablo-2-macos"
#define CRASHLOG_OPTIONS @[@"video", @"view", @"resolution", @"fps", @"width", @"scaling", @"notch"]
#include "crash_log.m"   /* the crash log (launcher option "Keep a crash log"): show_report_alert */
static void *game_thread(void *arg)
{
    (void)arg; char msg[256];
    uint32_t code = w32_run(msg, sizeof msg);
    fprintf(stderr, "Diablo2Native: game ended: %s\n", msg);
    ds_trace_save(&frame_trace);
    game_running = 0;
    const char *rp = !strncmp(msg, "fault", 5) ? w32_crash_last_path() : crashlog_unreported(msg);
    NSString *path = rp ? @(rp) : nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        capture(0);
        if (path && !test_mode) {
            leave_fullscreen(); [win orderOut:nil]; [NSApp setPresentationOptions:NSApplicationPresentationDefault];
            show_report_alert(@"Diablo II stopped unexpectedly.", path);
        }
        exit((int)code);
    });
    return 0;
}
/* A report from the last session that nobody has seen yet (a crash, or a hang the user had to force-quit). */
static void report_from_last_session(const char *data)
{
    NSString *dir = [NSString stringWithFormat:@"%s/CrashReports", data], *newest = nil;   /* (this build's, not yet shown: crash_log.m) */
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil])
        if (([f hasPrefix:@"crash-"] || ([f hasPrefix:@"hang-"] && ![f hasPrefix:@"hang-recovered-"])) && (!newest || [f compare:newest] == NSOrderedDescending) &&
            !crashlog_shown(dir, f) && crashlog_ours([dir stringByAppendingPathComponent:f], @(DS_BUILD))) newest = f;
    if (!newest) return;
    crashlog_mark_shown(dir, newest);
    show_report_alert([newest hasPrefix:@"hang-"] ? @"Last time, Diablo II stopped responding." : @"Last time, Diablo II stopped unexpectedly.",
                      [dir stringByAppendingPathComponent:newest]);
}
static void on_objc_exception(NSException *e)
{
    char r[400]; snprintf(r, sizeof r, "The macOS side of the program raised an Objective-C exception: %s: %s.", e.name.UTF8String, e.reason.UTF8String ?: "");
    w32_crash_report("crash", r, 0, 0);
}

/* Opened from Finder (no arguments): the app's own settings, written by install.sh in Contents/Resources/launch.plist
 * (game folder, data folder, log name, updater), do what the generated launcher script does. The executable has to be
 * this binary, not a script: macOS only recognises a game, and so only turns on Game Mode, for a bundle whose
 * executable is the program itself. DS_GAME_DIR and DS_NATIVE_DATA still override the folders. */
static int bundle_launch(const char *argv0, const char **exe, const char **game, const char **data)
{
    NSString *bin = [@(argv0) stringByDeletingLastPathComponent], *res = [bin stringByAppendingPathComponent:@"../Resources"].stringByStandardizingPath;
    NSDictionary *cfg = [NSDictionary dictionaryWithContentsOfFile:[res stringByAppendingPathComponent:@"launch.plist"]];
    if (!cfg[@"game"] || !cfg[@"data"]) return 0;
    NSString *g = getenv("DS_GAME_DIR") ? @(getenv("DS_GAME_DIR")) : cfg[@"game"], *d = getenv("DS_NATIVE_DATA") ? @(getenv("DS_NATIVE_DATA")) : cfg[@"data"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:[d stringByAppendingPathComponent:@"drive_c/Users/player/Documents"] withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *log = [d stringByAppendingPathComponent:[cfg[@"log"] ?: @"Diablo2Native" stringByAppendingString:@".log"]];
    if ([[fm attributesOfItemAtPath:log error:nil] fileSize] > 5000000) {                        /* keep the log small: previous one as .old */
        NSString *old = [[log stringByDeletingPathExtension] stringByAppendingString:@".old.log"];
        [fm removeItemAtPath:old error:nil]; [fm moveItemAtPath:log toPath:old error:nil];
    }
    freopen(log.fileSystemRepresentation, "a", stderr); setvbuf(stderr, NULL, _IOLBF, 0);   /* a reopened stderr is fully buffered: a crash or a kill lost the end of the log */
    setenv("DS_LOG_FILE", log.fileSystemRepresentation, 1);                                      /* crash reports attach this log */
    NSString *upd = [bin stringByAppendingPathComponent:@"update"];
    if ([fm isExecutableFileAtPath:upd] && cfg[@"branch"]) {                                       /* the launcher's Updates row */
        setenv("DS_UPDATER", upd.fileSystemRepresentation, 1); setenv("DS_UPDATE_BRANCH", [cfg[@"branch"] UTF8String], 1);
        setenv("DS_BUILT_COMMIT", [cfg[@"built"] ?: @"" UTF8String], 1);
    }
    *exe = strdup([res stringByAppendingPathComponent:cfg[@"exe"] ?: @"Game.exe"].fileSystemRepresentation);
    *game = strdup(g.fileSystemRepresentation); *data = strdup(d.fileSystemRepresentation);
    return 1;
}

/* Quick exit from a controller (with Command-Q and the game's own Quit menu): View + Menu held for 1.5 s quits, from
 * any controller, in any game or menu. DS_QA_QUIT=hold (development) holds it 3 s after start. */
static void quick_exit_watch(void)
{
    static dispatch_source_t t; static double since; static int qa = -1;
    if (t) return;
    if (qa < 0) qa = getenv("DS_QA_QUIT") && !strcmp(getenv("DS_QA_QUIT"), "hold");
    double start = CACurrentMediaTime();
    t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(t, DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC, 10 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(t, ^{
        int held = qa && CACurrentMediaTime() - start >= 3;
        for (GCController *c in GCController.controllers) {
            GCExtendedGamepad *g = c.extendedGamepad;
            if (g && g.buttonMenu.pressed && g.buttonOptions.pressed) held = 1;
        }
        if (!held) { since = 0; return; }
        if (!since) since = CACurrentMediaTime();
        else if (CACurrentMediaTime() - since >= 1.5) { fprintf(stderr, "host: quick exit (View + Menu held)\n"); [NSApp terminate:nil]; }
    });
    dispatch_resume(t);
}

/* One copy at a time on a data folder: the Native and Nightly apps share one, and two copies writing the same saves
 * and settings would each overwrite what the other wrote. The lock is on <data>/.lock and is held while this
 * process lives: the system lets it go when the process ends, a crash included, and it is closed on exec, so nothing
 * this process starts keeps it. A copy that is just ending (an update restarting the app) is waited for a few seconds. */
static int data_lock(const char *data)
{
    [NSFileManager.defaultManager createDirectoryAtPath:@(data) withIntermediateDirectories:YES attributes:nil error:nil];
    char p[1100]; snprintf(p, sizeof p, "%s/.lock", data);
    int fd = open(p, O_RDWR | O_CREAT | O_CLOEXEC, 0644);
    if (fd < 0) { fprintf(stderr, "Diablo2Native: no lock on the data folder (%s: %s)\n", p, strerror(errno)); return 1; }
    for (int k = 0; k < 40; k++) {                                   /* up to 4 seconds */
        if (!flock(fd, LOCK_EX | LOCK_NB)) return 1;                     /* (fd stays open: the lock lasts as long as the process) */
        if (errno != EWOULDBLOCK && errno != EINTR) {                    /* (a file system without locks) */
            fprintf(stderr, "Diablo2Native: no lock on the data folder (%s: %s)\n", p, strerror(errno)); close(fd); return 1;
        }
        usleep(100000);
    }
    close(fd); fprintf(stderr, "Diablo2Native: another copy of Diablo II is using %s, so this one ends\n", data);
    return 0;
}
static void already_running(const char *data)
{
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSAlert *al = [NSAlert new]; al.alertStyle = NSAlertStyleWarning; al.messageText = @"Diablo II is already running";
    al.informativeText = [NSString stringWithFormat:@"Another copy of Diablo II is open and using the same characters and settings (%s). "
                          "The Native and Nightly apps share them, so only one can run at a time: quit the other copy, then open this one again.", data];
    [al addButtonWithTitle:@"OK"]; [NSApp activateIgnoringOtherApps:YES]; [al runModal];
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        const char *exe = 0, *game = 0, *data = 0;
        for (int k = 1; k + 1 < argc; k += 2) {
            if (!strcmp(argv[k], "--exe")) exe = argv[k + 1];
            else if (!strcmp(argv[k], "--game")) game = argv[k + 1];
            else if (!strcmp(argv[k], "--data")) data = argv[k + 1];
        }
#ifdef DS_EASY_INSTALL
        int ds_easy_install(const char **, const char **, const char **);   /* setup/setup_ui.m: returns only when the game is ready */
        if (!exe && !game && !data) { if (ds_easy_install(&exe, &game, &data) < 0) bundle_launch(argv[0], &exe, &game, &data); }
#else
        if (!exe && !game && !data) bundle_launch(argv[0], &exe, &game, &data);
#endif
        if (!exe || !game || !data) { fprintf(stderr, "usage: Diablo2Native --exe <Game.exe> --game <Diablo II folder> --data <data folder>\n"); return 1; }
        if (!data_lock(data)) { if (!(getenv("DS_TEST") && atoi(getenv("DS_TEST")))) already_running(data); return 1; }   /* (Play's new process takes it over as this one ends) */
        NSString *bin = [[NSString stringWithUTF8String:argv[0]] stringByDeletingLastPathComponent];
        snprintf(dsr_snapshot_path, sizeof dsr_snapshot_path, "%s/dsr_snapshot.bin", bin.UTF8String);
        char drive_c[1024], overlay[1024];
        snprintf(drive_c, sizeof drive_c, "%s/drive_c", data); snprintf(overlay, sizeof overlay, "%s/game", data);
        mkdir(data, 0755); mkdir(drive_c, 0755); mkdir(overlay, 0755);
        NSRect sf = NSScreen.mainScreen.frame; w32_screen_w = (int)sf.size.width; w32_screen_h = (int)sf.size.height;
        w32_screen_scale = NSScreen.mainScreen.backingScaleFactor;
        init_keymap();
        {   /* the launch window (resolution, frame rate, updates) unless in test mode */
            int ds_launcher_run(const char *game_dir, const char *data_dir);
            if (!getenv("DS_TEST") || getenv("DS_LAUNCHER_SHOT")) {
                [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
                int shown = !getenv("DS_NO_LAUNCHER");
                int lr = ds_launcher_run(game, data);
                if (!lr) return 0;
                /* Play: the game in a fresh process (the choices are saved, and in the environment), this one ends. A game
                 * window shown by the process that ran the launch window could stay off screen for good in macOS full
                 * screen (black, the game heard but not seen; seen on the Nightly app's identifier, not on a fresh one),
                 * while a process that never showed the launch window always comes up. */
                if (shown && !getenv("DS_LAUNCHER_SHOT") && !getenv("DS_SAME_PROCESS")) {
                    extern char **environ; setenv("DS_NO_LAUNCHER", "1", 1); pid_t pid;
                    int rc = posix_spawn(&pid, argv[0], NULL, NULL, argv, environ);
                    fprintf(stderr, "Diablo2Native: the game in a new process (%d, %s)\n", rc ? -1 : (int)pid, rc ? strerror(rc) : "started");
                    if (rc == 0) return 0;
                    unsetenv("DS_NO_LAUNCHER");                           /* could not: carry on here */
                }
            }
        }
        if (@available(macOS 12.0, *)) if (!borderless()) w32_screen_h -= (int)NSScreen.mainScreen.safeAreaInsets.top;   /* full screen below a notch (the launcher's Notch row) */
        {   /* Direct3D at the display's resolution (the launcher's Resolution row, D2_RESOLUTION=display): the game's 800x600
             * frame drawn that much larger by the renderer (DSR_RENDER_SCALE); a whole multiple with the game's sharp
             * textures (each texel an even block), the display's exact size with smooth ones */
            const char *res = getenv("D2_RESOLUTION"), *ren = getenv("D2_RENDERER");
            /* Direct3D wider than 4:3 (the launcher's Width row, runtime/win32/d2wide.c): D2_WIDTH a width at 600 high, or
             * "display" for the display's own shape */
            const char *wide = getenv("D2_WIDTH");
            if (wide && !strcmp(wide, "display")) {
                int w = (int)lround(600.0 * w32_screen_w / (w32_screen_h > 0 ? w32_screen_h : 600)) & ~1;
                char v[16]; snprintf(v, sizeof v, "%d", w < 800 ? 800 : w > 2400 ? 2400 : w); setenv("D2_WIDTH", v, 1);
            }
            if (!ren || (strcmp(ren, "d3d") && strcmp(ren, "glide"))) unsetenv("D2_WIDTH");
            int game_w = getenv("D2_WIDTH") && atoi(getenv("D2_WIDTH")) > 800 ? atoi(getenv("D2_WIDTH")) : 800;
            if (res && !strcmp(res, "display") && ren && (!strcmp(ren, "d3d") || !strcmp(ren, "glide")) && !getenv("DSR_RENDER_SCALE")) {
                double f = fmin(w32_screen_w * w32_screen_scale / game_w, w32_screen_h * w32_screen_scale / 600.0);
                int smooth = getenv("D2_TEXTURES") && !strcmp(getenv("D2_TEXTURES"), "smooth");
                f = fmin(smooth ? f : floor(f), 4.0);
                if (f > 1) { char v[16]; snprintf(v, sizeof v, "%.4f", f); setenv("DSR_RENDER_SCALE", v, 1); }
            }
            /* Direct3D's frame rate (the launcher's Frame Rate row): D2_FPS a number, or "display" for its refresh rate */
            const char *fps = getenv("D2_FPS");
            if (fps && !strcmp(fps, "display")) {
                long hz = 60; if (@available(macOS 12.0, *)) hz = NSScreen.mainScreen.maximumFramesPerSecond;
                char v[16]; snprintf(v, sizeof v, "%ld", hz > 25 ? hz : 60); setenv("D2_FPS", v, 1);
            }
            if (!ren || (strcmp(ren, "d3d") && strcmp(ren, "glide"))) unsetenv("D2_FPS");                 /* DirectDraw and windowed: the game's 25 */
            /* d2smooth already schedules each draw. The generic auto limiter starts at 60 and only upgrades
             * after ten seconds of headroom; it would hold back 120/Display and spin a second time per frame.
             * Keep an explicit DSR_FPSCAP override for diagnostics. Menus retain the game's own cadence. */
            fps = getenv("D2_FPS");
            if (fps && atoi(fps) > 25 && !getenv("DSR_FPSCAP")) setenv("DSR_FPSCAP", "0", 1);
        }
        w32_crash_init(data, DS_BUILD); crashlog_init(data); w32_crash_thread("macOS UI thread");
        { void w32_registry_install(const char *); w32_registry_install(data); }   /* values the game's installer would have written */
        NSSetUncaughtExceptionHandler(on_objc_exception);
        test_mode = getenv("DS_TEST") && atoi(getenv("DS_TEST"));
        if (test_mode && getenv("DS_PEEKFILE")) { pthread_t pt; pthread_create(&pt, 0, peek_thread, (void *)getenv("DS_PEEKFILE")); pthread_detach(pt); }
        ds_trace_init(&frame_trace);
        if (test_mode) parse_script();

        [NSApplication sharedApplication]; [NSApp setActivationPolicy:test_mode ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular]; quick_exit_watch();
        AppDelegate *del = [AppDelegate new]; NSApp.delegate = del;
        if (winlog()) { NSTimer *t = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *tm) { (void)tm;
                            fprintf(stderr, "win: tick active=%d key=%d occl=%d front=%s\n", NSApp.active, win.keyWindow, (int)((win.occlusionState & NSWindowOcclusionStateVisible) != 0),
                                    NSWorkspace.sharedWorkspace.frontmostApplication.localizedName.UTF8String); }];
                        [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes]; }
        NSMenu *bar = [NSMenu new], *appm = [NSMenu new]; NSMenuItem *it = [NSMenuItem new]; it.submenu = appm; [bar addItem:it];
        [appm addItemWithTitle:@"Quit Diablo II" action:@selector(terminate:) keyEquivalent:@"q"]; NSApp.mainMenu = bar;

        layer = [CAMetalLayer layer]; layer.device = MTLCreateSystemDefaultDevice(); layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        layer.framebufferOnly = YES; layer.opaque = YES; layer.contentsGravity = kCAGravityResizeAspect; layer.maximumDrawableCount = 3;
        layer.contentsScale = NSScreen.mainScreen.backingScaleFactor;   /* drawables sized in the screen's pixels (see the present loop) */
        layer.displaySyncEnabled = getenv("DSR_VSYNC") ? atoi(getenv("DSR_VSYNC")) != 0 : YES;
        layer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);

        void *m = mmap(0, DSR_SHM_SIZE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        H = m; ring = (uint8_t *)m + DSR_HEADER_SIZE; H->magic = DSR_SHM_MAGIC; H->version = 1;
        dsr_attach_consumer(H);
        w32_host_window_created = window_created; w32_host_window_changed = window_changed; w32_host_game_list = game_list_open;
        if (w32_prepare(exe, game, drive_c, overlay)) { fprintf(stderr, "Diablo2Native: cannot load %s\n", exe); return 1; }
        d2net_start();                                                /* Internet games: learn the public address (runtime/win32/d2net.c) */
        if (!test_mode) report_from_last_session(data);
        [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *tm) { (void)tm; w32_crash_heartbeat(2); }];   /* UI thread alive */
        if (test_mode && getenv("DS_CRASHTEST") && !strncmp(getenv("DS_CRASHTEST"), "uihang", 6))
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(atof(getenv("DS_CRASHTEST") + 7) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ sleep(14); });

        pthread_attr_t a; pthread_t t;
        pthread_attr_init(&a); pthread_attr_set_qos_class_np(&a, QOS_CLASS_USER_INTERACTIVE, 0);
        pthread_create(&t, &a, render_thread, 0);
        pthread_attr_setstacksize(&a, 256u << 20);
        pthread_create(&t, &a, game_thread, 0); game_pt = t;
        if (winlog()) [[NSNotificationCenter defaultCenter] addObserverForName:nil object:nil queue:nil usingBlock:^(NSNotification *n) {
            if ([n.object isKindOfClass:NSWindow.class] && [n.name hasPrefix:@"NSWindow"] && ![n.name containsString:@"Update"])
                fprintf(stderr, "win: %s %s visible=%d onActiveSpace=%d frame=%s\n", n.name.UTF8String, ((NSWindow *)n.object).title.UTF8String,
                        ((NSWindow *)n.object).visible, ((NSWindow *)n.object).onActiveSpace, NSStringFromRect(((NSWindow *)n.object).frame).UTF8String);
        }];
        [NSApp run];
    }
    return 0;
}
