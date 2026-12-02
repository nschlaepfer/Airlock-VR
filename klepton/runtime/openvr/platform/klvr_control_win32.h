// Airlock: the Windows build's live control channel (KLVR_HOST_CONTROL), its parser and the state it steers.
//
// Plain C with no Windows calls, so the Windows test harness can drive it with its own clock
// (tests/test_win_vrclient.cpp); klvr_platform_win32.c reads the control file, feeds it here and samples the result.
// Built only into the Windows DLL and its test (make win64). The grammar is in klvr_control_win32.c.
#ifndef KLVR_CONTROL_WIN32_H
#define KLVR_CONTROL_WIN32_H
#include <stddef.h>
#include <stdint.h>
#include "../src/klvr_platform.h"

#ifdef __cplusplus
extern "C" {
#endif

enum {
    KCTL_QUEUE = 128,      // lines read and not yet run
    KCTL_LINE = 512,       // longest line, its NUL included
    KCTL_TEXT_MAX = 256,   // longest keyboard answer or mark, its NUL included
    KCTL_LOG_MAX = 768,    // longest log line the state hands out
};

// Buttons by position, the same for either hand: A is A on the right controller and X on the left, B is B or Y.
enum { KCTL_A, KCTL_B, KCTL_TRIGGER, KCTL_GRIP, KCTL_STICK, KCTL_MENU, KCTL_SYSTEM, KCTL_BUTTONS };

typedef enum {
    KCTL_NONE,          // a blank line or a comment
    KCTL_PRESS,         // hand, button, seconds (< 0: held until released)
    KCTL_TOUCH,         // hand, button, seconds (< 0: until released)
    KCTL_RELEASE,       // hand (-1: both), button (-1: everything on that hand)
    KCTL_STICK_SET,     // hand, value = x, y; seconds (< 0: until changed)
    KCTL_TRIGGER_SET,   // hand, value[0]; seconds (< 0: until changed)
    KCTL_GRIP_SET,      // hand, value[0]; seconds (< 0: until changed)
    KCTL_HEAD,          // pose
    KCTL_HAND,          // hand, pose (relative to the head)
    KCTL_TEXT,          // text: the answer for the SteamVR keyboard
    KCTL_TEXT_CANCEL,   // dismiss the SteamVR keyboard
    KCTL_KEYBOARD,      // keyboard: -1 as launched (KLVR_KEYBOARD), 0 off, 1 this channel, 2 default
    KCTL_WAIT,          // seconds: the lines after it run that much later
    KCTL_RESET,         // everything released, the head and hands back where they started
    KCTL_CLEAR,         // only as "!clear": drops the lines still queued, and any wait
    KCTL_MARK,          // text: a line in the log
} klvr_ctl_kind;

enum { KCTL_YAW = 1, KCTL_PITCH = 2, KCTL_ROLL = 4, KCTL_POS = 8 };
typedef struct {
    unsigned set;        // KCTL_YAW...: the parts given
    unsigned rel;        // the parts given as a change (dyaw, dpitch, droll, dpos) rather than a value
    int      reset;      // back where it started
    float    ypr[3];     // degrees: yaw (+ turns left), pitch (+ looks up), roll (+ tips the top to the left)
    float    pos[3];     // metres
} klvr_ctl_pose_cmd;

typedef struct {
    klvr_ctl_kind kind;
    int      immediate;  // the line started with '!': it runs before anything queued, even during a wait
    int      hand;       // 0 left, 1 right, -1 both
    int      button;     // KCTL_A..., -1 all
    double   seconds;    // < 0: until changed
    float    value[2];
    int      keyboard;
    klvr_ctl_pose_cmd pose;
    char     text[KCTL_TEXT_MAX];
} klvr_ctl_cmd;

// One line, without its newline. 1: a command in *out. 0: nothing to do (blank, a comment). -1: not understood, and
// why in err.
int klvr_ctl_parse(const char *line, klvr_ctl_cmd *out, char *err, size_t err_size);

// A command's own words, normalised, for the log ("press right A 0.20 s").
void klvr_ctl_describe(const klvr_ctl_cmd *cmd, char *out, size_t size);

typedef struct {
    // controls, per hand; each is on until its time: 0 off, INFINITY until changed
    double press[2][KCTL_BUTTONS], touch[2][KCTL_BUTTONS];
    double stick_until[2], trigger_until[2], grip_until[2];
    float  stick[2][2], trigger[2], grip[2];
    // the head in floor space, each hand relative to the head; and where they started
    float  head_p[3], head_ypr[3], hand_p[2][3], hand_ypr[2][3];
    float  home_head_p[3], home_head_ypr[3];
    // the SteamVR keyboard: the next answer (1 text, -1 dismiss, 0 none), and the mode the control file set
    int    text_state;
    char   text[KCTL_TEXT_MAX];
    int    keyboard;
    // lines read and not yet run, oldest first
    char     line[KCTL_QUEUE][KCTL_LINE];
    uint32_t number[KCTL_QUEUE];   // the line's number in the file, from 1
    uint8_t  too_long[KCTL_QUEUE];
    int      q_first, q_count;
    uint32_t lines_seen;           // lines read so far, blanks and comments included
    int      skipping;             // inside a line too long for any read: dropped up to its newline
    int      waiting;              // a wait at the head of the queue holds it until wait_until
    double   wait_until;
    uint64_t run, errors;          // commands run, lines not understood
} klvr_ctl;

// Everything off, the head at head_p turned head_yaw_deg, the hands where Klepton's host mode holds them.
void klvr_ctl_init(klvr_ctl *c, const float head_p[3], float head_yaw_deg);

// Bytes read from the control file. Queues each complete line (up to and including its '\n') and returns how many
// bytes it took: an unfinished last line is left for the next read, and so are lines that find the queue full.
// Blank lines and comments are counted but not queued. `full_read` says the caller's buffer was full, so a line with
// no newline in it is longer than any read and is dropped up to its newline (and reported when it ends).
size_t klvr_ctl_feed(klvr_ctl *c, const char *bytes, size_t n, int full_read);

// Runs the queued lines that are due at `now` and ends timed controls whose time is up. Each command run, each line
// not understood and each control that ends is reported through log(ctx, line), with the frame number and the time
// `t` (seconds since IVRClientCore::Init) given here.
typedef void (*klvr_ctl_log_fn)(void *ctx, const char *line);
void klvr_ctl_step(klvr_ctl *c, double now, double t, uint64_t frame, klvr_ctl_log_fn log, void *ctx);

// What the control file holds on one hand at `now`, added to *out: buttons and touches OR'ed in; trigger, grip and
// stick values put in while the control file sets them.
void klvr_ctl_controller(const klvr_ctl *c, int hand, double now, klvr_controller *out);
// The head in floor space, and a hand's grip pose in floor space (the head's pose times the hand's pose relative to
// it).
void klvr_ctl_head(const klvr_ctl *c, klvr_pose *out);
void klvr_ctl_hand(const klvr_ctl *c, int hand, klvr_pose *out);
// The answer for the SteamVR keyboard, if one came: 1 and the text in out (cut to size, on a character), -1 dismiss,
// 0 none yet. Taken once.
int klvr_ctl_text_take(klvr_ctl *c, char *out, size_t size);

#ifdef __cplusplus
}
#endif
#endif
