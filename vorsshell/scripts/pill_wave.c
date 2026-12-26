/*
 * VorsShell Noctalia v5 center-pill multi-animation light companion (SOCK_SEQPACKET + memfd).
 *
 * Selectable animations per state (working / needs-input / finished or event):
 *   0  = wave_around      Google-style glowing undulating wave flowing around the pill border
 *   1  = pulse            Smooth breathing radial + perimeter glow
 *   2  = stretch          Elastic center-outward luminous bar & edge sweep
 *   3  = ocean_wave       Full-pill multi-harmonic flowing ocean fill (depth scales with count)
 *   4  = static_outline   Serene steady glowing perimeter border (zero motion)
 *   5  = orbit_comet      Dual opposing luminous comets orbiting the capsule border
 *   6  = aurora_sweep     Diagonal atmospheric light ribbon sweeping smoothly across the pill
 *   7  = wavy_line        Classic old-Google squiggly wavy line gliding along the pill bottom
 *   8  = wavy_line_voice  Classic Google Assistant multi-harmonic voice wave ribbon
 *   9  = wavy_line_pulse  Classic Google wavy line with breathing wave amplitude & glow pulse
 *   10 = wavy_line_stretch Elastic center-outward stretching Google wavy bar with glowing tips
 *   11 = wavy_line_outline Crisp wavy/squiggly glowing outline flowing 360° around the pill
 *   12 = wavy_line_static  Stationary classic Google wavy line along the pill bottom (0% CPU)
 *   13 = player_wave       Android / Material 3 media-player squiggly progress wrapped 360° around
 *                          the pill: thick wavy arcs (one per agent in split modes) chase around a
 *                          thin flat track with round caps, track gaps and a player "thumb" head
 *   14 = wiggly_outline    Full 360° Material 3 wiggly wave outline continuously waving around the
 *                          entire pill (100% outline for 1 agent; divided cleanly into N equal
 *                          wiggly sections for 2+ agents)
 *   15 = gemini_glow       Wide soft glow rising from the bottom edge, its colors drifting sideways
 *   16 = bouncing_dots     Google Assistant's dots, bouncing one after another along the bottom
 *   17 = voice_bars        Rounded equalizer bars growing from the bottom like a speaking voice
 *   18 = siri_glow         Apple Intelligence edge glow: a bright rim with colors streaming both ways
 *   19 = siri_wave         Siri's waveform: overlapping translucent colored lobes across the center
 *   20 = none              No light
 *
 * 6 outline/color segmentation modes for individual working agents:
 *   0 = mono            Single continuous color
 *   1 = splits          Individual agent arcs in their own colors separated by clean cuts
 *   2 = mono_splits     Individual agent arcs separated by clean cuts, single color
 *   3 = splits_gradient Individual agent arcs separated by cuts with gradient-blended edges
 *   4 = gradient        Continuous perimeter with distinct color bands and linear transitions
 *   5 = smooth_gradient Ultra-smooth continuous Gaussian blend across all active agent colors
 *
 * State file format (single line):
 *   active_count needs_input pulse_seq pulse_hold_s intensity speed dark_mode \
 *   anim_work anim_input anim_finish color_mode input_hex finish_hex n_colors hex1 [hex2 .. hex8] \
 *   pill_width
 * Each anim is `kind` or `kind:intensity:speed`; without its own values it uses the global ones.
 * A pulse_hold_s of 0 ends the running pulse with a short fade, another value moves its end.
 * pill_width is the pill's width on screen, so dots and bars keep their shape when the 300px buffer
 * is stretched to it.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define MAX_CLIENTS 8
#define NUM_BUFFERS 2
#define MAX_SURFACES 8
#define PILL_W 300
#define PILL_H 40
#define MAX_COLORS 8
#define MENU_BORDER_BAND 22.0f
#define PI_F 3.14159265358979323846f
#define TAU_F 6.28318530717958647692f

#define MSG_HELLO   1U
#define MSG_REQUEST 2U
#define MSG_BUFFER  1U
#define MSG_FRAME   2U

enum AnimKind {
  ANIM_WAVE_AROUND      = 0,
  ANIM_PULSE            = 1,
  ANIM_STRETCH          = 2,
  ANIM_OCEAN_WAVE       = 3,
  ANIM_STATIC_OUTLINE   = 4,
  ANIM_ORBIT_COMET      = 5,
  ANIM_AURORA_SWEEP     = 6,
  ANIM_WAVY_LINE        = 7,
  ANIM_WAVY_VOICE       = 8,
  ANIM_WAVY_PULSE       = 9,
  ANIM_WAVY_STRETCH     = 10,
  ANIM_WAVY_OUTLINE     = 11,
  ANIM_WAVY_STATIC      = 12,
  ANIM_PLAYER_WAVE      = 13,
  ANIM_WIGGLY_OUTLINE   = 14,
  ANIM_GEMINI_GLOW      = 15,
  ANIM_BOUNCING_DOTS    = 16,
  ANIM_VOICE_BARS       = 17,
  ANIM_SIRI_GLOW        = 18,
  ANIM_SIRI_WAVE        = 19,
  ANIM_NONE             = 20,
  ANIM_MAX              = 20,
};

static inline bool is_static_anim(int a) {
  return a == ANIM_STATIC_OUTLINE || a == ANIM_WAVY_STATIC || a == ANIM_NONE;
}

enum ColorMode {
  COLOR_MONO            = 0,
  COLOR_SPLITS          = 1,
  COLOR_MONO_SPLITS     = 2,
  COLOR_SPLITS_GRADIENT = 3,
  COLOR_GRADIENT        = 4,
  COLOR_SMOOTH_GRADIENT = 5,
};

typedef struct {
  float r, g, b;
} Rgb;

enum { LAYER_WORK, LAYER_INPUT, LAYER_FINISH, N_LAYERS };

typedef struct {
  int anim;
  float intensity;
  float speed;
} Layer;

typedef struct {
  int active_count;
  int needs_input;
  uint64_t pulse_seq;
  float pulse_hold_s; /* 0 = end the pulse now */
  int dark_mode;
  Layer layers[N_LAYERS];
  float pill_w;
  int color_mode;
  Rgb input_color;
  Rgb finish_color;
  int n_colors;
  Rgb work_colors[MAX_COLORS];
} PillState;

typedef struct {
  int fd;
  bool hello_ok;
  bool requested;
  bool buffers_sent;
  int next_buf;
  bool settled_frame_sent;
  bool served;
} Client;

typedef struct {
  int fd;
  uint8_t *ptr;
} ShmBuf;

typedef struct {
  int w;
  int h;
  float radius;
  bool outline_only;
  size_t bytes;
  float *inward;
  float *perim;
  float *corner_w;
  float *u;
  float *v;
  float *ybot;
  float perim_total;
  int *active_idx;
  int active_count;

  int srv_fd;
  ino_t sock_ino;
  char sock_path[256];
  ShmBuf bufs[NUM_BUFFERS];
  Client clients[MAX_CLIENTS];
} Surface;

static volatile sig_atomic_t g_stop = 0;

static void on_sig(int sig) {
  (void)sig;
  g_stop = 1;
}

static double now_sec(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static inline float clampf(float v, float lo, float hi) {
  return v < lo ? lo : (v > hi ? hi : v);
}

static inline float lerpf(float a, float b, float t) {
  return a + (b - a) * t;
}

static inline float smoothstep(float e0, float e1, float x) {
  float t = clampf((x - e0) / (e1 - e0), 0.0f, 1.0f);
  return t * t * (3.0f - 2.0f * t);
}

static inline float smootherstep(float e0, float e1, float x) {
  float t = clampf((x - e0) / (e1 - e0), 0.0f, 1.0f);
  return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
}

static inline Rgb rgb_lerp(Rgb a, Rgb b, float t) {
  Rgb o = { lerpf(a.r, b.r, t), lerpf(a.g, b.g, t), lerpf(a.b, b.b, t) };
  return o;
}

static inline Rgb rgb_lighten(Rgb c, float amt) {
  Rgb w = { 1.0f, 1.0f, 1.0f };
  return rgb_lerp(c, w, clampf(amt, 0.0f, 1.0f));
}

static inline Rgb rgb_darken(Rgb c, float amt) {
  float f = 1.0f - clampf(amt, 0.0f, 1.0f);
  Rgb o = { c.r * f, c.g * f, c.b * f };
  return o;
}

static Rgb parse_hex(const char *s, Rgb fallback) {
  if (!s) return fallback;
  if (s[0] == '#') s++;
  if (strlen(s) < 6) return fallback;
  unsigned int v = 0;
  if (sscanf(s, "%6x", &v) != 1) return fallback;
  Rgb o = {
    (float)((v >> 16) & 0xFFU) / 255.0f,
    (float)((v >> 8) & 0xFFU) / 255.0f,
    (float)(v & 0xFFU) / 255.0f,
  };
  return o;
}

static int init_surface_lut(Surface *sf) {
  const int W = sf->w;
  const int H = sf->h;
  const size_t npix = (size_t)W * (size_t)H;
  sf->bytes = npix * 4U;

  sf->inward = (float *)malloc(npix * sizeof(float));
  sf->perim = (float *)malloc(npix * sizeof(float));
  sf->corner_w = (float *)malloc(npix * sizeof(float));
  sf->u = (float *)malloc((size_t)W * sizeof(float));
  sf->v = (float *)malloc((size_t)H * sizeof(float));
  sf->ybot = (float *)malloc((size_t)W * sizeof(float));
  if (!sf->inward || !sf->perim || !sf->corner_w || !sf->u || !sf->v || !sf->ybot) {
    return -1;
  }

  const float cx = (float)(W - 1) * 0.5f;
  const float cy = (float)(H - 1) * 0.5f;
  const float max_r = fminf((float)W, (float)H) * 0.5f;
  const float R = clampf(sf->radius, 0.0f, max_r);
  const float Lx = fmaxf(0.0f, (float)W * 0.5f - R);
  const float Ly = fmaxf(0.0f, (float)H * 0.5f - R);
  const float perim_total = 4.0f * Lx + 4.0f * Ly + TAU_F * R;
  sf->perim_total = fmaxf(perim_total, 1.0f);
  const bool is_capsule = (Ly < 1.0f);

  for (int x = 0; x < W; ++x) {
    sf->u[x] = (W > 1) ? ((float)x / (float)(W - 1)) : 0.0f;
    float px = (float)x - cx;
    float ax = fabsf(px);
    if (ax <= Lx) {
      sf->ybot[x] = (float)(H - 1);
    } else {
      float dx = ax - Lx;
      sf->ybot[x] = cy + Ly + sqrtf(fmaxf(0.0f, R * R - dx * dx));
    }
  }
  for (int y = 0; y < H; ++y) {
    sf->v[y] = (H > 1) ? (1.0f - ((float)y / (float)(H - 1))) : 0.0f;
  }

  int border_cnt = 0;
  for (int y = 0; y < H; ++y) {
    float py = (float)y - cy;
    float ay = fabsf(py);
    float qy = ay - Ly;
    for (int x = 0; x < W; ++x) {
      float px = (float)x - cx;
      float ax = fabsf(px);
      float qx = ax - Lx;

      float ox = fmaxf(qx, 0.0f);
      float oy = fmaxf(qy, 0.0f);
      float sd_outer = hypotf(ox, oy) + fminf(fmaxf(qx, qy), 0.0f) - R;
      float inward = fmaxf(0.0f, -sd_outer);

      float arc = 0.0f;
      if (qx > 0.0f && qy > 0.0f) {
        if (px >= 0.0f && py < 0.0f) {
          float ang = atan2f(qx, qy);
          arc = 2.0f * Lx + R * clampf(ang, 0.0f, PI_F * 0.5f);
        } else if (px >= 0.0f && py >= 0.0f) {
          float ang = atan2f(qy, qx);
          arc = 2.0f * Lx + 0.5f * PI_F * R + 2.0f * Ly + R * clampf(ang, 0.0f, PI_F * 0.5f);
        } else if (px < 0.0f && py >= 0.0f) {
          float ang = atan2f(qx, qy);
          arc = 4.0f * Lx + PI_F * R + 2.0f * Ly + R * clampf(ang, 0.0f, PI_F * 0.5f);
        } else {
          float ang = atan2f(qy, qx);
          arc = 4.0f * Lx + 1.5f * PI_F * R + 4.0f * Ly + R * clampf(ang, 0.0f, PI_F * 0.5f);
        }
      } else if (qx > qy) {
        if (px >= 0.0f) {
          arc = 2.0f * Lx + 0.5f * PI_F * R + clampf(py + Ly, 0.0f, 2.0f * Ly);
        } else {
          arc = 4.0f * Lx + 1.5f * PI_F * R + 2.0f * Ly + clampf(Ly - py, 0.0f, 2.0f * Ly);
        }
      } else {
        if (py <= 0.0f) {
          arc = clampf(px + Lx, 0.0f, 2.0f * Lx);
        } else {
          arc = 2.0f * Lx + PI_F * R + 2.0f * Ly + clampf(Lx - px, 0.0f, 2.0f * Lx);
        }
      }

      int idx = y * W + x;
      sf->inward[idx] = inward;
      sf->perim[idx] = fmodf(arc / sf->perim_total + 1.0f, 1.0f);
      /* C2-smooth corner weight: eases wave amplitude & centerline into clean circular arcs
       * around pill end-caps and menu rounded corners without pinching or kinks. */
      sf->corner_w[idx] = is_capsule
          ? smootherstep(Lx - 18.0f, Lx + 4.0f, ax)
          : (smootherstep(-22.0f, 0.0f, qx) * smootherstep(-22.0f, 0.0f, qy));
      if (sf->outline_only && inward <= MENU_BORDER_BAND) {
        border_cnt++;
      }
    }
  }

  sf->active_idx = NULL;
  sf->active_count = 0;
  if (sf->outline_only && border_cnt > 0) {
    sf->active_idx = (int *)malloc((size_t)border_cnt * sizeof(int));
    if (!sf->active_idx) return -1;
    int pos = 0;
    for (int i = 0; i < W * H; ++i) {
      if (sf->inward[i] <= MENU_BORDER_BAND) {
        sf->active_idx[pos++] = i;
      }
    }
    sf->active_count = pos;
  }
  return 0;
}

static void write_le32(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v & 0xFFU);
  p[1] = (uint8_t)((v >> 8) & 0xFFU);
  p[2] = (uint8_t)((v >> 16) & 0xFFU);
  p[3] = (uint8_t)((v >> 24) & 0xFFU);
}

static uint32_t read_le32(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int create_shm_buf(ShmBuf *b, size_t bytes) {
  int fd = memfd_create("vorsshell-wave", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  if (fd < 0) return -1;
  if (ftruncate(fd, (off_t)bytes) != 0) { close(fd); return -1; }
  if (fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK) != 0) { close(fd); return -1; }
  void *ptr = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (ptr == MAP_FAILED) { close(fd); return -1; }
  memset(ptr, 0, bytes);
  b->fd = fd;
  b->ptr = (uint8_t *)ptr;
  return 0;
}

static bool send_buffer_msg(int sock_fd, uint32_t buf_id, uint32_t w, uint32_t h, int mem_fd) {
  uint8_t payload[16];
  write_le32(payload + 0, MSG_BUFFER);
  write_le32(payload + 4, buf_id);
  write_le32(payload + 8, w);
  write_le32(payload + 12, h);

  struct iovec iov = { .iov_base = payload, .iov_len = sizeof(payload) };
  union {
    char buf[CMSG_SPACE(sizeof(int))];
    struct cmsghdr align;
  } ctrl;
  memset(&ctrl, 0, sizeof(ctrl));

  struct msghdr msg;
  memset(&msg, 0, sizeof(msg));
  msg.msg_iov = &iov;
  msg.msg_iovlen = 1;
  msg.msg_control = ctrl.buf;
  msg.msg_controllen = sizeof(ctrl.buf);

  struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg);
  cmsg->cmsg_level = SOL_SOCKET;
  cmsg->cmsg_type = SCM_RIGHTS;
  cmsg->cmsg_len = CMSG_LEN(sizeof(int));
  memcpy(CMSG_DATA(cmsg), &mem_fd, sizeof(int));

  return sendmsg(sock_fd, &msg, MSG_NOSIGNAL | MSG_DONTWAIT) == (ssize_t)sizeof(payload);
}

static bool send_frame_msg(int sock_fd, uint32_t buf_id) {
  uint8_t payload[8];
  write_le32(payload + 0, MSG_FRAME);
  write_le32(payload + 4, buf_id);
  return send(sock_fd, payload, sizeof(payload), MSG_NOSIGNAL | MSG_DONTWAIT) == (ssize_t)sizeof(payload);
}

static Layer parse_layer(const char *tok, int fallback, float intensity, float speed) {
  Layer l = { fallback, intensity, speed };
  int kind = -1;
  float i = intensity, s = speed;
  if (sscanf(tok, "%d:%f:%f", &kind, &i, &s) >= 1 && kind >= 0 && kind <= ANIM_MAX) l.anim = kind;
  l.intensity = clampf(i, 0.25f, 1.6f);
  l.speed = clampf(s, 0.3f, 3.0f);
  return l;
}

static void read_state_file(const char *path, PillState *st, struct timespec *last_mt, bool *changed) {
  struct stat sb;
  if (stat(path, &sb) != 0) return;
  if (sb.st_mtim.tv_sec == last_mt->tv_sec && sb.st_mtim.tv_nsec == last_mt->tv_nsec) return;
  *last_mt = sb.st_mtim;

  FILE *f = fopen(path, "r");
  if (!f) return;
  char line[768];
  if (fgets(line, sizeof(line), f)) {
    char *toks[32];
    int ntok = 0;
    char *save = NULL;
    for (char *p = strtok_r(line, " \t\r\n", &save); p && ntok < 32; p = strtok_r(NULL, " \t\r\n", &save)) {
      toks[ntok++] = p;
    }
    if (ntok >= 14) {
      int cnt = atoi(toks[0]);
      int need_in = atoi(toks[1]);
      unsigned long long seq = strtoull(toks[2], NULL, 10);
      float hold = strtof(toks[3], NULL);
      float inten = strtof(toks[4], NULL);
      float spd = strtof(toks[5], NULL);
      int dark = atoi(toks[6]);
      int cm = atoi(toks[10]);
      const char *in_hex = toks[11];
      const char *fin_hex = toks[12];
      int nc = atoi(toks[13]);

      st->active_count = cnt < 0 ? 0 : cnt;
      st->needs_input = need_in < 0 ? 0 : need_in;
      st->pulse_seq = (uint64_t)seq;
      st->pulse_hold_s = hold <= 0.0f ? 0.0f : clampf(hold, 2.0f, 86400.0f);
      st->dark_mode = dark ? 1 : 0;
      const int fallback[N_LAYERS] = { ANIM_WAVE_AROUND, ANIM_PULSE, ANIM_PULSE };
      for (int i = 0; i < N_LAYERS; ++i) st->layers[i] = parse_layer(toks[7 + i], fallback[i], inten, spd);
      st->color_mode = (cm >= 0 && cm <= 5) ? cm : COLOR_SMOOTH_GRADIENT;
      st->input_color = parse_hex(in_hex, (Rgb){ 1.0f, 0.62f, 0.04f });
      st->finish_color = parse_hex(fin_hex, (Rgb){ 0.19f, 0.82f, 0.35f });
      st->n_colors = nc < 1 ? 1 : (nc > MAX_COLORS ? MAX_COLORS : nc);
      Rgb def_c = { 0.26f, 0.52f, 0.96f };
      for (int i = 0; i < st->n_colors; ++i) {
        const char *hx = (14 + i < ntok) ? toks[14 + i] : "4285F4";
        st->work_colors[i] = parse_hex(hx, def_c);
      }
      st->pill_w = clampf((14 + st->n_colors < ntok) ? strtof(toks[14 + st->n_colors], NULL) : 0.0f, 0.0f, 600.0f);
      *changed = true;
    }
  }
  fclose(f);
}

/*
 * Samples agent color AND optional perimeter cut mask along s in [0..1).
 *
 * Modes:
 *   mono            -> single continuous tone (cols[0]), cut_mask = 1
 *   splits          -> N sharp segments in cols[0..N-1], clean dark gap between segments
 *   mono_splits     -> N sharp segments in cols[0], clean dark gap between segments
 *   splits_gradient -> N segments separated by clean gaps, with gradient feather on cut edges
 *   gradient        -> continuous bands in cols[0..N-1] with crisp linear seams
 *   smooth_gradient -> continuous silky cosine/harmonic blend across cols[0..N-1]
 */
static inline Rgb sample_agent_color(
    const Rgb *cols, int n, int seg_count, int color_mode, float s, float depth, float *out_cut_mask
) {
  s = s - floorf(s);
  *out_cut_mask = 1.0f;

  int segs = seg_count < 1 ? 1 : (seg_count > MAX_COLORS ? MAX_COLORS : seg_count);
  if (n < 1) n = 1;

  if (color_mode == COLOR_MONO) {
    Rgb base = cols[0];
    Rgb hi   = rgb_lighten(base, lerpf(0.32f, 0.18f, depth));
    Rgb deep = rgb_darken(base, lerpf(0.16f, 0.36f, depth));
    float w = 0.5f + 0.5f * sinf(s * TAU_F);
    return rgb_lerp(rgb_lerp(deep, base, w), hi, 0.24f * (0.5f + 0.5f * cosf(s * TAU_F * 2.0f)));
  }

  float pos = s * (float)segs;
  int idx = ((int)floorf(pos)) % segs;
  int next_idx = (idx + 1) % segs;
  int prev_idx = (idx + segs - 1) % segs;
  float frac = pos - floorf(pos); /* 0..1 within this agent's segment */

  /* Gap geometry in normalized perimeter units (only cut when >= 2 segments, or subtle single gap if desired) */
  float edge_dist = fminf(frac, 1.0f - frac) / (float)segs;

  if (color_mode == COLOR_SPLITS || color_mode == COLOR_MONO_SPLITS) {
    if (segs >= 2) {
      /* Crisp ~1.4% perimeter dark cut separating each agent's arc */
      float half_gap = 0.011f;
      *out_cut_mask = smoothstep(half_gap * 0.55f, half_gap + 0.005f, edge_dist);
    }
    return (color_mode == COLOR_MONO_SPLITS) ? cols[0] : cols[idx % n];
  }

  if (color_mode == COLOR_SPLITS_GRADIENT) {
    Rgb mine = cols[idx % n];
    if (segs >= 2) {
      float half_gap = 0.009f;
      float soft_edge = 0.032f;
      /* Soft feathered cut with gentle gradient fade toward the gap */
      float cut = smoothstep(half_gap * 0.4f, half_gap + 0.010f, edge_dist);
      float edge_fade = 0.45f + 0.55f * smoothstep(half_gap, soft_edge, edge_dist);
      *out_cut_mask = cut * edge_fade;
      /* Feather color slightly toward neighbor near cut lips for luminous edge gradient */
      if (frac < 0.24f) {
        float t = 1.0f - (frac / 0.24f);
        Rgb nb = cols[prev_idx % n];
        mine = rgb_lerp(mine, rgb_lighten(rgb_lerp(mine, nb, 0.42f), 0.16f), t * t);
      } else if (frac > 0.76f) {
        float t = (frac - 0.76f) / 0.24f;
        Rgb nb = cols[next_idx % n];
        mine = rgb_lerp(mine, rgb_lighten(rgb_lerp(mine, nb, 0.42f), 0.16f), t * t);
      }
    }
    return mine;
  }

  if (color_mode == COLOR_GRADIENT) {
    if (n <= 1) {
      Rgb base = cols[0];
      return rgb_lerp(rgb_darken(base, 0.24f), rgb_lighten(base, 0.28f), 0.5f + 0.5f * sinf(s * TAU_F));
    }
    /* Hold pure agent color across middle 68% of each arc, crisp linear gradient across 16% seam */
    Rgb mine = cols[idx % n];
    if (frac < 0.16f) {
      float t = 0.5f * (1.0f - frac / 0.16f);
      return rgb_lerp(mine, cols[prev_idx % n], t);
    }
    if (frac > 0.84f) {
      float t = 0.5f * ((frac - 0.84f) / 0.16f);
      return rgb_lerp(mine, cols[next_idx % n], t);
    }
    return mine;
  }

  /* COLOR_SMOOTH_GRADIENT (default Google Gemini silky multi-color blend) */
  if (n <= 1) {
    Rgb base = cols[0];
    Rgb hi   = rgb_lighten(base, lerpf(0.38f, 0.22f, depth));
    Rgb deep = rgb_darken(base, lerpf(0.18f, 0.42f, depth));
    float w  = 0.5f + 0.5f * sinf(s * TAU_F);
    float w2 = 0.5f + 0.5f * cosf(s * TAU_F * 2.0f);
    return rgb_lerp(rgb_lerp(deep, base, w), hi, w2 * 0.48f);
  }
  /* C-infinity circular Gaussian blend across all active agent colors (zero seams) */
  float wr = 0.0f, wg = 0.0f, wb = 0.0f, wsum = 0.0f;
  float sigma = 0.56f / (float)n;
  float inv2s2 = 1.0f / (2.0f * sigma * sigma);
  for (int k = 0; k < n; ++k) {
    float center = ((float)k + 0.5f) / (float)n;
    float d = fabsf(s - center);
    if (d > 0.5f) d = 1.0f - d;
    float w = expf(-(d * d) * inv2s2);
    wr += cols[k].r * w;
    wg += cols[k].g * w;
    wb += cols[k].b * w;
    wsum += w;
  }
  float inv = 1.0f / fmaxf(wsum, 1e-5f);
  return (Rgb){ wr * inv, wg * inv, wb * inv };
}

/*
 * Non-wrapping horizontal color & cut sampler for open Google wavy-line bars (t in [0..1]).
 * Keeps cuts strictly between adjacent agent segments without wrap-bleeding across endpoints.
 */
static inline Rgb sample_line_color(
    const Rgb *cols, int n, int seg_count, int color_mode, float t, float depth, float *out_cut_mask
) {
  t = clampf(t, 0.0f, 1.0f);
  *out_cut_mask = 1.0f;

  int segs = seg_count < 1 ? 1 : (seg_count > MAX_COLORS ? MAX_COLORS : seg_count);
  if (n < 1) n = 1;

  if (color_mode == COLOR_MONO) {
    Rgb base = cols[0];
    Rgb hi   = rgb_lighten(base, lerpf(0.30f, 0.16f, depth));
    Rgb deep = rgb_darken(base, lerpf(0.14f, 0.34f, depth));
    float w = 0.5f + 0.5f * sinf(t * PI_F);
    return rgb_lerp(rgb_lerp(deep, base, w), hi, 0.22f * w);
  }

  float pos = t * (float)segs;
  int idx = (int)floorf(pos);
  if (idx >= segs) idx = segs - 1;
  if (idx < 0) idx = 0;
  float frac = pos - (float)idx;

  /* Distance in normalized bar units to the nearest INTERNAL divider (ignore outer ends 0 and 1) */
  float d_left  = (idx > 0) ? (frac / (float)segs) : 1.0f;
  float d_right = (idx < segs - 1) ? ((1.0f - frac) / (float)segs) : 1.0f;
  float inner_edge_dist = fminf(d_left, d_right);

  if (color_mode == COLOR_SPLITS || color_mode == COLOR_MONO_SPLITS) {
    if (segs >= 2) {
      float half_gap = 0.013f;
      *out_cut_mask = smoothstep(half_gap * 0.50f, half_gap + 0.006f, inner_edge_dist);
    }
    return (color_mode == COLOR_MONO_SPLITS) ? cols[0] : cols[idx % n];
  }

  if (color_mode == COLOR_SPLITS_GRADIENT) {
    Rgb mine = cols[idx % n];
    if (segs >= 2) {
      float half_gap = 0.011f;
      float soft_edge = 0.038f;
      float cut = smoothstep(half_gap * 0.40f, half_gap + 0.011f, inner_edge_dist);
      float edge_fade = 0.48f + 0.52f * smoothstep(half_gap, soft_edge, inner_edge_dist);
      *out_cut_mask = cut * edge_fade;
      if (idx > 0 && frac < 0.26f) {
        float w = 1.0f - (frac / 0.26f);
        Rgb nb = cols[(idx - 1) % n];
        mine = rgb_lerp(mine, rgb_lighten(rgb_lerp(mine, nb, 0.44f), 0.16f), w * w);
      } else if (idx < segs - 1 && frac > 0.74f) {
        float w = (frac - 0.74f) / 0.26f;
        Rgb nb = cols[(idx + 1) % n];
        mine = rgb_lerp(mine, rgb_lighten(rgb_lerp(mine, nb, 0.44f), 0.16f), w * w);
      }
    }
    return mine;
  }

  if (color_mode == COLOR_GRADIENT) {
    if (n <= 1) {
      Rgb base = cols[0];
      return rgb_lerp(rgb_darken(base, 0.20f), rgb_lighten(base, 0.26f), sinf(t * PI_F));
    }
    Rgb mine = cols[idx % n];
    if (idx > 0 && frac < 0.18f) {
      float w = 0.5f * (1.0f - frac / 0.18f);
      return rgb_lerp(mine, cols[(idx - 1) % n], w);
    }
    if (idx < segs - 1 && frac > 0.82f) {
      float w = 0.5f * ((frac - 0.82f) / 0.18f);
      return rgb_lerp(mine, cols[(idx + 1) % n], w);
    }
    return mine;
  }

  /* COLOR_SMOOTH_GRADIENT: smooth non-wrapping Gaussian blend along the horizontal wave */
  if (n <= 1) {
    Rgb base = cols[0];
    Rgb hi   = rgb_lighten(base, lerpf(0.36f, 0.20f, depth));
    Rgb deep = rgb_darken(base, lerpf(0.14f, 0.34f, depth));
    float w = sinf(t * PI_F);
    return rgb_lerp(deep, rgb_lerp(base, hi, 0.42f * w), 0.35f + 0.65f * w);
  }
  float wr = 0.0f, wg = 0.0f, wb = 0.0f, wsum = 0.0f;
  float sigma = 0.54f / (float)n;
  float inv2s2 = 1.0f / (2.0f * sigma * sigma);
  for (int k = 0; k < n; ++k) {
    float center = ((float)k + 0.5f) / (float)n;
    float d = t - center;
    float w = expf(-(d * d) * inv2s2);
    wr += cols[k].r * w;
    wg += cols[k].g * w;
    wb += cols[k].b * w;
    wsum += w;
  }
  float inv = 1.0f / fmaxf(wsum, 1e-5f);
  return (Rgb){ wr * inv, wg * inv, wb * inv };
}

/* Uniform-thickness perpendicular distance SDF for a curve y = y_curve(x) with tangent dy/dx */
static inline void eval_curve_stroke(
    float y_px, float y_curve, float slope, float core_w, float halo_w, float *out_core, float *out_halo
) {
  float d_perp = fabsf(y_px - y_curve) / sqrtf(1.0f + slope * slope);
  *out_core = 1.0f - smoothstep(core_w * 0.50f, core_w + 0.90f, d_perp);
  *out_halo = expf(-(d_perp * d_perp) / (2.0f * halo_w * halo_w));
}

/*
 * Android 13+ / Material 3 Expressive media-player squiggly progress, wrapped around the capsule.
 *
 * Each "arc" is an indeterminate progress segment: its head eases forward (arc grows), then its
 * tail eases forward (arc shrinks), while the whole thing drifts around the perimeter. Inside the
 * arc the stroke follows a crawling sine wave whose amplitude tapers to zero at the round caps;
 * outside every arc a thin flat track is drawn, opened by a small gap at each arc end, and a short
 * perpendicular "thumb" bar marks each head exactly like the player scrubber.
 *
 * s_px: perimeter arclength of the pixel, inward: distance from the outer capsule edge (px).
 */
#define PLAYER_MAX_ARCS MAX_COLORS

typedef struct {
  float tail_px;
  float len_px;
} PlayerArc;

static inline float ease_in_out(float x) {
  x = clampf(x, 0.0f, 1.0f);
  return 0.5f - 0.5f * cosf(x * PI_F);
}

static int player_wave_arcs(int seg_count, int color_mode, float phase, float P, PlayerArc *out) {
  bool split = (color_mode == COLOR_SPLITS || color_mode == COLOR_MONO_SPLITS || color_mode == COLOR_SPLITS_GRADIENT);
  int arcs = split ? seg_count : 1;
  if (arcs < 1) arcs = 1;
  if (arcs > PLAYER_MAX_ARCS) arcs = PLAYER_MAX_ARCS;

  const float slot = P / (float)arcs;
  const float ext = 0.40f * slot;           /* how far head (then tail) travels each half-cycle */
  const float min_len = 0.11f * slot;        /* arc never collapses below this */
  const double T = (double)phase * 0.30;    /* indeterminate cycles */
  const double k = floor(T);
  const float f = (float)(T - k);
  const float grow = ease_in_out(f * 2.0f);
  const float shrink = ease_in_out(f * 2.0f - 1.0f);
  const double base = fmod(k * (double)ext + (double)phase * 0.040 * (double)P, (double)P);

  for (int i = 0; i < arcs; ++i) {
    float tail = (float)base + ext * shrink + slot * (float)i;
    float head = (float)base + min_len + ext * grow + slot * (float)i;
    out[i].tail_px = fmodf(tail, P);
    out[i].len_px = head - tail;
  }
  return arcs;
}

static void eval_player_wave(
    const Rgb *cols, int n_cols, int seg_count, int color_mode,
    float depth, float phase, float s_px, float inward, float P, float cap_w, bool outline_only,
    Rgb *out_c, float *out_a
) {
  PlayerArc arcs[PLAYER_MAX_ARCS];
  const int na = player_wave_arcs(seg_count, color_mode, phase, P, arcs);
  if (n_cols < 1) n_cols = 1;

  /* Geometry in buffer px: hug the outer pill/menu border so the wave replaces the default rim. */
  const float base_in = lerpf(outline_only ? 3.5f : 4.0f, outline_only ? 2.2f : 2.5f, cap_w);
  /* Smoothly flatten the squiggle around curved caps/corners so the stroke stays clean & unpinched. */
  const float amp = outline_only
      ? (lerpf(1.45f, 1.75f, depth) * lerpf(1.0f, 0.14f, cap_w))
      : (lerpf(1.55f, 1.85f, depth) * lerpf(1.0f, 0.18f, cap_w));
  const float cycles = floorf(P / (outline_only ? 27.0f : 26.0f) + 0.5f); /* integer -> seamless at s = 0 */
  const float wavelen = P / fmaxf(cycles, 1.0f);
  const float kw = TAU_F / wavelen;
  const float wphase = phase * 2.5f;                      /* crawl speed of the squiggle */
  const float half_w = outline_only ? 1.30f : 1.40f;
  const float gap = 5.5f;                                 /* track gap at each arc end */
  const float thumb_ext = outline_only ? (amp + 1.35f) : (amp + 1.45f);

  float best_core = 0.0f, best_halo = 0.0f, best_thumb = 0.0f, best_score = -1.0f;
  float min_gap = 1e9f, nearest_behind = 1e9f;
  bool inside_any = false;
  Rgb best_c = cols[0];
  Rgb track_c = cols[0];

  for (int i = 0; i < na; ++i) {
    const float len = arcs[i].len_px;
    float rel = s_px - arcs[i].tail_px;
    rel = fmodf(rel + 2.0f * P, P);

    float d;
    if (rel <= len) {
      inside_any = true;
      float taper_len = fminf(11.0f, len * 0.34f);
      float taper = smoothstep(0.0f, taper_len, rel) * smoothstep(0.0f, taper_len, len - rel);
      float a = amp * taper;
      float arg = s_px * kw - wphase;
      float target = base_in + a * sinf(arg);
      float slope = a * kw * cosf(arg);
      d = fabsf(inward - target) / sqrtf(1.0f + slope * slope);
      min_gap = 0.0f;
    } else {
      float to_head = rel - len;
      float to_tail = P - rel;
      float beyond = fminf(to_head, to_tail);
      d = hypotf(beyond, inward - base_in);            /* round caps */
      if (beyond < min_gap) min_gap = beyond;
    }

    float core = 1.0f - smoothstep(half_w - 0.55f, half_w + 0.75f, d);
    float halo = expf(-(d * d) / (2.0f * 4.2f * 4.2f));

    /* Player thumb: short perpendicular rounded bar centred on the head. */
    float dh = s_px - (arcs[i].tail_px + len);
    dh = fmodf(dh + 2.5f * P, P) - 0.5f * P;
    float dthumb = hypotf(fmaxf(0.0f, fabsf(dh) - 0.35f), fmaxf(0.0f, fabsf(inward - base_in) - thumb_ext));
    float thumb = 1.0f - smoothstep(0.85f, 1.85f, dthumb);

    Rgb c;
    if (na > 1) {
      c = (color_mode == COLOR_MONO_SPLITS) ? cols[0] : cols[i % n_cols];
      if (color_mode == COLOR_SPLITS_GRADIENT && len > 1.0f) {
        float t = clampf(rel / len, 0.0f, 1.0f);
        c = rgb_lerp(rgb_lighten(c, 0.30f), c, smoothstep(0.0f, 0.45f, t));
      }
    } else {
      float cm = 1.0f;
      float t = (len > 1.0f) ? clampf(rel / len, 0.0f, 1.0f) : 0.5f;
      c = (color_mode == COLOR_MONO) ? cols[0]
          : sample_line_color(cols, n_cols, seg_count, COLOR_SMOOTH_GRADIENT, 1.0f - t, depth, &cm);
    }

    float strength = fmaxf(core, thumb);
    float score = strength + 0.25f * halo;
    if (score > best_score) {
      best_score = score;
      best_c = c;
    }
    if (core > best_core) best_core = core;
    if (halo > best_halo) best_halo = halo;
    if (thumb > best_thumb) best_thumb = thumb;

    /* Track takes the colour of the arc that most recently passed this pixel. */
    float behind = fmodf(s_px - (arcs[i].tail_px + len) + 3.0f * P, P);
    if (behind < nearest_behind) {
      nearest_behind = behind;
      track_c = c;
    }
  }

  float track = 0.0f;
  if (!inside_any) {
    float tcore = 1.0f - smoothstep(0.45f, 1.25f, fabsf(inward - base_in));
    track = tcore * smoothstep(gap, gap + 1.6f, min_gap);
  }

  float stroke = fmaxf(best_core, best_thumb);
  float a = stroke * 0.97f + best_halo * 0.34f * (1.0f - stroke) + track * 0.30f;
  Rgb c = best_c;
  if (stroke < 0.05f && track > best_halo) c = rgb_lighten(track_c, 0.18f);
  c = rgb_lerp(c, rgb_lighten(c, 0.35f), best_thumb * 0.6f);
  *out_c = c;
  *out_a = clampf(a, 0.0f, 0.97f);
}

/*
 * Full 360° Material 3 wiggly outline continuously waving around the entire pill / menu.
 *   - 1 agent working: full closed 100% wiggly outline all the time.
 *   - 2+ agents working: divided cleanly into N equal wiggly sections (with rounded caps in split
 *     modes, or continuous N-section color bands in gradient modes).
 */
static void eval_wiggly_outline(
    const Rgb *cols, int n_cols, int seg_count, int color_mode,
    float env, float depth, float phase, float s_px, float inward, float P, float cap_w, bool outline_only,
    Rgb *out_c, float *out_a
) {
  if (n_cols < 1) n_cols = 1;
  int segs = seg_count < 1 ? 1 : (seg_count > MAX_COLORS ? MAX_COLORS : seg_count);
  const bool split = (segs >= 2) && (
      color_mode == COLOR_SPLITS || color_mode == COLOR_MONO_SPLITS || color_mode == COLOR_SPLITS_GRADIENT
  );

  /* Hug the outer border so the wavy outline replaces the default pill/menu border,
   * easing smoothly into clean circular arcs around rounded corners & pill ends. */
  const float wave_env = smootherstep(0.05f, 0.85f, env);
  const float base_in = lerpf(lerpf(1.6f, outline_only ? 3.1f : 3.2f, wave_env), outline_only ? 1.85f : 1.95f, cap_w);
  const float amp = wave_env * (outline_only
      ? (lerpf(1.40f, 1.65f, depth) * lerpf(1.0f, 0.08f, cap_w))
      : (lerpf(1.45f, 1.70f, depth) * lerpf(1.0f, 0.14f, cap_w)));
  const float cycles = floorf(P / (outline_only ? 28.0f : 27.0f) + 0.5f); /* integer -> seamless */
  const float wavelen = P / fmaxf(cycles, 1.0f);
  const float kw = TAU_F / wavelen;
  const float wphase = phase * 2.35f;
  const float half_w = outline_only ? 1.25f : 1.32f;
  const float rot_s = fmodf(phase * 0.045f, 1.0f);
  const float rot_px = rot_s * P;

  float d = 0.0f;
  Rgb c = cols[0];

  if (split) {
    const float slot = P / (float)segs;
    const float half_gap = outline_only ? 5.5f : 5.0f;
    const float arc_len = fmaxf(4.0f, slot - 2.0f * half_gap);
    float u_px = fmodf(s_px - rot_px + 2.0f * P, P);
    int idx = (int)floorf(u_px / slot);
    if (idx >= segs) idx = segs - 1;
    if (idx < 0) idx = 0;
    float in_slot = u_px - (float)idx * slot;
    float rel = in_slot - half_gap;

    if (rel >= 0.0f && rel <= arc_len) {
      float taper_len = fminf(9.0f, arc_len * 0.28f);
      float taper = smoothstep(0.0f, taper_len, rel) * smoothstep(0.0f, taper_len, arc_len - rel);
      float a = amp * taper;
      float arg = s_px * kw - wphase;
      float target = base_in + a * sinf(arg);
      float slope = a * kw * cosf(arg);
      d = fabsf(inward - target) / sqrtf(1.0f + slope * slope);
    } else {
      float beyond = (rel < 0.0f) ? (-rel) : (rel - arc_len);
      d = hypotf(beyond, inward - base_in); /* clean round caps */
    }

    if (color_mode == COLOR_MONO_SPLITS) {
      c = cols[0];
    } else {
      c = cols[idx % n_cols];
      if (color_mode == COLOR_SPLITS_GRADIENT && arc_len > 1.0f) {
        float t = clampf(rel / arc_len, 0.0f, 1.0f);
        if (t < 0.22f) {
          float w = 1.0f - t / 0.22f;
          Rgb nb = cols[((idx + segs - 1) % segs) % n_cols];
          c = rgb_lerp(c, rgb_lighten(rgb_lerp(c, nb, 0.40f), 0.16f), w * w);
        } else if (t > 0.78f) {
          float w = (t - 0.78f) / 0.22f;
          Rgb nb = cols[((idx + 1) % segs) % n_cols];
          c = rgb_lerp(c, rgb_lighten(rgb_lerp(c, nb, 0.40f), 0.16f), w * w);
        }
      }
    }
  } else {
    float arg = s_px * kw - wphase;
    float target = base_in + amp * sinf(arg);
    float slope = amp * kw * cosf(arg);
    d = fabsf(inward - target) / sqrtf(1.0f + slope * slope);
    float cm = 1.0f;
    c = sample_agent_color(cols, n_cols, segs, color_mode, s_px / P - rot_s, depth, &cm);
  }

  float core = 1.0f - smoothstep(half_w - 0.55f, half_w + 0.75f, d);
  float halo = expf(-(d * d) / (2.0f * 4.2f * 4.2f));
  float a = core * 0.97f + halo * lerpf(0.34f, 0.46f, depth) * (1.0f - core);
  c = rgb_lerp(c, rgb_lighten(c, 0.34f), core * 0.42f);
  *out_c = c;
  *out_a = clampf(a, 0.0f, 0.97f);
}

static void eval_layer(
    const Surface *sf,
    int anim, const Rgb *cols, int n_cols, int seg_count, int color_mode,
    float env, float depth, float phase, float age_s, float intensity, int dark_mode,
    float pill_w, int x, int y, float *out_pr, float *out_pg, float *out_pb, float *out_a
) {
  const int idx = y * sf->w + x;
  const float inward = sf->inward[idx];
  const float s = sf->perim[idx];
  const float u = sf->u[x];
  const float v = sf->v[y];
  const bool outline_only = sf->outline_only;

  /* Map interior-fill / bottom-bar modes to crisp perimeter outlines on the menu overlay. */
  bool static_wavy_outline = false;
  if (outline_only) {
    if (anim == ANIM_OCEAN_WAVE) {
      anim = ANIM_WAVE_AROUND;
    } else if (anim == ANIM_WAVY_STATIC) {
      anim = ANIM_WAVY_OUTLINE;
      static_wavy_outline = true;
    } else if (anim == ANIM_BOUNCING_DOTS || anim == ANIM_VOICE_BARS) {
      anim = ANIM_PLAYER_WAVE;
    } else if (anim == ANIM_SIRI_WAVE) {
      anim = ANIM_SIRI_GLOW;
    } else if (anim == ANIM_WAVY_LINE || anim == ANIM_WAVY_VOICE || anim == ANIM_WAVY_PULSE || anim == ANIM_WAVY_STRETCH) {
      anim = ANIM_WAVY_OUTLINE;
    }
  }

  const float rot = (is_static_anim(anim) || static_wavy_outline) ? 0.0f : (phase * 0.085f);
  float cut_mask = 1.0f;
  Rgb c = sample_agent_color(cols, n_cols, seg_count, color_mode, s - rot, depth, &cut_mask);
  Rgb c_hi = rgb_lighten(c, 0.42f);
  float alpha = 0.0f;
  Rgb final_c = c;

  const float depth_boost = lerpf(0.76f, 1.18f, depth);
  const float border_fade = outline_only ? (1.0f - smoothstep(10.0f, 19.0f, inward)) : 1.0f;

  if (anim == ANIM_WAVE_AROUND) {
    float wave1 = 0.5f + 0.5f * sinf(s * TAU_F * 1.0f - phase * 1.35f);
    float wave2 = 0.5f + 0.5f * sinf(s * TAU_F * 2.0f - phase * 2.05f + 1.4f);
    float wave3 = 0.5f + 0.5f * cosf(s * TAU_F * 3.0f + phase * 1.10f);
    float crest = clampf(0.42f + 0.36f * wave1 + 0.22f * wave2 + 0.14f * wave3, 0.18f, 1.15f);

    float core_w = lerpf(1.7f, 2.5f, depth) + 0.85f * wave1;
    float halo_w = (outline_only ? lerpf(5.0f, 8.5f, depth) : lerpf(6.5f, 12.5f, depth)) * (0.68f + 0.52f * crest);

    float core = (1.0f - smoothstep(core_w * 0.45f, core_w + 1.4f, inward)) * cut_mask;
    float halo = expf(-(inward * inward) / (2.0f * halo_w * halo_w)) * (0.48f + 0.42f * crest) * (0.20f + 0.80f * cut_mask);
    float wash = outline_only ? 0.0f : (lerpf(0.05f, 0.18f, depth) * (0.75f + 0.25f * wave2));

    float rim_a  = clampf(core * (0.80f + 0.20f * crest), 0.0f, 1.0f);
    float glow_a = clampf(halo * lerpf(0.55f, 0.82f, depth), 0.0f, 0.90f);
    alpha = clampf((wash + glow_a * 0.72f + rim_a * 0.94f) * border_fade * env * intensity, 0.0f, 0.96f);
    final_c = rgb_lerp(c, c_hi, clampf(core * 0.62f + wave2 * 0.18f, 0.0f, 0.85f));
  } else if (anim == ANIM_PULSE) {
    float breath;
    if (age_s >= 0.0f && age_s < 2.6f) {
      float b1 = expf(-age_s * 1.25f) * (0.5f + 0.5f * cosf((age_s - 0.25f) * 5.2f));
      float b2 = expf(-fmaxf(0.0f, age_s - 0.6f) * 1.8f) * smoothstep(0.4f, 0.75f, age_s)
                 * (0.5f + 0.5f * sinf((age_s - 0.6f) * 4.2f));
      breath = clampf(0.28f + b1 * 0.72f + b2 * 0.42f, 0.20f, 1.0f);
    } else {
      breath = 0.42f + 0.58f * (0.5f + 0.5f * sinf(phase * 1.65f));
    }
    float dist_center = fabsf(u - 0.5f) * 2.0f;
    float edge_glow = expf(-(inward * inward) / (2.0f * (5.0f + 4.0f * breath) * (5.0f + 4.0f * breath))) * (0.25f + 0.75f * cut_mask);
    float rim = (1.0f - smoothstep(1.2f, 3.0f, inward)) * cut_mask;
    float ripple_pos = (age_s >= 0.0f) ? fmodf(age_s * 1.25f, 1.6f) : fmodf(phase * 0.26f, 1.4f);
    float ripple = expf(-powf((dist_center - ripple_pos) / 0.34f, 2.0f)) * (1.0f - smoothstep(0.95f, 1.35f, ripple_pos));

    float a_wash = outline_only ? 0.0f : ((0.14f + 0.26f * breath) * depth_boost);
    float a_edge = (0.36f + 0.42f * breath) * edge_glow + (outline_only ? 0.88f : 0.56f) * rim * breath;
    float a_rip  = outline_only ? (0.18f * ripple * edge_glow) : (0.28f * ripple);
    alpha = clampf((a_wash + a_edge * (outline_only ? 0.92f : 0.72f) + a_rip) * border_fade * env * intensity, 0.0f, 0.95f);
    final_c = rgb_lerp(c, c_hi, clampf(rim * 0.55f + ripple * 0.45f, 0.0f, 0.85f));
  } else if (anim == ANIM_STRETCH) {
    float cyc = 0.5f - 0.5f * cosf(phase * 1.45f);
    float half_span = lerpf(0.10f, 0.52f, powf(cyc, 0.72f));
    float dx = fabsf(u - 0.5f);
    float bar = 1.0f - smoothstep(half_span - 0.08f, half_span + 0.08f, dx);
    float tip = expf(-powf((dx - half_span) / 0.075f, 2.0f));
    float rim = (1.0f - smoothstep(1.0f, 3.0f, inward)) * bar * cut_mask;
    float halo = expf(-(inward * inward) / (2.0f * (outline_only ? 6.5f * 6.5f : 8.5f * 8.5f))) * bar * (0.25f + 0.75f * cut_mask);
    float center_band = outline_only ? 0.0f : (expf(-powf((v - 0.5f) / 0.44f, 2.0f)) * bar);

    float cm_u = 1.0f;
    Rgb cs = sample_agent_color(cols, n_cols, seg_count, color_mode, u - phase * 0.08f, depth, &cm_u);
    final_c = rgb_lerp(cs, rgb_lighten(cs, 0.48f), clampf(tip * 0.65f + rim * 0.55f, 0.0f, 0.90f));
    alpha = clampf((0.24f * center_band + 0.55f * halo + 0.85f * rim + (outline_only ? 0.25f * tip * halo : 0.28f * tip)) * border_fade * depth_boost * env * intensity, 0.0f, 0.95f);
  } else if (anim == ANIM_OCEAN_WAVE) {
    float amp = lerpf(0.84f, 1.18f, depth);
    float theta = u * TAU_F;
    float w1 = 0.54f + 0.21f * amp * sinf(theta * 1.35f - phase * 1.15f)
                     + 0.08f * amp * sinf(theta * 2.70f - phase * 1.85f + 0.9f);
    float w2 = 0.44f + 0.22f * amp * sinf(theta * 1.80f - phase * 1.55f + 2.1f)
                     + 0.07f * amp * cosf(theta * 3.10f - phase * 0.95f);
    float w3 = 0.34f + 0.18f * amp * sinf(theta * 2.45f - phase * 2.10f + 4.0f);
    float edge = smoothstep(0.0f, 0.10f, u) * smoothstep(0.0f, 0.10f, 1.0f - u);
    float vig = 0.74f + 0.26f * edge;

    float fill1 = 1.0f - smoothstep(w1 - 0.34f, w1 + 0.26f, v);
    float fill2 = 1.0f - smoothstep(w2 - 0.30f, w2 + 0.24f, v);
    float ridge = expf(-powf((v - w2) / 0.20f, 2.0f)) * 0.65f
                + expf(-powf((v - w3) / 0.16f, 2.0f)) * 0.45f;
    float shimmer = 0.5f + 0.5f * sinf(u * 4.8f - phase * 1.3f);

    float cm_u = 1.0f;
    Rgb base_c = sample_agent_color(cols, n_cols, seg_count, color_mode, u - phase * 0.06f, depth, &cm_u);
    Rgb deep_c = rgb_darken(base_c, lerpf(0.15f, 0.50f, depth));
    Rgb top_c  = rgb_lighten(base_c, lerpf(0.34f, 0.16f, depth));

    float a_base = lerpf(0.20f, 0.62f, depth) * (0.48f + 0.52f * fill1) * vig;
    float a_mid  = lerpf(0.30f, 0.52f, depth) * fill2 * (0.65f + 0.35f * shimmer) * vig;
    float a_top  = lerpf(0.22f, 0.34f, depth) * ridge * (0.55f + 0.45f * shimmer) * vig;
    /* Also honor cuts along the rim if a split mode is chosen */
    float rim_cut = (color_mode == COLOR_SPLITS || color_mode == COLOR_MONO_SPLITS || color_mode == COLOR_SPLITS_GRADIENT)
        ? (0.30f + 0.70f * cut_mask) : 1.0f;

    final_c = rgb_lerp(deep_c, base_c, clampf(fill2, 0.0f, 1.0f));
    final_c = rgb_lerp(final_c, top_c, clampf(ridge * 0.8f, 0.0f, 0.85f));
    alpha = clampf((a_base + a_mid * 0.65f + a_top * 0.55f) * rim_cut * env * intensity, 0.0f, 0.94f);
  } else if (anim == ANIM_STATIC_OUTLINE) {
    float rim = (1.0f - smoothstep(1.3f, 2.8f, inward)) * cut_mask;
    float halo = expf(-(inward * inward) / (2.0f * 5.2f * 5.2f)) * lerpf(0.28f, 0.48f, depth) * (0.15f + 0.85f * cut_mask);
    float wash = outline_only ? 0.0f : lerpf(0.04f, 0.12f, depth);
    final_c = rgb_lerp(c, rgb_lighten(c, 0.30f), rim * 0.5f);
    alpha = clampf((wash + halo + rim * 0.90f) * border_fade * env * intensity, 0.0f, 0.95f);
  } else if (anim == ANIM_ORBIT_COMET) {
    float head1 = fmodf(phase * 0.22f, 1.0f);
    float head2 = fmodf(head1 + 0.5f, 1.0f);
    float d1 = fmodf(head1 - s + 1.0f, 1.0f);
    float d2 = fmodf(head2 - s + 1.0f, 1.0f);
    float tail1 = expf(-d1 * 7.5f) * smoothstep(0.0f, 0.018f, 1.0f - d1);
    float tail2 = expf(-d2 * 7.5f) * smoothstep(0.0f, 0.018f, 1.0f - d2);
    float comet = clampf(tail1 + tail2 * 0.85f, 0.0f, 1.15f);

    float rim = (1.0f - smoothstep(1.4f, 3.0f, inward)) * (0.22f + 0.85f * comet) * cut_mask;
    float halo = expf(-(inward * inward) / (2.0f * (outline_only ? 6.2f * 6.2f : 7.8f * 7.8f))) * (0.14f + 0.72f * comet) * (0.20f + 0.80f * cut_mask);
    float base_wash = outline_only ? 0.0f : (0.05f * depth_boost);
    final_c = rgb_lerp(c, c_hi, clampf(comet * 0.75f, 0.0f, 0.90f));
    alpha = clampf((rim + halo * 0.78f + base_wash) * border_fade * env * intensity, 0.0f, 0.96f);
  } else if (anim == ANIM_AURORA_SWEEP) {
    float sweep = fmodf(phase * 0.24f, 1.4f) - 0.2f;
    float diag = u + (v - 0.5f) * 0.24f;
    float band1 = expf(-powf((diag - sweep) / 0.18f, 2.0f));
    float band2 = expf(-powf((diag - (sweep - 0.55f)) / 0.24f, 2.0f)) * 0.55f;
    float band = clampf(band1 + band2, 0.0f, 1.0f);
    float rim = (1.0f - smoothstep(1.2f, 2.8f, inward)) * (0.30f + 0.65f * band) * cut_mask;
    float halo = outline_only ? (expf(-(inward * inward) / (2.0f * 6.2f * 6.2f)) * (0.20f + 0.65f * band) * (0.20f + 0.80f * cut_mask)) : 0.0f;
    float cm_u = 1.0f;
    Rgb cs = sample_agent_color(cols, n_cols, seg_count, color_mode, u - phase * 0.09f, depth, &cm_u);
    final_c = rgb_lerp(cs, rgb_lighten(cs, 0.42f), band * 0.58f);
    alpha = outline_only
        ? clampf((0.72f * halo + 0.88f * rim) * border_fade * depth_boost * env * intensity, 0.0f, 0.94f)
        : clampf((0.08f + 0.56f * band + 0.58f * rim) * depth_boost * env * intensity, 0.0f, 0.94f);
  } else if (anim == ANIM_WAVY_LINE || anim == ANIM_WAVY_STATIC) {
    /* Classic old-Google / Material You crisp squiggly wave line along the pill floor */
    float y_px = (float)y;
    float u_line = clampf((u - 0.045f) / 0.91f, 0.0f, 1.0f);
    float end_fade = smoothstep(0.025f, 0.095f, u) * smoothstep(0.025f, 0.095f, 1.0f - u);
    float amp_taper = smoothstep(0.04f, 0.15f, u) * smoothstep(0.04f, 0.15f, 1.0f - u);

    float cycles = 6.5f;
    float k_px = (TAU_F * cycles) / ((float)(sf->w - 1) * 0.91f);
    float ph = (anim == ANIM_WAVY_STATIC) ? 0.4f : (phase * 2.35f);
    float amp = lerpf(2.35f, 3.25f, depth) * amp_taper;
    float y_base = sf->ybot[x] - 4.7f;
    float arg = u_line * TAU_F * cycles - ph;
    float y_curve = y_base + amp * sinf(arg);
    float slope = amp * k_px * cosf(arg);

    float core = 0.0f, halo = 0.0f;
    eval_curve_stroke(y_px, y_curve, slope, lerpf(1.35f, 1.75f, depth), lerpf(4.4f, 6.8f, depth), &core, &halo);

    /* Subtle floor reflection glow beneath the wavy stroke */
    float below = smoothstep(y_curve - 1.5f, y_curve + 3.5f, y_px) * expf(-fabsf(y_px - y_curve) / 6.5f);
    float l_cut = 1.0f;
    Rgb lc;
    if (anim != ANIM_WAVY_STATIC && (color_mode == COLOR_GRADIENT || color_mode == COLOR_SMOOTH_GRADIENT)) {
      lc = sample_agent_color(cols, n_cols, seg_count, color_mode, u_line - phase * 0.055f, depth, &l_cut);
    } else {
      lc = sample_line_color(cols, n_cols, seg_count, color_mode, u_line, depth, &l_cut);
    }
    Rgb lc_hi = rgb_lighten(lc, 0.52f);

    float crest_spark = (anim == ANIM_WAVY_STATIC) ? 0.35f : (0.35f + 0.65f * (0.5f + 0.5f * sinf(arg + 0.6f)));
    float a_core = core * (0.86f + 0.14f * crest_spark) * l_cut;
    float a_halo = halo * lerpf(0.42f, 0.64f, depth) * (0.18f + 0.82f * l_cut);
    float a_floor = below * lerpf(0.14f, 0.28f, depth) * (0.25f + 0.75f * l_cut);

    final_c = rgb_lerp(lc, lc_hi, clampf(core * 0.68f, 0.0f, 0.88f));
    alpha = clampf((a_floor + a_halo * 0.76f + a_core * 0.98f) * end_fade * env * intensity, 0.0f, 0.97f);
  } else if (anim == ANIM_WAVY_VOICE) {
    /* Classic Google Assistant multi-harmonic luminous voice wave ribbon */
    float y_px = (float)y;
    float u_line = clampf((u - 0.04f) / 0.92f, 0.0f, 1.0f);
    float end_fade = smoothstep(0.02f, 0.09f, u) * smoothstep(0.02f, 0.09f, 1.0f - u);
    float bell = powf(fmaxf(0.0f, sinf(u_line * PI_F)), 1.25f);
    float cadence = 0.62f + 0.38f * (0.5f + 0.5f * sinf(phase * 1.45f) * cosf(phase * 0.82f + 0.5f));
    float y_base = sf->ybot[x] - 5.3f;
    float inv_span = 1.0f / ((float)(sf->w - 1) * 0.92f);

    /* Wave 1: Primary bright Google voice wave */
    float f1 = 3.2f;
    float a1 = lerpf(3.2f, 4.4f, depth) * bell * cadence;
    float p1 = u_line * TAU_F * f1 - phase * 2.55f;
    float y1 = y_base + a1 * sinf(p1);
    float s1 = a1 * (TAU_F * f1 * inv_span) * cosf(p1);
    float c1 = 0.0f, h1 = 0.0f;
    eval_curve_stroke(y_px, y1, s1, 1.40f, lerpf(4.8f, 7.2f, depth), &c1, &h1);

    /* Wave 2: Opposing secondary translucent harmonic ribbon */
    float f2 = 4.6f;
    float a2 = lerpf(2.3f, 3.3f, depth) * bell * (0.65f + 0.35f * cosf(phase * 1.15f));
    float p2 = u_line * TAU_F * f2 + phase * 1.95f + 1.3f;
    float y2 = y_base + a2 * sinf(p2);
    float s2 = a2 * (TAU_F * f2 * inv_span) * cosf(p2);
    float c2 = 0.0f, h2 = 0.0f;
    eval_curve_stroke(y_px, y2, s2, 1.10f, 4.2f, &c2, &h2);

    /* Wave 3: Subtle wide low-frequency envelope wave */
    float f3 = 2.0f;
    float a3 = lerpf(1.7f, 2.5f, depth) * bell;
    float p3 = u_line * TAU_F * f3 - phase * 1.35f + 2.4f;
    float y3 = y_base + a3 * cosf(p3);
    float s3 = -a3 * (TAU_F * f3 * inv_span) * sinf(p3);
    float c3 = 0.0f, h3 = 0.0f;
    eval_curve_stroke(y_px, y3, s3, 0.95f, 3.8f, &c3, &h3);

    float l_cut = 1.0f;
    Rgb lc = sample_line_color(cols, n_cols, seg_count, color_mode, u_line, depth, &l_cut);
    Rgb lc_hi = rgb_lighten(lc, 0.56f);

    float strokes = clampf(c1 * 0.96f + c2 * 0.54f + c3 * 0.36f, 0.0f, 1.0f) * l_cut;
    float halos = clampf(h1 * 0.58f + h2 * 0.30f + h3 * 0.22f, 0.0f, 0.85f) * (0.18f + 0.82f * l_cut);
    float floor_wash = smoothstep(y_base - 4.0f, y_base + 5.0f, y_px) * lerpf(0.10f, 0.22f, depth) * bell * (0.25f + 0.75f * l_cut);

    final_c = rgb_lerp(lc, lc_hi, clampf(c1 * 0.65f + c2 * 0.25f, 0.0f, 0.90f));
    alpha = clampf((floor_wash + halos * 0.74f + strokes) * end_fade * env * intensity, 0.0f, 0.97f);
  } else if (anim == ANIM_WAVY_PULSE) {
    /* Classic Google wavy line whose wave amplitude & luminance breathe in rhythm */
    float y_px = (float)y;
    float u_line = clampf((u - 0.045f) / 0.91f, 0.0f, 1.0f);
    float end_fade = smoothstep(0.025f, 0.095f, u) * smoothstep(0.025f, 0.095f, 1.0f - u);
    float amp_taper = smoothstep(0.04f, 0.15f, u) * smoothstep(0.04f, 0.15f, 1.0f - u);

    float breath;
    if (age_s >= 0.0f && age_s < 2.8f) {
      float b1 = expf(-age_s * 1.15f) * (0.5f + 0.5f * cosf((age_s - 0.22f) * 5.0f));
      breath = clampf(0.28f + 0.72f * b1, 0.22f, 1.0f);
    } else {
      breath = 0.20f + 0.80f * (0.5f + 0.5f * sinf(phase * 1.75f));
    }

    float dist_center = fabsf(u_line - 0.5f) * 2.0f;
    float ripple_pos = (age_s >= 0.0f) ? fmodf(age_s * 1.35f, 1.5f) : fmodf(phase * 0.30f, 1.4f);
    float ripple = expf(-powf((dist_center - ripple_pos) / 0.28f, 2.0f)) * (1.0f - smoothstep(0.92f, 1.32f, ripple_pos));

    float cycles = 6.0f;
    float k_px = (TAU_F * cycles) / ((float)(sf->w - 1) * 0.91f);
    float amp = lerpf(0.55f, lerpf(2.8f, 3.8f, depth), breath) * amp_taper;
    float y_base = sf->ybot[x] - 4.8f;
    float arg = u_line * TAU_F * cycles - phase * 1.15f;
    float y_curve = y_base + amp * sinf(arg);
    float slope = amp * k_px * cosf(arg);

    float core = 0.0f, halo = 0.0f;
    eval_curve_stroke(y_px, y_curve, slope, lerpf(1.20f, 1.95f, breath), lerpf(3.6f, 8.2f, breath), &core, &halo);

    float l_cut = 1.0f;
    Rgb lc = sample_line_color(cols, n_cols, seg_count, color_mode, u_line, depth, &l_cut);
    Rgb lc_hi = rgb_lighten(lc, 0.58f);

    float a_core = core * (0.58f + 0.42f * breath + 0.26f * ripple) * l_cut;
    float a_halo = halo * (0.30f + 0.52f * breath + 0.25f * ripple) * (0.18f + 0.82f * l_cut);
    final_c = rgb_lerp(lc, lc_hi, clampf(core * (0.45f + 0.35f * breath) + ripple * 0.40f, 0.0f, 0.92f));
    alpha = clampf((a_halo * 0.72f + a_core) * end_fade * env * intensity, 0.0f, 0.97f);
  } else if (anim == ANIM_WAVY_STRETCH) {
    /* Elastic center-outward stretching classic Google wavy bar with luminous tips */
    float y_px = (float)y;
    float u_line = clampf((u - 0.04f) / 0.92f, 0.0f, 1.0f);
    float cyc = 0.5f - 0.5f * cosf(phase * 1.50f);
    float half_span = lerpf(0.08f, 0.485f, powf(cyc, 0.72f));
    float dx = fabsf(u_line - 0.5f);
    float bar_mask = 1.0f - smoothstep(half_span - 0.045f, half_span + 0.025f, dx);
    float tip = expf(-powf((dx - half_span) / 0.045f, 2.0f));
    float amp_taper = bar_mask * smoothstep(0.02f, 0.12f, half_span - dx + 0.04f);

    float cycles = 11.0f;
    float k_px = (TAU_F * cycles) / ((float)(sf->w - 1) * 0.92f);
    float amp = lerpf(2.2f, 3.2f, depth) * (0.45f + 0.55f * cyc) * amp_taper;
    float y_base = sf->ybot[x] - 4.8f;
    float arg = dx * TAU_F * cycles - phase * 2.75f;
    float sgn = (u_line >= 0.5f) ? 1.0f : -1.0f;
    float y_curve = y_base + amp * sinf(arg);
    float slope = sgn * amp * k_px * cosf(arg);

    float core = 0.0f, halo = 0.0f;
    eval_curve_stroke(y_px, y_curve, slope, lerpf(1.35f, 1.85f, depth), lerpf(4.6f, 7.6f, depth), &core, &halo);

    float l_cut = 1.0f;
    Rgb lc = sample_line_color(cols, n_cols, seg_count, color_mode, u_line, depth, &l_cut);
    Rgb lc_hi = rgb_lighten(lc, 0.58f);

    float tip_glow = expf(-powf((y_px - y_base) / 4.2f, 2.0f)) * tip;
    float a_core = core * bar_mask * l_cut;
    float a_halo = halo * bar_mask * lerpf(0.45f, 0.68f, depth) * (0.20f + 0.80f * l_cut);
    final_c = rgb_lerp(lc, lc_hi, clampf(core * 0.60f + tip * 0.65f, 0.0f, 0.94f));
    alpha = clampf((a_halo * 0.78f + a_core * 0.98f + tip_glow * 0.55f) * env * intensity, 0.0f, 0.97f);
  } else if (anim == ANIM_GEMINI_GLOW) {
    /* A wide bloom that leans on the bottom edge and swells as two slow waves pass each other. */
    float swell = 0.5f + 0.28f * sinf(s * TAU_F - phase * 0.85f) + 0.22f * sinf(s * TAU_F * 2.0f + phase * 0.60f + 1.2f);
    float lean = outline_only ? 1.0f : lerpf(1.0f, 0.35f, smoothstep(0.15f, 0.95f, v));
    float reach = (outline_only ? 7.0f : lerpf(9.0f, 13.0f, depth)) * (0.45f + 0.85f * swell) * lean;
    float bloom = expf(-(inward * inward) / (2.0f * reach * reach));
    float rim = (1.0f - smoothstep(0.6f, 2.2f, inward)) * (0.35f + 0.65f * swell) * lean;
    float cm_g = 1.0f;
    Rgb cg = sample_agent_color(cols, n_cols, seg_count, COLOR_SMOOTH_GRADIENT, s - phase * 0.055f, depth, &cm_g);
    final_c = rgb_lerp(cg, rgb_lighten(cg, 0.45f), clampf(rim * 0.55f + bloom * swell * 0.22f, 0.0f, 0.8f));
    alpha = clampf((bloom * (0.42f + 0.42f * swell) + rim * 0.55f) * border_fade * env * intensity, 0.0f, 0.95f);
  } else if (anim == ANIM_SIRI_GLOW) {
    /* A crisp bright rim over two blurs; the colors stream both ways so they never look like a
     * ring that simply turns. */
    float flow = 0.10f * sinf(s * TAU_F * 2.0f + phase * 0.55f) + 0.06f * sinf(s * TAU_F * 3.0f - phase * 0.95f);
    float cm_g = 1.0f;
    Rgb cg = sample_agent_color(cols, n_cols, seg_count, COLOR_SMOOTH_GRADIENT, s - phase * 0.075f + flow, depth, &cm_g);
    float beat = 0.80f + 0.20f * sinf(s * TAU_F * 2.0f - phase * 1.55f);
    float rim = 1.0f - smoothstep(0.9f, 2.5f, inward);
    float near = expf(-(inward * inward) / (2.0f * 3.6f * 3.6f));
    float far_w = (outline_only ? 7.5f : 10.0f) * (0.85f + 0.25f * beat);
    float far = expf(-(inward * inward) / (2.0f * far_w * far_w));
    final_c = rgb_lerp(cg, rgb_lighten(cg, 0.62f), clampf(rim * 0.60f, 0.0f, 0.9f));
    alpha = clampf((rim * 0.90f + near * 0.42f * beat + far * 0.26f * beat) * border_fade * env * intensity, 0.0f, 0.96f);
  } else if (anim == ANIM_BOUNCING_DOTS || anim == ANIM_VOICE_BARS || anim == ANIM_SIRI_WAVE) {
    /* Drawn in screen pixels: the buffer is stretched to the pill's width. */
    const float sx = (pill_w > 20.0f ? pill_w : 160.0f) / (float)sf->w;
    const float px = ((float)x - (float)(sf->w - 1) * 0.5f) * sx; /* from the middle */
    const float py = (float)y;
    const float half_w = (float)sf->w * 0.5f * sx;
    const int count = n_cols > 1 ? n_cols : 4;
    if (anim == ANIM_BOUNCING_DOTS) {
      const float gap = 11.0f;
      float best = 0.0f;
      for (int i = 0; i < count; ++i) {
        const float cx = ((float)i - (float)(count - 1) * 0.5f) * gap;
        const float hop = powf(fmaxf(0.0f, sinf(phase * 1.9f - (float)i * 0.75f)), 1.5f);
        const float d = hypotf(px - cx, py - ((float)sf->h - 6.0f - 5.0f * hop));
        const float a = fmaxf((1.0f - smoothstep(2.2f, 3.2f, d)) * 0.97f, expf(-(d * d) / (2.0f * 5.0f * 5.0f)) * 0.40f);
        if (a > best) {
          best = a;
          final_c = rgb_lerp(cols[i % n_cols], rgb_lighten(cols[i % n_cols], 0.35f), hop * 0.5f);
        }
      }
      alpha = clampf(best * env * intensity, 0.0f, 0.97f);
    } else if (anim == ANIM_VOICE_BARS) {
      const float gap = 7.0f;
      const float i = floorf(px / gap + 0.5f);
      const float edge = 1.0f - smoothstep(half_w - 26.0f, half_w - 14.0f, fabsf(i * gap));
      const float voice = 0.5f + 0.5f * sinf(phase * 1.25f) * cosf(phase * 0.53f + 0.8f);
      const float wob = 0.5f + 0.27f * sinf(i * 1.9f + phase * 2.9f) + 0.23f * sinf(i * 0.83f - phase * 2.1f);
      const float hgt = 2.0f + (4.0f + 13.0f * (0.35f + 0.65f * voice)) * wob * edge;
      const float dx = fabsf(px - i * gap);
      const float base = (float)sf->h - 4.0f;
      const float dy = fmaxf(fmaxf(py - base, (base - hgt) - py), 0.0f);
      const float d = hypotf(dx, dy);
      float cm_u = 1.0f;
      Rgb cb = sample_line_color(cols, n_cols, seg_count, color_mode, u, depth, &cm_u);
      float bar = 1.0f - smoothstep(1.0f, 2.0f, d);
      float glow = expf(-(d * d) / (2.0f * 1.8f * 1.8f)) * 0.30f;
      final_c = rgb_lerp(cb, rgb_lighten(cb, 0.35f), bar * 0.35f);
      alpha = clampf((bar * 0.86f + glow * (1.0f - bar)) * edge * env * intensity, 0.0f, 0.92f);
    } else {
      const float mid = (float)(sf->h - 1) * 0.5f;
      const float t = clampf(px / fmaxf(half_w - 6.0f, 1.0f), -1.0f, 1.0f);
      Rgb sum = { 0.0f, 0.0f, 0.0f };
      float cover = 0.0f, total = 0.0f;
      for (int i = 0; i < count; ++i) {
        /* Each color is one lobe wandering along the line and swelling at its own pace. */
        const float f = (float)i;
        const float at = 0.62f * sinf(phase * (0.31f + 0.07f * f) + f * 2.1f);
        const float wide = 0.34f + 0.10f * sinf(f * 1.7f + phase * 0.23f);
        const float lobe = expf(-powf((t - at) / wide, 2.0f)) * (1.0f - t * t);
        const float swing = 0.35f + 0.65f * fabsf(sinf(phase * (0.95f + 0.13f * f) + f * 1.3f));
        const float a = fmaxf(0.4f, 15.0f * lobe * swing);
        const float fill = 1.0f - smoothstep(a - 1.6f, a + 0.8f, fabsf(py - mid));
        const float w = fill * lobe;
        const Rgb ci = cols[i % n_cols];
        sum.r += ci.r * w; sum.g += ci.g * w; sum.b += ci.b * w;
        total += w;
        cover = 1.0f - (1.0f - cover) * (1.0f - 0.58f * fill * smoothstep(0.02f, 0.25f, lobe));
      }
      const float line = (1.0f - smoothstep(0.4f, 1.3f, fabsf(py - mid))) * (1.0f - t * t) * 0.55f;
      if (total > 0.001f) final_c = (Rgb){ sum.r / total, sum.g / total, sum.b / total };
      final_c = rgb_lerp(final_c, rgb_lighten(final_c, 0.6f), clampf(line + (total - 1.0f) * 0.35f, 0.0f, 0.7f));
      alpha = clampf(fmaxf(cover, line) * env * intensity, 0.0f, 0.90f);
    }
  } else if (anim == ANIM_PLAYER_WAVE) {
    float pa = 0.0f;
    eval_player_wave(cols, n_cols, seg_count, color_mode, depth, phase,
                     s * sf->perim_total, inward, sf->perim_total, sf->corner_w[idx], outline_only, &final_c, &pa);
    alpha = clampf(pa * border_fade * env * intensity, 0.0f, 0.97f);
  } else if (anim == ANIM_WIGGLY_OUTLINE) {
    float wa = 0.0f;
    eval_wiggly_outline(cols, n_cols, seg_count, color_mode, env, depth, phase,
                        s * sf->perim_total, inward, sf->perim_total, sf->corner_w[idx], outline_only, &final_c, &wa);
    alpha = clampf(wa * border_fade * env * intensity, 0.0f, 0.97f);
  } else {
    /* ANIM_WAVY_OUTLINE: Crisp glowing squiggly/wavy outline flowing 360° around the pill/menu */
    float cycles = outline_only ? floorf(sf->perim_total / 34.0f + 0.5f) : 16.0f;
    float amp = (outline_only ? lerpf(1.45f, 1.95f, depth) * lerpf(1.0f, 0.45f, sf->corner_w[idx]) : lerpf(1.65f, 2.25f, depth));
    float arg = s * TAU_F * cycles - (static_wavy_outline ? 0.0f : (phase * 1.75f));
    float target_in = (outline_only ? 4.2f : 3.1f) + amp * sinf(arg);
    float slope_s = amp * (TAU_F * cycles / sf->perim_total) * cosf(arg);
    float d_perp = fabsf(inward - target_in) / sqrtf(1.0f + slope_s * slope_s);

    float core = (1.0f - smoothstep(0.65f, 1.65f, d_perp)) * cut_mask;
    float halo_w = lerpf(3.4f, 5.4f, depth);
    float halo = expf(-(d_perp * d_perp) / (2.0f * halo_w * halo_w)) * (0.18f + 0.82f * cut_mask);
    float edge_wash = outline_only ? 0.0f : (expf(-inward / 7.5f) * lerpf(0.05f, 0.14f, depth) * cut_mask);

    final_c = rgb_lerp(c, rgb_lighten(c, 0.50f), clampf(core * 0.68f, 0.0f, 0.88f));
    alpha = clampf((edge_wash + halo * lerpf(0.45f, 0.68f, depth) + core * 0.96f) * border_fade * env * intensity, 0.0f, 0.96f);
  }

  if (!dark_mode) {
    alpha *= 0.88f;
  }

  *out_pr = final_c.r * alpha;
  *out_pg = final_c.g * alpha;
  *out_pb = final_c.b * alpha;
  *out_a  = alpha;
}

typedef struct {
  float phase[N_LAYERS]; /* each layer runs at its own speed */
  float env[N_LAYERS];
  float depth;
  float finish_age;
} Frame;

static inline void shade_pixel(
    const Surface *sf, uint8_t *dst, const PillState *st, int segs, const Frame *fr, int x, int y
) {
  float pr = 0.0f, pg = 0.0f, pb = 0.0f, pa = 0.0f;
  float shown = 0.0f; /* strongest layer that draws anything */

  for (int i = 0; i < N_LAYERS; ++i) {
    const Layer *l = &st->layers[i];
    const float env = fr->env[i];
    if (env <= 0.002f || l->anim == ANIM_NONE) continue;
    if (env > shown) shown = env;
    const bool work = (i == LAYER_WORK);
    const Rgb *cols = work ? st->work_colors : (i == LAYER_INPUT ? &st->input_color : &st->finish_color);
    float r, g, b, a;
    eval_layer(
        sf, l->anim, cols, work ? st->n_colors : 1, work ? segs : 1, work ? st->color_mode : COLOR_MONO,
        env, work ? fr->depth : 0.55f, fr->phase[i], i == LAYER_FINISH ? fr->finish_age : -1.0f,
        l->intensity, st->dark_mode, st->pill_w, x, y, &r, &g, &b, &a
    );
    /* A later layer covers the ones below it while it is up. */
    const float keep = 1.0f - clampf(env * 0.93f, 0.0f, 1.0f);
    pr = r + pr * keep;
    pg = g + pg * keep;
    pb = b + pb * keep;
    pa = clampf(a + pa * keep, 0.0f, work ? 1.0f : 0.96f);
  }

  /* Panel outlines keep a quiet 1px rim while nothing animates, like the idle pill's border, so
   * that border also grows into the panel's; the moving outline fades over it when it starts. */
  if (sf->outline_only) {
    const float idle = 1.0f - clampf(shown, 0.0f, 1.0f);
    const float ra = idle * (st->dark_mode ? 0.16f : 0.14f)
        * (1.0f - smoothstep(0.6f, 1.6f, sf->inward[(size_t)y * (size_t)sf->w + (size_t)x]));
    if (ra > 0.002f) {
      const float c = st->dark_mode ? ra : 0.0f;
      pr += c * (1.0f - pa);
      pg += c * (1.0f - pa);
      pb += c * (1.0f - pa);
      pa += ra * (1.0f - pa);
    }
  }

  uint8_t out_r = 0, out_g = 0, out_b = 0, out_a = 0;
  if (pa > 0.002f) {
    float inv_a = 1.0f / fmaxf(pa, 0.002f);
    out_r = (uint8_t)(clampf(pr * inv_a, 0.0f, 1.0f) * 255.0f + 0.5f);
    out_g = (uint8_t)(clampf(pg * inv_a, 0.0f, 1.0f) * 255.0f + 0.5f);
    out_b = (uint8_t)(clampf(pb * inv_a, 0.0f, 1.0f) * 255.0f + 0.5f);
    out_a = (uint8_t)(clampf(pa, 0.0f, 1.0f) * 255.0f + 0.5f);
  }
  uint8_t *px = dst + ((size_t)y * (size_t)sf->w + (size_t)x) * 4U;
  px[0] = out_r;
  px[1] = out_g;
  px[2] = out_b;
  px[3] = out_a;
}

static void render_surface(const Surface *sf, uint8_t *dst, const PillState *st, const Frame *fr) {
  /* One section per agent, or per color when the colors do not come from the agents. */
  int segs = st->active_count > st->n_colors ? st->active_count : st->n_colors;
  if (segs < 1) segs = 1;
  if (sf->outline_only && sf->active_idx != NULL) {
    const int W = sf->w;
    for (int i = 0; i < sf->active_count; ++i) {
      int idx = sf->active_idx[i];
      int y = idx / W;
      int x = idx - y * W;
      shade_pixel(sf, dst, st, segs, fr, x, y);
    }
    return;
  }
  for (int y = 0; y < sf->h; ++y) {
    for (int x = 0; x < sf->w; ++x) {
      shade_pixel(sf, dst, st, segs, fr, x, y);
    }
  }
}

static void clear_surface_buf(const Surface *sf, uint8_t *dst) {
  if (sf->outline_only && sf->active_idx != NULL) {
    uint32_t *px = (uint32_t *)dst;
    for (int i = 0; i < sf->active_count; ++i) {
      px[sf->active_idx[i]] = 0U;
    }
    return;
  }
  memset(dst, 0, sf->bytes);
}

static void drop_client(Client *c) {
  if (c->fd >= 0) close(c->fd);
  c->fd = -1;
  c->hello_ok = false;
  c->requested = false;
  c->buffers_sent = false;
  c->next_buf = 0;
  c->settled_frame_sent = false;
  c->served = false;
}

static void handle_client_msg(Surface *sf, Client *c) {
  for (;;) {
    uint8_t msg[16];
    ssize_t n = recv(c->fd, msg, sizeof(msg), MSG_DONTWAIT);
    if (n < 0) {
      if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) return;
      drop_client(c);
      return;
    }
    if (n == 0 || n < 8) {
      drop_client(c);
      return;
    }
    uint32_t kind = read_le32(msg + 0);
    uint32_t arg  = read_le32(msg + 4);
    if (kind == MSG_HELLO) {
      if (arg != 1U) { drop_client(c); return; }
      c->hello_ok = true;
      if (!c->buffers_sent) {
        for (uint32_t i = 0; i < NUM_BUFFERS; ++i) {
          if (!send_buffer_msg(c->fd, i, (uint32_t)sf->w, (uint32_t)sf->h, sf->bufs[i].fd)) {
            drop_client(c);
            return;
          }
        }
        c->buffers_sent = true;
      }
    } else if (kind == MSG_REQUEST) {
      c->requested = true;
    }
  }
}

static int surface_init(Surface *sf, const char *sock_path, int w, int h, float radius, bool outline_only) {
  memset(sf, 0, sizeof(*sf));
  sf->srv_fd = -1;
  for (int i = 0; i < NUM_BUFFERS; ++i) sf->bufs[i].fd = -1;
  for (int i = 0; i < MAX_CLIENTS; ++i) sf->clients[i].fd = -1;

  if (!sock_path || strlen(sock_path) >= sizeof(sf->sock_path)) return -1;
  strcpy(sf->sock_path, sock_path);
  sf->w = w;
  sf->h = h;
  sf->radius = radius;
  sf->outline_only = outline_only;

  if (init_surface_lut(sf) != 0) return -1;
  for (int i = 0; i < NUM_BUFFERS; ++i) {
    if (create_shm_buf(&sf->bufs[i], sf->bytes) != 0) return -1;
  }

  unlink(sock_path);
  int srv = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
  if (srv < 0) return -1;
  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  if (strlen(sock_path) >= sizeof(addr.sun_path)) { close(srv); return -1; }
  strcpy(addr.sun_path, sock_path);
  if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) != 0) { close(srv); return -1; }
  chmod(sock_path, 0600);
  if (listen(srv, 8) != 0) { close(srv); return -1; }

  sf->srv_fd = srv;
  struct stat sb;
  sf->sock_ino = (stat(sock_path, &sb) == 0) ? sb.st_ino : 0;
  return 0;
}

static void surface_cleanup(Surface *sf) {
  for (int i = 0; i < MAX_CLIENTS; ++i) drop_client(&sf->clients[i]);
  if (sf->srv_fd >= 0) close(sf->srv_fd);
  sf->srv_fd = -1;
  struct stat sb;
  if (sf->sock_ino != 0 && stat(sf->sock_path, &sb) == 0 && sb.st_ino == sf->sock_ino) {
    unlink(sf->sock_path);
  }
  for (int i = 0; i < NUM_BUFFERS; ++i) {
    if (sf->bufs[i].ptr) munmap(sf->bufs[i].ptr, sf->bytes);
    if (sf->bufs[i].fd >= 0) close(sf->bufs[i].fd);
  }
  free(sf->inward);
  free(sf->perim);
  free(sf->corner_w);
  free(sf->u);
  free(sf->v);
  free(sf->ybot);
  free(sf->active_idx);
}

int main(int argc, char **argv) {
  if (argc < 3) {
    fprintf(stderr, "usage: %s <socket_path> <state_file> [extra_socket w h r ...]\n", argv[0]);
    return 1;
  }
  const char *sock_path = argv[1];
  const char *state_path = argv[2];

  signal(SIGINT, on_sig);
  signal(SIGTERM, on_sig);
  signal(SIGPIPE, SIG_IGN);

  Surface surfaces[MAX_SURFACES];
  int n_surfaces = 0;

  if (surface_init(&surfaces[0], sock_path, PILL_W, PILL_H, (float)PILL_H * 0.5f, false) != 0) {
    perror("surface_init(pill)");
    surface_cleanup(&surfaces[0]);
    return 1;
  }
  n_surfaces = 1;

  for (int argi = 3; argi + 3 < argc && n_surfaces < MAX_SURFACES; argi += 4) {
    if (argv[argi][0] == '\0') {
      continue;
    }
    int mw = atoi(argv[argi + 1]);
    int mh = atoi(argv[argi + 2]);
    float mr = strtof(argv[argi + 3], NULL);
    if (mw >= 40 && mw <= 1200 && mh >= 40 && mh <= 1200) {
      if (surface_init(&surfaces[n_surfaces], argv[argi], mw, mh, clampf(mr, 0.0f, 64.0f), true) == 0) {
        n_surfaces++;
      } else {
        surface_cleanup(&surfaces[n_surfaces]);
      }
    }
  }

  double last_sock_check_t = now_sec();

  PillState state = {
    .active_count = 0, .needs_input = 0, .pulse_seq = 0, .pulse_hold_s = 9.0f,
    .dark_mode = 1,
    .layers = { { ANIM_WAVE_AROUND, 1.0f, 1.0f }, { ANIM_PULSE, 1.0f, 1.0f }, { ANIM_PULSE, 1.0f, 1.0f } },
    .color_mode = COLOR_SMOOTH_GRADIENT,
    .input_color = { 1.0f, 0.62f, 0.04f },
    .finish_color = { 0.19f, 0.82f, 0.35f },
    .n_colors = 1,
    .work_colors = { { 0.26f, 0.52f, 0.96f } },
  };
  struct timespec last_mt = { 0, 0 };
  bool state_dirty = true;
  read_state_file(state_path, &state, &last_mt, &state_dirty);

  uint64_t seen_pulse_seq = state.pulse_seq;
  double pulse_start_t = -1000.0;
  float pulse_end = 0.0f; /* pulse age at which it is over */
  float work_env = state.active_count > 0 ? 1.0f : 0.0f;
  float input_env = state.needs_input > 0 ? 1.0f : 0.0f;
  float smooth_depth = state.active_count > 0 ? clampf((float)(state.active_count - 1) / 4.0f, 0.0f, 1.0f) : 0.0f;
  float phase[N_LAYERS] = { 0.0f, 0.0f, 0.0f };
  double prev_t = now_sec();
  double last_frame_t = 0.0;

  printf("ready\n");
  fflush(stdout);

  while (!g_stop) {
    bool file_changed = false;
    read_state_file(state_path, &state, &last_mt, &file_changed);
    if (file_changed) {
      for (int s = 0; s < n_surfaces; ++s) {
        for (int i = 0; i < MAX_CLIENTS; ++i) surfaces[s].clients[i].settled_frame_sent = false;
      }
    }

    double t = now_sec();
    if (surfaces[0].sock_ino != 0 && (t - last_sock_check_t) >= 1.5) {
      last_sock_check_t = t;
      struct stat cur_sb;
      if (stat(surfaces[0].sock_path, &cur_sb) != 0 || cur_sb.st_ino != surfaces[0].sock_ino) {
        /* A newer instance replaced our socket; exit cleanly without touching it. */
        break;
      }
    }
    float dt = clampf((float)(t - prev_t), 0.001f, 0.1f);
    prev_t = t;

    if (state.pulse_seq != seen_pulse_seq) {
      seen_pulse_seq = state.pulse_seq;
      pulse_start_t = (state.pulse_seq > 0) ? t : -1000.0;
      pulse_end = state.pulse_hold_s;
      for (int s = 0; s < n_surfaces; ++s) {
        for (int i = 0; i < MAX_CLIENTS; ++i) surfaces[s].clients[i].settled_frame_sent = false;
      }
    }

    float target_work = state.active_count > 0 ? 1.0f : 0.0f;
    float target_input = state.needs_input > 0 ? 1.0f : 0.0f;
    float target_depth = state.active_count > 0 ? clampf((float)(state.active_count - 1) / 4.0f, 0.0f, 1.0f) : 0.0f;

    work_env += (target_work - work_env) * (1.0f - expf(-dt / (target_work > work_env ? 0.30f : 0.50f)));
    if (fabsf(target_work - work_env) < 0.003f) work_env = target_work;

    input_env += (target_input - input_env) * (1.0f - expf(-dt / (target_input > input_env ? 0.25f : 0.45f)));
    if (fabsf(target_input - input_env) < 0.003f) input_env = target_input;

    if (state.active_count > 0) {
      smooth_depth += (target_depth - smooth_depth) * (1.0f - expf(-dt / 0.42f));
    }

    float finish_age = (pulse_start_t > 0.0) ? (float)(t - pulse_start_t) : -1.0f;
    float finish_env = 0.0f;
    if (state.pulse_hold_s <= 0.0f) pulse_end = fminf(pulse_end, finish_age + 0.85f);
    /* A message that is held under the pointer lasts longer, or ends soon after it is let go. */
    else if (finish_age < pulse_end) pulse_end = state.pulse_hold_s;
    bool finish_active = (finish_age >= 0.0f && finish_age < pulse_end);
    if (finish_active) {
      finish_env = smoothstep(0.0f, 0.22f, finish_age)
                 * (1.0f - smoothstep(pulse_end - 0.85f, pulse_end, finish_age));
    }

    bool any_visible = (work_env > 0.002f) || (input_env > 0.002f) || finish_active;
    bool transitioning = (work_env != target_work) || (input_env != target_input) || finish_active;
    bool motion_needed = transitioning
        || (work_env > 0.002f && !is_static_anim(state.layers[LAYER_WORK].anim))
        || (input_env > 0.002f && !is_static_anim(state.layers[LAYER_INPUT].anim));

    if (motion_needed) {
      float speed_boost = lerpf(1.0f, 1.32f, smooth_depth);
      for (int i = 0; i < N_LAYERS; ++i) {
        phase[i] += dt * 1.85f * state.layers[i].speed * (i == LAYER_WORK ? speed_boost : 1.0f);
        if (phase[i] > 6283.1853f) phase[i] -= 6283.1853f;
      }
    }

    struct pollfd pfds[MAX_SURFACES * (1 + MAX_CLIENTS)];
    int map_surf[MAX_SURFACES * (1 + MAX_CLIENTS)];
    int map_client[MAX_SURFACES * (1 + MAX_CLIENTS)]; /* -1 = listening socket */
    int nfds = 0;
    int any_ready_client = 0;

    for (int s = 0; s < n_surfaces; ++s) {
      pfds[nfds].fd = surfaces[s].srv_fd;
      pfds[nfds].events = POLLIN;
      map_surf[nfds] = s;
      map_client[nfds] = -1;
      nfds++;
      for (int i = 0; i < MAX_CLIENTS; ++i) {
        Client *c = &surfaces[s].clients[i];
        if (c->fd >= 0) {
          pfds[nfds].fd = c->fd;
          pfds[nfds].events = POLLIN;
          map_surf[nfds] = s;
          map_client[nfds] = i;
          nfds++;
          if (c->hello_ok && c->buffers_sent && c->requested) {
            if (motion_needed || !c->settled_frame_sent) {
              any_ready_client = 1;
            }
          }
        }
      }
    }

    int timeout_ms = 85;
    if (motion_needed && any_ready_client) {
      double since = t - last_frame_t;
      double remain = (1.0 / 50.0) - since;
      timeout_ms = remain > 0.001 ? (int)(remain * 1000.0) : 0;
    } else if (!motion_needed && any_ready_client) {
      timeout_ms = 0;
    }

    int rc = poll(pfds, (nfds_t)nfds, timeout_ms);
    if (rc > 0) {
      for (int p = 0; p < nfds; ++p) {
        if (pfds[p].revents == 0) continue;
        Surface *sf = &surfaces[map_surf[p]];
        int ci = map_client[p];
        if (ci < 0) {
          if (pfds[p].revents & POLLIN) {
            for (;;) {
              int cfd = accept4(sf->srv_fd, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC);
              if (cfd < 0) break;
              int slot = -1;
              for (int i = 0; i < MAX_CLIENTS; ++i) {
                if (sf->clients[i].fd < 0) { slot = i; break; }
              }
              if (slot < 0) {
                close(cfd);
              } else {
                drop_client(&sf->clients[slot]);
                sf->clients[slot].fd = cfd;
              }
            }
          }
        } else if (pfds[p].revents & (POLLIN | POLLHUP | POLLERR)) {
          handle_client_msg(sf, &sf->clients[ci]);
        }
      }
    }

    t = now_sec();
    /* A panel that just opened is mid-animation: its first frame must not wait for the 50 FPS beat. */
    bool unserved = false;
    for (int s = 0; s < n_surfaces; ++s) {
      for (int i = 0; i < MAX_CLIENTS; ++i) {
        const Client *c = &surfaces[s].clients[i];
        if (c->fd >= 0 && c->requested && !c->served) unserved = true;
      }
    }
    if (motion_needed && !unserved && (t - last_frame_t) < (1.0 / 52.0)) continue;

    bool rendered_any = false;
    for (int s = 0; s < n_surfaces; ++s) {
      Surface *sf = &surfaces[s];
      bool need_render = false;
      int chosen_buf = 0;
      for (int i = 0; i < MAX_CLIENTS; ++i) {
        Client *c = &sf->clients[i];
        if (c->fd >= 0 && c->hello_ok && c->buffers_sent && c->requested) {
          if (motion_needed || !c->settled_frame_sent) {
            if (!need_render) chosen_buf = c->next_buf;
            need_render = true;
          }
        }
      }
      if (!need_render) continue;

      if (any_visible || sf->outline_only) {
        const Frame fr = {
          .phase = { phase[0], phase[1], phase[2] },
          .env = { work_env, input_env, finish_env },
          .depth = smooth_depth,
          .finish_age = finish_age,
        };
        render_surface(sf, sf->bufs[chosen_buf].ptr, &state, &fr);
      } else {
        clear_surface_buf(sf, sf->bufs[chosen_buf].ptr);
      }
      rendered_any = true;

      for (int i = 0; i < MAX_CLIENTS; ++i) {
        Client *c = &sf->clients[i];
        if (c->fd >= 0 && c->hello_ok && c->buffers_sent && c->requested) {
          if (!motion_needed && c->settled_frame_sent) continue;
          if (send_frame_msg(c->fd, (uint32_t)chosen_buf)) {
            c->requested = false;
            c->served = true;
            c->next_buf = 1 - chosen_buf;
            c->settled_frame_sent = !motion_needed;
          } else {
            drop_client(c);
          }
        }
      }
    }
    if (rendered_any) {
      last_frame_t = t;
    }
  }

  for (int s = 0; s < n_surfaces; ++s) {
    surface_cleanup(&surfaces[s]);
  }
  return 0;
}
