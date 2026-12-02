// Airlock: the Windows build's live control channel (KLVR_HOST_CONTROL): the parser and the state it steers.
//
// KLVR_HOST_CONTROL names a text file (a Windows path; forward slashes work, such as Z:/Users/... in CrossOver). From
// IVRClientCore::Init to Cleanup the runtime reads it every 20 ms and runs each line appended to it
// (klvr_platform_win32.c), so a game can be steered while it runs: lines already in the file at Init run first, as a
// script. One command a line, words separated by spaces, keywords in any case. A hand is l, left, r, right or both; a
// button is a, b, x, y (x and a are the lower face button, y and b the upper one, on either hand), trigger, grip,
// stick (its click), menu or system. Times are seconds, angles degrees, distances metres; numbers take a '.', never a
// ','.
//
//   press   <hand> <button> [<s>]   pressed for <s> seconds (0.2 if not given), then let go
//   hold    <hand> <button>         pressed until released
//   release <hand> <button|all>     let go of it (trigger and grip: the analog value too; stick: the click and the
//                                   stick's position); "all" is everything on that hand; "release all" both hands
//   touch   <hand> <button> [<s>]   touched without a press, for <s> seconds or until released
//   stick   <hand> <x> <y> [<s>]    the stick pushed to x, y (-1..1, +y forward), for <s> seconds or until the next
//                                   stick line on that hand; "stick <hand> 0 0" lets it go
//   trigger <hand> <value> [<s>]    the trigger pulled to value (0..1; from 0.95 the shim also reports it pressed)
//   grip    <hand> <value> [<s>]    the same for the grip
//   head    [yaw <deg>] [pitch <deg>] [roll <deg>] [pos <x> <y> <z>]
//                                   where the head is in the floor space (yaw + turns left, pitch + looks up, roll +
//                                   tips the top to the left; y = 0 is the floor); dyaw, dpitch, droll and
//                                   dpos <dx> <dy> <dz> change it by that much instead; "head reset" puts it back
//                                   (KLVR_HOST_HEAD, default 0, 1.6, 0 facing -z)
//   hand    <hand> [yaw ...] [pitch ...] [roll ...] [pos ...] (and the d forms), or "hand <hand> reset"
//                                   a controller's grip pose relative to the head: its position in the head's own axes
//                                   (x right, y up, z back: forward is -z), its orientation the head's turned by yaw,
//                                   pitch and roll. It starts (and reset puts it back) a forearm in front of the body,
//                                   at -/+0.2, -0.35, -0.35, pointing where the head points
//   text    <text>                  the answer for the SteamVR keyboard under KLVR_KEYBOARD=1 (or "keyboard 1"): taken
//                                   by the keyboard that is open, else by the next one to open
//   text-cancel                     dismiss the SteamVR keyboard without an answer
//   keyboard off|default|1|launch   KLVR_KEYBOARD from now on, for the next keyboard call (launch: as started)
//   wait    <s>                     the lines after it run <s> seconds later
//   reset                           everything let go, the head and hands back where they started, no keyboard answer
//   mark    <text>                  just a line in klvr.log (a milestone)
//   # ...                           a comment
// A line that starts with '!' runs at once, before anything queued and even during a wait; "!clear" drops the lines
// queued before it, and the wait. At most 128 lines wait in the queue; the rest stay in the file until there is room,
// so a '!' line behind more than 128 waiting ones waits too. The file is only ever appended to: one cut short or
// replaced by another file is read again from its start. A press of a button already pressed starts its time again; there is no let-go
// between the two, so repeated presses need a wait between them. Each line run, each line not understood and each
// timed control that ends is logged with the frame number (WaitGetPoses calls so far) and the time since Init.
#include "klvr_control_win32.h"
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

// ---- words ---------------------------------------------------------------------
typedef struct { const char *p; size_t n; } word;

static int space(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }
static int next_word(const char **s, word *w) {
    while (space(**s)) (*s)++;
    if (!**s) return 0;
    w->p = *s;
    while (**s && !space(**s)) (*s)++;
    w->n = (size_t)(*s - w->p);
    return 1;
}
static char lower(char c) { return c >= 'A' && c <= 'Z' ? (char)(c - 'A' + 'a') : c; }
static int is(word w, const char *kw) {
    size_t n = strlen(kw);
    if (w.n != n) return 0;
    for (size_t i = 0; i < n; i++)
        if (lower(w.p[i]) != kw[i]) return 0;
    return 1;
}
// A plain decimal, whatever the C locale says: [+-]digits[.digits], at most 12 digits.
static int number(word w, double *out) {
    const char *p = w.p, *e = w.p + w.n;
    int neg = 0, digits = 0;
    if (p < e && (*p == '+' || *p == '-')) neg = *p++ == '-';
    double v = 0;
    while (p < e && *p >= '0' && *p <= '9') { v = v * 10 + (*p++ - '0'); digits++; }
    if (p < e && *p == '.') {
        p++;
        double f = 0.1;
        while (p < e && *p >= '0' && *p <= '9') { v += (*p++ - '0') * f; f /= 10; digits++; }
    }
    if (!digits || digits > 12 || p != e) return 0;
    *out = neg ? -v : v;
    return 1;
}
static int hand_of(word w) {
    if (is(w, "l") || is(w, "left")) return 0;
    if (is(w, "r") || is(w, "right")) return 1;
    if (is(w, "both")) return -1;
    return -2;
}
static int button_of(word w) {
    if (is(w, "a") || is(w, "x")) return KCTL_A;
    if (is(w, "b") || is(w, "y")) return KCTL_B;
    if (is(w, "trigger")) return KCTL_TRIGGER;
    if (is(w, "grip")) return KCTL_GRIP;
    if (is(w, "stick") || is(w, "click")) return KCTL_STICK;
    if (is(w, "menu")) return KCTL_MENU;
    if (is(w, "system")) return KCTL_SYSTEM;
    return -1;
}

// ---- the parser ------------------------------------------------------------------
#define FAIL(...) do { if (err && err_size) snprintf(err, err_size, __VA_ARGS__); return -1; } while (0)

// The rest of the line, without the spaces around it, as a command's text.
static int rest(const char *s, char *out, size_t size) {
    while (space(*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && space(s[n - 1])) n--;
    if (n >= size) return -1;
    memcpy(out, s, n);
    out[n] = 0;
    return (int)n;
}

static int pose_parts(const char **s, klvr_ctl_pose_cmd *p, char *err, size_t err_size) {
    static const char *const names[3] = { "yaw", "pitch", "roll" };
    word w;
    int any = 0;
    while (next_word(s, &w)) {
        any = 1;
        if (is(w, "reset")) { p->reset = 1; continue; }
        word k = w;
        int rel = 0;
        if (w.n > 1 && lower(w.p[0]) == 'd') {
            word d = { w.p + 1, w.n - 1 };
            if (is(d, "yaw") || is(d, "pitch") || is(d, "roll") || is(d, "pos")) { k = d; rel = 1; }
        }
        int part = -1;
        for (int i = 0; i < 3; i++)
            if (is(k, names[i])) part = i;
        if (part >= 0) {
            word v;
            double d;
            if (!next_word(s, &v) || !number(v, &d)) FAIL("%.*s needs a number of degrees", (int)w.n, w.p);
            if (fabs(d) > 3600) FAIL("%.*s %g: more than 3600 degrees", (int)w.n, w.p, d);
            p->ypr[part] = (float)d;
            p->set |= 1u << part;
            if (rel) p->rel |= 1u << part; else p->rel &= ~(1u << part);
        } else if (is(k, "pos")) {
            for (int i = 0; i < 3; i++) {
                word v;
                double d;
                if (!next_word(s, &v) || !number(v, &d)) FAIL("%.*s needs three numbers (x y z, metres)", (int)w.n, w.p);
                if (fabs(d) > 100) FAIL("%.*s: %g is more than 100 m", (int)w.n, w.p, d);
                p->pos[i] = (float)d;
            }
            p->set |= KCTL_POS;
            if (rel) p->rel |= KCTL_POS; else p->rel &= ~(unsigned)KCTL_POS;
        } else {
            FAIL("'%.*s' is not yaw, pitch, roll, pos, dyaw, dpitch, droll, dpos or reset", (int)w.n, w.p);
        }
    }
    if (!any) FAIL("needs yaw, pitch, roll or pos (or dyaw, dpitch, droll, dpos), or reset");
    return 1;
}

// An optional duration as the last word. 1: given; 0: not given; -1: not a duration.
static int duration(const char **s, double *out, char *err, size_t err_size) {
    word w;
    if (!next_word(s, &w)) return 0;
    double d;
    if (!number(w, &d)) FAIL("'%.*s' is not a number of seconds", (int)w.n, w.p);
    if (!(d > 0) || d > 3600) FAIL("%g s: a duration is more than 0 and at most 3600 s", d);
    *out = d;
    return 1;
}
static int at_end(const char **s, char *err, size_t err_size) {
    word w;
    if (next_word(s, &w)) FAIL("unexpected '%.*s'", (int)w.n, w.p);
    return 1;
}

int klvr_ctl_parse(const char *line, klvr_ctl_cmd *out, char *err, size_t err_size) {
    memset(out, 0, sizeof *out);
    out->hand = -1;
    out->button = -1;
    out->seconds = -1;
    out->keyboard = -1;
    if (err && err_size) err[0] = 0;
    const char *s = line;
    while (space(*s)) s++;
    if (*s == '!') {
        out->immediate = 1;
        s++;
    }
    while (space(*s)) s++;
    if (!*s || *s == '#') {
        if (out->immediate) FAIL("nothing after '!'");
        return 0;
    }
    word c, w;
    next_word(&s, &c);
    if (is(c, "press") || is(c, "hold") || is(c, "touch")) {
        int hold = is(c, "hold"), touch = is(c, "touch");
        out->kind = touch ? KCTL_TOUCH : KCTL_PRESS;
        if (!next_word(&s, &w) || (out->hand = hand_of(w)) < -1) FAIL("%.*s needs a hand (l, r or both) first", (int)c.n, c.p);
        if (!next_word(&s, &w) || (out->button = button_of(w)) < 0)
            FAIL("%.*s needs a button (a, b, x, y, trigger, grip, stick, menu or system) after the hand", (int)c.n, c.p);
        if (touch && (out->button == KCTL_MENU || out->button == KCTL_SYSTEM)) FAIL("menu and system cannot be touched");
        if (!hold) {
            int r = duration(&s, &out->seconds, err, err_size);
            if (r < 0) return -1;
            if (!r) out->seconds = touch ? -1 : 0.2;
        }
        return at_end(&s, err, err_size);
    }
    if (is(c, "release")) {
        out->kind = KCTL_RELEASE;
        if (!next_word(&s, &w)) FAIL("release needs a hand and a button, or all");
        if (is(w, "all")) return at_end(&s, err, err_size);
        if ((out->hand = hand_of(w)) < -1) FAIL("release needs a hand (l, r or both) or all first");
        if (!next_word(&s, &w)) FAIL("release needs a button, or all, after the hand");
        if (!is(w, "all") && (out->button = button_of(w)) < 0)
            FAIL("'%.*s' is not a button (a, b, x, y, trigger, grip, stick, menu, system) or all", (int)w.n, w.p);
        return at_end(&s, err, err_size);
    }
    if (is(c, "stick") || is(c, "trigger") || is(c, "grip")) {
        int stick = is(c, "stick");
        out->kind = stick ? KCTL_STICK_SET : is(c, "trigger") ? KCTL_TRIGGER_SET : KCTL_GRIP_SET;
        if (!next_word(&s, &w) || (out->hand = hand_of(w)) < -1) FAIL("%.*s needs a hand (l, r or both) first", (int)c.n, c.p);
        for (int i = 0; i < (stick ? 2 : 1); i++) {
            double d;
            if (!next_word(&s, &w) || !number(w, &d)) {
                if (stick) FAIL("stick needs x and y (-1..1) after the hand");
                FAIL("%.*s needs a value (0..1) after the hand", (int)c.n, c.p);
            }
            if (stick ? fabs(d) > 1 : (d < 0 || d > 1)) FAIL("%g is outside %s", d, stick ? "-1..1" : "0..1");
            out->value[i] = (float)d;
        }
        if (duration(&s, &out->seconds, err, err_size) < 0) return -1;
        return at_end(&s, err, err_size);
    }
    if (is(c, "head")) {
        out->kind = KCTL_HEAD;
        return pose_parts(&s, &out->pose, err, err_size);
    }
    if (is(c, "hand")) {
        out->kind = KCTL_HAND;
        if (!next_word(&s, &w) || (out->hand = hand_of(w)) < -1) FAIL("hand needs a hand (l, r or both) first");
        return pose_parts(&s, &out->pose, err, err_size);
    }
    if (is(c, "text")) {
        out->kind = KCTL_TEXT;
        if (rest(s, out->text, sizeof out->text) < 0) FAIL("the text is longer than %d bytes", KCTL_TEXT_MAX - 1);
        return 1;
    }
    if (is(c, "text-cancel") || is(c, "textcancel")) {
        out->kind = KCTL_TEXT_CANCEL;
        return at_end(&s, err, err_size);
    }
    if (is(c, "keyboard")) {
        out->kind = KCTL_KEYBOARD;
        if (!next_word(&s, &w)) FAIL("keyboard needs off, default, 1 or launch");
        if (is(w, "off") || is(w, "0")) out->keyboard = 0;
        else if (is(w, "1") || is(w, "on")) out->keyboard = 1;
        else if (is(w, "default")) out->keyboard = 2;
        else if (is(w, "launch")) out->keyboard = -1;
        else FAIL("keyboard: '%.*s' is not off, default, 1 or launch", (int)w.n, w.p);
        return at_end(&s, err, err_size);
    }
    if (is(c, "wait")) {
        out->kind = KCTL_WAIT;
        double d;
        if (!next_word(&s, &w) || !number(w, &d)) FAIL("wait needs a number of seconds");
        if (d < 0 || d > 3600) FAIL("wait %g: 0 to 3600 s", d);
        out->seconds = d;
        return at_end(&s, err, err_size);
    }
    if (is(c, "reset")) {
        out->kind = KCTL_RESET;
        return at_end(&s, err, err_size);
    }
    if (is(c, "clear")) {
        out->kind = KCTL_CLEAR;
        if (!out->immediate) FAIL("clear only works as !clear");
        return at_end(&s, err, err_size);
    }
    if (is(c, "mark")) {
        out->kind = KCTL_MARK;
        int n = rest(s, out->text, sizeof out->text);
        if (n < 0) FAIL("the mark is longer than %d bytes", KCTL_TEXT_MAX - 1);
        if (n == 0) FAIL("mark needs some text");
        return 1;
    }
    FAIL("unknown command '%.*s'", (int)c.n, c.p);
}

// ---- what a command says, for the log ------------------------------------------------
static const char *hand_name(int h) { return h < 0 ? "both hands'" : h ? "right" : "left"; }
static const char *button_name(int hand, int b) {
    switch (b) {
    case KCTL_A: return hand == 0 ? "X" : hand == 1 ? "A" : "A/X";
    case KCTL_B: return hand == 0 ? "Y" : hand == 1 ? "B" : "B/Y";
    case KCTL_TRIGGER: return "trigger";
    case KCTL_GRIP: return "grip";
    case KCTL_STICK: return "stick click";
    case KCTL_MENU: return "menu";
    case KCTL_SYSTEM: return "system";
    default: return "?";
    }
}
static void put(char *out, size_t size, size_t *at, const char *fmt, ...) __attribute__((format(printf, 4, 5)));
static void put(char *out, size_t size, size_t *at, const char *fmt, ...) {
    if (*at >= size) return;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(out + *at, size - *at, fmt, ap);
    va_end(ap);
    if (n > 0) *at += (size_t)n < size - *at ? (size_t)n : size - *at - 1;
}
static void pose_words(const klvr_ctl_pose_cmd *p, char *out, size_t size, size_t *at) {
    static const char *const names[3] = { "yaw", "pitch", "roll" };
    if (p->reset) put(out, size, at, " reset");
    for (int i = 0; i < 3; i++)
        if (p->set & (1u << i)) put(out, size, at, p->rel & (1u << i) ? " d%s %+.1f" : " %s %.1f", names[i], p->ypr[i]);
    if (p->set & KCTL_POS)
        put(out, size, at, p->rel & KCTL_POS ? " dpos %+.3f %+.3f %+.3f" : " pos %.3f %.3f %.3f", p->pos[0], p->pos[1],
            p->pos[2]);
}
static void until_words(double s, char *out, size_t size, size_t *at, const char *forever) {
    if (s < 0) put(out, size, at, " %s", forever);
    else put(out, size, at, " for %.2f s", s);
}

void klvr_ctl_describe(const klvr_ctl_cmd *k, char *out, size_t size) {
    size_t at = 0;
    if (!size) return;
    out[0] = 0;
    if (k->immediate) put(out, size, &at, "!");
    switch (k->kind) {
    case KCTL_NONE: put(out, size, &at, "nothing"); break;
    case KCTL_PRESS:
        put(out, size, &at, "%s %s %s", k->seconds < 0 ? "hold" : "press", hand_name(k->hand), button_name(k->hand, k->button));
        if (k->seconds >= 0) until_words(k->seconds, out, size, &at, "");
        else put(out, size, &at, " until released");
        break;
    case KCTL_TOUCH:
        put(out, size, &at, "touch %s %s", hand_name(k->hand), button_name(k->hand, k->button));
        until_words(k->seconds, out, size, &at, "until released");
        break;
    case KCTL_RELEASE:
        if (k->button < 0) put(out, size, &at, "release everything on %s", k->hand < 0 ? "both hands" : k->hand ? "the right hand" : "the left hand");
        else put(out, size, &at, "release %s %s", hand_name(k->hand), button_name(k->hand, k->button));
        break;
    case KCTL_STICK_SET:
        if (k->value[0] == 0 && k->value[1] == 0) put(out, size, &at, "%s stick let go", hand_name(k->hand));
        else {
            put(out, size, &at, "%s stick at (%.2f, %.2f)", hand_name(k->hand), k->value[0], k->value[1]);
            until_words(k->seconds, out, size, &at, "until changed");
        }
        break;
    case KCTL_TRIGGER_SET:
    case KCTL_GRIP_SET:
        put(out, size, &at, "%s %s at %.2f", hand_name(k->hand), k->kind == KCTL_TRIGGER_SET ? "trigger" : "grip", k->value[0]);
        if (k->value[0] > 0) until_words(k->seconds, out, size, &at, "until changed");
        break;
    case KCTL_HEAD: put(out, size, &at, "head"); pose_words(&k->pose, out, size, &at); break;
    case KCTL_HAND:
        put(out, size, &at, "%s hand", k->hand < 0 ? "each" : k->hand ? "right" : "left");
        pose_words(&k->pose, out, size, &at);
        break;
    case KCTL_TEXT: put(out, size, &at, "keyboard answer \"%s\"", k->text); break;
    case KCTL_TEXT_CANCEL: put(out, size, &at, "dismiss the keyboard"); break;
    case KCTL_KEYBOARD:
        put(out, size, &at, "KLVR_KEYBOARD %s from now on",
            k->keyboard == 0 ? "off" : k->keyboard == 1 ? "1 (answers from this file)" : k->keyboard == 2 ? "default" : "as launched");
        break;
    case KCTL_WAIT: put(out, size, &at, "wait %.2f s", k->seconds); break;
    case KCTL_RESET: put(out, size, &at, "reset"); break;
    case KCTL_CLEAR: put(out, size, &at, "clear"); break;
    case KCTL_MARK: put(out, size, &at, "mark: %s", k->text); break;
    }
}

// ---- the state ------------------------------------------------------------------------
static int on(double until, double now) { return until > 0 && now < until; }
static double until_of(double seconds, double now) { return seconds < 0 ? INFINITY : now + seconds; }

static void head_home(klvr_ctl *c) {
    memcpy(c->head_p, c->home_head_p, sizeof c->head_p);
    memcpy(c->head_ypr, c->home_head_ypr, sizeof c->head_ypr);
}
static void hand_home(klvr_ctl *c, int h) {
    c->hand_p[h][0] = h ? 0.2f : -0.2f;
    c->hand_p[h][1] = -0.35f;
    c->hand_p[h][2] = -0.35f;
    memset(c->hand_ypr[h], 0, sizeof c->hand_ypr[h]);
}
static void let_go(klvr_ctl *c, int h) {
    for (int b = 0; b < KCTL_BUTTONS; b++) c->press[h][b] = c->touch[h][b] = 0;
    c->stick_until[h] = c->trigger_until[h] = c->grip_until[h] = 0;
    c->stick[h][0] = c->stick[h][1] = c->trigger[h] = c->grip[h] = 0;
}

void klvr_ctl_init(klvr_ctl *c, const float head_p[3], float head_yaw_deg) {
    memset(c, 0, sizeof *c);
    memcpy(c->home_head_p, head_p, sizeof c->home_head_p);
    c->home_head_ypr[0] = head_yaw_deg;
    head_home(c);
    hand_home(c, 0);
    hand_home(c, 1);
    c->keyboard = -1;
}

size_t klvr_ctl_feed(klvr_ctl *c, const char *bytes, size_t n, int full_read) {
    size_t used = 0;
    if (c->skipping) {
        const char *nl = memchr(bytes, '\n', n);
        if (!nl) return n;
        used = (size_t)(nl - bytes) + 1;
        c->skipping = 0;
        c->lines_seen++;
        if (c->q_count < KCTL_QUEUE) {   // reported when its turn comes
            int slot = (c->q_first + c->q_count++) % KCTL_QUEUE;
            c->line[slot][0] = 0;
            c->number[slot] = c->lines_seen;
            c->too_long[slot] = 1;
        } else {
            c->errors++;
        }
    }
    while (used < n) {
        const char *start = bytes + used, *nl = memchr(start, '\n', n - used);
        if (!nl) {
            if (full_read && used == 0) { c->skipping = 1; return n; }   // longer than any read: dropped to its newline
            break;                                                        // unfinished: the next read has the rest
        }
        size_t len = (size_t)(nl - start);
        const char *s = start, *e = nl;
        while (s < e && space(*s)) s++;
        while (e > s && space(e[-1])) e--;
        if (s == e || *s == '#') {   // blank, or a comment
            c->lines_seen++;
            used += len + 1;
            continue;
        }
        if (c->q_count == KCTL_QUEUE) break;   // full: the rest stays in the file for now
        c->lines_seen++;
        int slot = (c->q_first + c->q_count++) % KCTL_QUEUE;
        size_t keep = (size_t)(e - s);
        c->too_long[slot] = keep >= KCTL_LINE;
        if (keep >= KCTL_LINE) keep = KCTL_LINE - 1;
        memcpy(c->line[slot], s, keep);
        c->line[slot][keep] = 0;
        c->number[slot] = c->lines_seen;
        used += len + 1;
    }
    return used;
}

typedef struct {
    klvr_ctl_log_fn log;
    void *ctx;
    double t;
    uint64_t frame;
} sink;

static void say(const sink *k, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void say(const sink *k, const char *fmt, ...) {
    if (!k->log) return;
    char line[KCTL_LOG_MAX];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(line, sizeof line, fmt, ap);
    va_end(ap);
    k->log(k->ctx, line);
}

static void apply_pose(float p[3], float ypr[3], const float home_p[3], const float home_ypr[3], const klvr_ctl_pose_cmd *k) {
    if (k->reset) {
        memcpy(p, home_p, 3 * sizeof *p);
        memcpy(ypr, home_ypr, 3 * sizeof *ypr);
    }
    for (int i = 0; i < 3; i++) {
        if (!(k->set & (1u << i))) continue;
        float v = k->rel & (1u << i) ? ypr[i] + k->ypr[i] : k->ypr[i];
        v = fmodf(v, 360.0f);   // to (-180, 180]
        if (v > 180) v -= 360;
        if (v <= -180) v += 360;
        ypr[i] = v;
    }
    if (k->set & KCTL_POS)
        for (int i = 0; i < 3; i++) p[i] = k->rel & KCTL_POS ? p[i] + k->pos[i] : k->pos[i];
}

// One command run; its effect said after its own words.
static void run(klvr_ctl *c, const klvr_ctl_cmd *k, double now, const sink *out, const char *head) {
    char words[300];
    klvr_ctl_describe(k, words, sizeof words);
    int h0 = k->hand < 0 ? 0 : k->hand, h1 = k->hand < 0 ? 1 : k->hand;
    switch (k->kind) {
    case KCTL_PRESS:
        for (int h = h0; h <= h1; h++) c->press[h][k->button] = until_of(k->seconds, now);
        break;
    case KCTL_TOUCH:
        for (int h = h0; h <= h1; h++) c->touch[h][k->button] = until_of(k->seconds, now);
        break;
    case KCTL_RELEASE:
        for (int h = h0; h <= h1; h++) {
            if (k->button < 0) { let_go(c, h); continue; }
            c->press[h][k->button] = c->touch[h][k->button] = 0;
            if (k->button == KCTL_TRIGGER) { c->trigger_until[h] = 0; c->trigger[h] = 0; }
            if (k->button == KCTL_GRIP) { c->grip_until[h] = 0; c->grip[h] = 0; }
            if (k->button == KCTL_STICK) { c->stick_until[h] = 0; c->stick[h][0] = c->stick[h][1] = 0; }
        }
        break;
    case KCTL_STICK_SET:
        for (int h = h0; h <= h1; h++) {
            c->stick[h][0] = k->value[0];
            c->stick[h][1] = k->value[1];
            c->stick_until[h] = k->value[0] == 0 && k->value[1] == 0 ? 0 : until_of(k->seconds, now);
        }
        break;
    case KCTL_TRIGGER_SET:
    case KCTL_GRIP_SET:
        for (int h = h0; h <= h1; h++) {
            float *v = k->kind == KCTL_TRIGGER_SET ? &c->trigger[h] : &c->grip[h];
            double *u = k->kind == KCTL_TRIGGER_SET ? &c->trigger_until[h] : &c->grip_until[h];
            *v = k->value[0];
            *u = k->value[0] > 0 ? until_of(k->seconds, now) : 0;
        }
        break;
    case KCTL_HEAD:
        apply_pose(c->head_p, c->head_ypr, c->home_head_p, c->home_head_ypr, &k->pose);
        say(out, "%s%s: the head now at (%.3f, %.3f, %.3f), yaw %.1f pitch %.1f roll %.1f", head, words, c->head_p[0],
            c->head_p[1], c->head_p[2], c->head_ypr[0], c->head_ypr[1], c->head_ypr[2]);
        c->run++;
        return;
    case KCTL_HAND: {
        size_t at = 0;
        char now_at[200];
        now_at[0] = 0;
        for (int h = h0; h <= h1; h++) {
            static const float zero[3] = { 0, 0, 0 };
            float home[3] = { h ? 0.2f : -0.2f, -0.35f, -0.35f };
            apply_pose(c->hand_p[h], c->hand_ypr[h], home, zero, &k->pose);
            put(now_at, sizeof now_at, &at, "%s%s at (%.3f, %.3f, %.3f), yaw %.1f pitch %.1f roll %.1f", at ? "; " : "",
                h ? "right" : "left", c->hand_p[h][0], c->hand_p[h][1], c->hand_p[h][2], c->hand_ypr[h][0],
                c->hand_ypr[h][1], c->hand_ypr[h][2]);
        }
        say(out, "%s%s: relative to the head, %s", head, words, now_at);
        c->run++;
        return;
    }
    case KCTL_TEXT:
        c->text_state = 1;
        snprintf(c->text, sizeof c->text, "%s", k->text);
        break;
    case KCTL_TEXT_CANCEL:
        c->text_state = -1;
        c->text[0] = 0;
        break;
    case KCTL_KEYBOARD: c->keyboard = k->keyboard; break;
    case KCTL_RESET:
        let_go(c, 0);
        let_go(c, 1);
        head_home(c);
        hand_home(c, 0);
        hand_home(c, 1);
        c->text_state = 0;
        c->text[0] = 0;
        break;
    case KCTL_MARK:
    case KCTL_NONE:
    case KCTL_WAIT:
    case KCTL_CLEAR: break;
    }
    say(out, "%s%s", head, words);
    c->run++;
}

static void pop(klvr_ctl *c) {
    c->q_first = (c->q_first + 1) % KCTL_QUEUE;
    c->q_count--;
}

// The line in queue slot `slot`, parsed and run (or reported). Returns its parsed kind, or KCTL_NONE.
static klvr_ctl_kind take_line(klvr_ctl *c, int slot, double now, const sink *out, klvr_ctl_cmd *k) {
    char head[96], err[200];
    snprintf(head, sizeof head, "control #%u, frame %llu, t %.2f s: ", c->number[slot], (unsigned long long)out->frame, out->t);
    if (c->too_long[slot]) {
        say(out, "%serror: line longer than %d bytes, not run", head, KCTL_LINE - 1);
        c->errors++;
        return KCTL_NONE;
    }
    int r = klvr_ctl_parse(c->line[slot], k, err, sizeof err);
    if (r < 0) {
        say(out, "%serror: %s, in \"%s\"", head, err, c->line[slot]);
        c->errors++;
        return KCTL_NONE;
    }
    if (r == 0) return KCTL_NONE;
    if (k->kind == KCTL_WAIT && !k->immediate) return KCTL_WAIT;   // the queue runs it
    if (k->kind == KCTL_WAIT) {
        say(out, "%serror: a wait cannot run at once (!wait); nothing done", head);
        c->errors++;
        return KCTL_NONE;
    }
    if (k->kind == KCTL_CLEAR) return KCTL_CLEAR;   // the queue does it
    run(c, k, now, out, head);
    return k->kind;
}

static void expire(klvr_ctl *c, double now, const sink *out) {
    for (int h = 0; h < 2; h++) {
        for (int b = 0; b < KCTL_BUTTONS; b++) {
            if (c->press[h][b] > 0 && !on(c->press[h][b], now)) {
                c->press[h][b] = 0;
                say(out, "control: %s %s let go (its time is up), frame %llu, t %.2f s", hand_name(h), button_name(h, b),
                    (unsigned long long)out->frame, out->t);
            }
            if (c->touch[h][b] > 0 && !on(c->touch[h][b], now)) {
                c->touch[h][b] = 0;
                say(out, "control: %s %s no longer touched (its time is up), frame %llu, t %.2f s", hand_name(h),
                    button_name(h, b), (unsigned long long)out->frame, out->t);
            }
        }
        if (c->stick_until[h] > 0 && !on(c->stick_until[h], now)) {
            c->stick_until[h] = 0;
            c->stick[h][0] = c->stick[h][1] = 0;
            say(out, "control: %s stick let go (its time is up), frame %llu, t %.2f s", hand_name(h),
                (unsigned long long)out->frame, out->t);
        }
        if (c->trigger_until[h] > 0 && !on(c->trigger_until[h], now)) {
            c->trigger_until[h] = 0;
            c->trigger[h] = 0;
            say(out, "control: %s trigger let go (its time is up), frame %llu, t %.2f s", hand_name(h),
                (unsigned long long)out->frame, out->t);
        }
        if (c->grip_until[h] > 0 && !on(c->grip_until[h], now)) {
            c->grip_until[h] = 0;
            c->grip[h] = 0;
            say(out, "control: %s grip let go (its time is up), frame %llu, t %.2f s", hand_name(h),
                (unsigned long long)out->frame, out->t);
        }
    }
}

void klvr_ctl_step(klvr_ctl *c, double now, double t, uint64_t frame, klvr_ctl_log_fn log, void *ctx) {
    sink out = { log, ctx, t, frame };
    klvr_ctl_cmd k;
    // '!' lines first, wherever they are in the queue, in order; the others keep their order.
    int kept = 0, n = c->q_count;
    for (int i = 0; i < n; i++) {
        int slot = (c->q_first + i) % KCTL_QUEUE;
        const char *l = c->line[slot];
        while (space(*l)) l++;
        if (*l == '!' && !c->too_long[slot]) {
            if (take_line(c, slot, now, &out, &k) == KCTL_CLEAR) {
                say(&out, "control #%u, frame %llu, t %.2f s: !clear: %d queued line%s dropped%s", c->number[slot],
                    (unsigned long long)frame, t, kept, kept == 1 ? "" : "s", c->waiting ? ", and the wait" : "");
                kept = 0;
                c->waiting = 0;
                c->run++;
            }
            continue;
        }
        int to = (c->q_first + kept) % KCTL_QUEUE;
        if (to != slot) {
            memcpy(c->line[to], c->line[slot], sizeof c->line[to]);
            c->number[to] = c->number[slot];
            c->too_long[to] = c->too_long[slot];
        }
        kept++;
    }
    c->q_count = kept;
    // Then the queue in order, until a wait holds it.
    while (c->q_count > 0) {
        int slot = c->q_first;
        if (c->waiting) {
            if (now < c->wait_until) break;
            c->waiting = 0;
            pop(c);   // the wait itself
            continue;
        }
        if (take_line(c, slot, now, &out, &k) == KCTL_WAIT) {
            c->waiting = 1;
            c->wait_until = now + k.seconds;
            say(&out, "control #%u, frame %llu, t %.2f s: wait %.2f s (the next line runs at t %.2f s or later)",
                c->number[slot], (unsigned long long)frame, t, k.seconds, t + k.seconds);
            c->run++;
            continue;   // a wait of 0 s ends at once
        }
        pop(c);
    }
    expire(c, now, &out);
}

void klvr_ctl_controller(const klvr_ctl *c, int hand, double now, klvr_controller *out) {
    static const uint32_t press_bit[KCTL_BUTTONS] = { KLVR_BTN_FACE_LOWER, KLVR_BTN_FACE_UPPER, KLVR_BTN_TRIGGER,
                                                      KLVR_BTN_GRIP, KLVR_BTN_STICK, KLVR_BTN_MENU, KLVR_BTN_SYSTEM };
    static const uint32_t touch_bit[KCTL_BUTTONS] = { KLVR_TOUCH_FACE_LOWER, KLVR_TOUCH_FACE_UPPER, KLVR_TOUCH_TRIGGER,
                                                      KLVR_TOUCH_GRIP, KLVR_TOUCH_STICK, 0, 0 };
    int h = hand ? 1 : 0;
    for (int b = 0; b < KCTL_BUTTONS; b++) {
        if (on(c->press[h][b], now)) { out->buttons |= press_bit[b]; out->touches |= touch_bit[b]; }
        if (on(c->touch[h][b], now)) out->touches |= touch_bit[b];
    }
    if (on(c->trigger_until[h], now)) {
        if (c->trigger[h] > out->trigger) out->trigger = c->trigger[h];
        out->touches |= KLVR_TOUCH_TRIGGER;
    }
    if (on(c->press[h][KCTL_TRIGGER], now)) out->trigger = 1;
    if (on(c->grip_until[h], now)) {
        if (c->grip[h] > out->grip) out->grip = c->grip[h];
        out->touches |= KLVR_TOUCH_GRIP;
    }
    if (on(c->press[h][KCTL_GRIP], now)) out->grip = 1;
    if (on(c->stick_until[h], now)) {
        out->stick[0] = c->stick[h][0];
        out->stick[1] = c->stick[h][1];
        out->touches |= KLVR_TOUCH_STICK;
    }
}

// ---- poses -------------------------------------------------------------------------------
static void qmul(const float a[4], const float b[4], float o[4]) {
    float x = a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1];
    float y = a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0];
    float z = a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3];
    float w = a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2];
    o[0] = x; o[1] = y; o[2] = z; o[3] = w;
}
static void qrot(const float q[4], const float v[3], float o[3]) {
    // v + 2 w (u x v) + 2 u x (u x v), u = q.xyz
    float ux = q[0], uy = q[1], uz = q[2], w = q[3];
    float tx = 2 * (uy * v[2] - uz * v[1]), ty = 2 * (uz * v[0] - ux * v[2]), tz = 2 * (ux * v[1] - uy * v[0]);
    o[0] = v[0] + w * tx + (uy * tz - uz * ty);
    o[1] = v[1] + w * ty + (uz * tx - ux * tz);
    o[2] = v[2] + w * tz + (ux * ty - uy * tx);
}
// Yaw about +y, then pitch about the turned +x, then roll about the turned +z.
static void qypr(const float ypr[3], float q[4]) {
    const float half = 3.14159265f / 360;
    float y = ypr[0] * half, p = ypr[1] * half, r = ypr[2] * half;
    float qy[4] = { 0, sinf(y), 0, cosf(y) }, qx[4] = { sinf(p), 0, 0, cosf(p) }, qz[4] = { 0, 0, sinf(r), cosf(r) };
    float t[4];
    qmul(qy, qx, t);
    qmul(t, qz, q);
}

void klvr_ctl_head(const klvr_ctl *c, klvr_pose *out) {
    memcpy(out->p, c->head_p, sizeof out->p);
    qypr(c->head_ypr, out->q);
}

void klvr_ctl_hand(const klvr_ctl *c, int hand, klvr_pose *out) {
    int h = hand ? 1 : 0;
    klvr_pose head;
    klvr_ctl_head(c, &head);
    float o[3], q[4];
    qrot(head.q, c->hand_p[h], o);
    for (int i = 0; i < 3; i++) out->p[i] = head.p[i] + o[i];
    qypr(c->hand_ypr[h], q);
    qmul(head.q, q, out->q);
}

int klvr_ctl_text_take(klvr_ctl *c, char *out, size_t size) {
    int s = c->text_state;
    if (!s) return 0;
    c->text_state = 0;
    if (out && size) {
        size_t n = s > 0 ? strlen(c->text) : 0;
        if (n >= size) {   // cut on a character: drop the one the cut would split
            n = size - 1;
            while (n > 0 && ((unsigned char)c->text[n] & 0xC0) == 0x80) n--;
        }
        memcpy(out, c->text, n);
        out[n] = 0;
    }
    return s > 0 ? 1 : -1;
}
