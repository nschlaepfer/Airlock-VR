// Exercise Swift gesture outputs against the user's actual Alyx action files.
// No game assets are included. This is the scripted null platform, not gameplay.
//
// Airlock (Build 99): optional third and fourth arguments, a bindings file ("-" for none) and a hands profile (the JSON
// tools/gen_hands_profiles.py --json <id> prints). The profile's doors.openvr.controllerType and bindingFile reach the
// shim as KLVR_CONTROLLER_TYPE and KLVR_BINDING_FILE, as the launcher sets them. With a profile the test also writes a
// coverage report: every action of the game's own manifest each gesture row reaches, then the actions no row reaches.
// The Alyx expectations below run without a profile (the two-argument form, unchanged) and with the alyx profile.
// An optional fifth argument is the gun-curl row tests/hand_profile.swift writes for that profile (guncurl-<id>.tsv,
// empty when the profile has no gun curl on the weapon hand): without the optical-fire helper the gun curl is the
// trigger itself, so it must reach what the weapon hand's trigger pinch reaches; with it, it rides the optical bits.
#include "openvr.h"
#include "klvr_platform_null.h"
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <fstream>
#include <map>
#include <regex>
#include <set>
#include <sstream>
#include <string>
#include <vector>

static int passed, failed;
#define CHECK(c) do { if (c) ++passed; else { ++failed; fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#c); } } while(0)

static std::string slurp(const char *path) {
    std::ifstream f(path);
    std::stringstream s; s << f.rdbuf();
    return s.str();
}

// One string-or-null field of a profile; nothing in the profile schema nests a key of the same name.
static bool profile_string(const std::string &json, const char *key, std::string *out) {
    std::smatch m;
    std::regex re(std::string("\"") + key + "\"\\s*:\\s*(null|\"([^\"]*)\")");
    if (!std::regex_search(json, m, re) || m[1] == "null") return false;
    *out = m[2];
    return true;
}

struct ManifestAction { std::string name, type; };

// Every input action of a manifest: the "name" and "type" of each object naming /actions/<set>/in/<action>.
static std::vector<ManifestAction> manifest_actions(const std::string &json) {
    std::vector<ManifestAction> out;
    std::set<std::string> seen;
    std::regex name_re("\"name\"\\s*:\\s*\"(/actions/[^\"/]+/in/[^\"]+)\"", std::regex::icase);
    std::regex type_re("\"type\"\\s*:\\s*\"([A-Za-z0-9_]+)\"");
    for (auto it = std::sregex_iterator(json.begin(), json.end(), name_re); it != std::sregex_iterator(); ++it) {
        size_t at = it->position(0);
        size_t open = json.rfind('{', at), close = json.find('}', at);
        if (open == std::string::npos || close == std::string::npos) continue;
        std::string object = json.substr(open, close - open);
        std::smatch t;
        std::string type = std::regex_search(object, t, type_re) ? std::string(t[1]) : "boolean";
        std::string name = (*it)[1];
        if (seen.insert(name).second) out.push_back({name, type});
    }
    return out;
}

// Buttons and axes; pose, skeleton and vibration actions are not reachable by a gesture's controls.
static bool button_action(const ManifestAction &a) { return a.type == "boolean" || a.type.rfind("vector", 0) == 0; }

static std::string set_of(const std::string &action) { return action.substr(0, action.find("/in/")); }

// One published hand word, as tests/hand_gestures.swift and tests/hand_profile.swift write it.
struct Row { std::string name; int hand; unsigned buttons, touches; float trigger, grip, x, y; };

static bool parse_row(const std::string &line, Row *r) {
    std::istringstream row(line);
    return (bool)(row >> r->name >> r->hand >> r->buttons >> r->touches >> r->trigger >> r->grip >> r->x >> r->y);
}

static void present_row(const Row &r) {
    for (int h=0;h<2;++h) {
        klvr_null.ctl[h] = {}; klvr_null.ctl[h].connected = 1;
        klvr_null.hand[h].valid = 1;
        klvr_null.hand[h].pose = {{h ? .2f : -.2f,1.2f,-.3f},{0,0,0,1}};
    }
    auto &ctl = klvr_null.ctl[r.hand];
    // Same raw-button contract as klvr_platform_klepton.c. The live bridge
    // itself is not linked into this null-platform test.
    if (r.buttons & (r.hand ? 1u : 0x100u)) ctl.buttons |= KLVR_BTN_FACE_LOWER;
    if (r.buttons & (r.hand ? 2u : 0x200u)) ctl.buttons |= KLVR_BTN_FACE_UPPER;
    if (r.buttons & (r.hand ? 4u : 0x400u)) ctl.buttons |= KLVR_BTN_STICK;
    if (!r.hand && (r.buttons & 0x100000u)) ctl.buttons |= KLVR_BTN_MENU;
    if (r.touches & (r.hand ? 4u : 0x400u)) ctl.touches |= KLVR_TOUCH_STICK;
    if (r.grip >= .5f) ctl.buttons |= KLVR_BTN_GRIP;
    ctl.trigger=r.trigger; ctl.grip=r.grip; ctl.stick[0]=r.x; ctl.stick[1]=r.y;
}

static void release_row(const Row &r) {
    auto &ctl = klvr_null.ctl[r.hand];
    ctl.buttons=ctl.touches=0; ctl.trigger=ctl.grip=ctl.stick[0]=ctl.stick[1]=0;
}

int main(int argc, char **argv) {
    if (argc < 3 || argc > 6) {
        fprintf(stderr,"usage: test_hand_bindings <owned actions.json> <gesture-bindings.tsv> [bindings.json|-] [hands profile.json]"
                " [guncurl rows.tsv]\n");
        return 2;
    }
    setenv("KL_ALYX_HANDS_ONLY","1",1);
    std::string profile_id = "alyx", value;
    const bool extended = argc > 3;
    if (argc > 4) {
        std::string profile = slurp(argv[4]);
        CHECK(!profile.empty());
        if (profile_string(profile, "id", &value)) profile_id = value;
        if (profile_string(profile, "controllerType", &value)) setenv("KLVR_CONTROLLER_TYPE", value.c_str(), 1);
        if (profile_string(profile, "bindingFile", &value)) setenv("KLVR_BINDING_FILE", value.c_str(), 1);
    }
    if (argc > 3 && std::string(argv[3]) != "-") setenv("KLVR_BINDING_FILE", argv[3], 1);
    // The Alyx expectations hold for Alyx's own manifest under Alyx's profile (or none: today's form).
    const bool expect_alyx = profile_id == "alyx";
    vr::EVRInitError error;
    vr::VR_InitInternal2(&error, vr::VRApplication_Scene, nullptr);
    CHECK(error == vr::VRInitError_None);
    auto *in = (vr::IVRInput *)vr::VR_GetGenericInterface(vr::IVRInput_Version, &error);
    CHECK(in && error == vr::VRInitError_None);
    if (!in) return 1;
    CHECK(in->SetActionManifestPath(argv[1]) == vr::VRInputError_None);
    std::vector<ManifestAction> actions = extended ? manifest_actions(slurp(argv[1])) : std::vector<ManifestAction>();
    std::map<std::string, std::set<std::string>> reached;   // action -> rows that reached it
    std::map<std::string, std::string> row_hits;             // "name L|R" -> the actions that row reached
    // Coverage: every set active at once, every action read after one row's controls.
    std::vector<vr::VRActiveActionSet_t> sets;
    {
        std::set<std::string> names;
        for (auto &a : actions) names.insert(set_of(a.name));
        for (auto &s : names) {
            vr::VRActiveActionSet_t active{};
            if (in->GetActionSetHandle(s.c_str(), &active.ulActionSet) == vr::VRInputError_None) sets.push_back(active);
        }
    }
    auto measure = [&](const Row &r) {
        present_row(r);
        CHECK(in->UpdateActionState(sets.data(), sizeof sets[0], (uint32_t)sets.size()) == vr::VRInputError_None);
        std::string hit;
        for (auto &a : actions) {
            vr::VRActionHandle_t ah{};
            if (!button_action(a) || in->GetActionHandle(a.name.c_str(), &ah) != vr::VRInputError_None) continue;
            bool on = false;
            if (a.type == "boolean") {
                vr::InputDigitalActionData_t d{};
                on = in->GetDigitalActionData(ah, &d, sizeof d, vr::k_ulInvalidInputValueHandle) == vr::VRInputError_None
                     && d.bActive && d.bState;
            } else if (a.type == "vector1" || a.type == "vector2" || a.type == "vector3") {
                vr::InputAnalogActionData_t d{};
                on = in->GetAnalogActionData(ah, &d, sizeof d, vr::k_ulInvalidInputValueHandle) == vr::VRInputError_None
                     && d.bActive && std::fabs(d.x) + std::fabs(d.y) > 0.5f;
            }
            if (on) { reached[a.name].insert(r.name + (r.hand ? " R" : " L")); hit += " " + a.name; }
        }
        release_row(r);
        CHECK(in->UpdateActionState(sets.data(), sizeof sets[0], (uint32_t)sets.size()) == vr::VRInputError_None);
        return hit;
    };
    std::ifstream rows(argv[2]);
    CHECK(rows.good());
    std::string line;
    int records = 0;
    while (std::getline(rows,line)) {
        Row r;
        if (!parse_row(line, &r)) { CHECK(false); continue; }
        ++records;
        const std::string &name = r.name; const int hand = r.hand;
        if (!actions.empty()) {
            std::string hit = measure(r);
            row_hits[name + (hand ? " R" : " L")] = hit;
            printf("coverage %s %s ->%s\n", name.c_str(), hand ? "R" : "L", hit.empty() ? " (nothing)" : hit.c_str());
        }
        if (!expect_alyx) continue;
        present_row(r);
        std::string set, action;
        if (name=="pinch0") { set=hand ? "weapon" : "interact"; action=hand ? "Fire" : "Use"; }
        else if (name=="pinch1") { set=hand ? "weapon" : "dev"; action=hand ? "Reload" : "ToggleMenu"; }
        else if (name=="pinch2") { set=hand ? "weapon" : "interact"; action=hand ? "EjectClip" : "HealthPen"; }
        else if (name=="pinch3") { set=hand ? "weapon" : "dev"; action=hand ? "ShowInventory" : "ToggleMenu"; }
        else if (name=="grip") { set="interact"; action="Use"; }
        else if (name=="inventory") { set=hand ? "weapon" : "move"; action=hand ? "ShowInventory" : "AdjustHeight"; }
        else if (name=="stick") { set="move"; action=hand ? "TurnRight" : "Teleport"; }
        else if (name=="sticknegative") { set="move"; action=hand ? "TurnLeft" : "Teleport"; }
        else if (name=="stickforward") { set="move"; action=hand ? "WalkMantle" : "Walk"; }
        else if (name=="stickback") { set="move"; action=hand ? "MoveBack" : "Walk"; }
        else continue;
        vr::VRActionSetHandle_t sh{};
        vr::VRActionHandle_t ah{};
        CHECK(in->GetActionSetHandle(("/actions/"+set).c_str(),&sh)==vr::VRInputError_None);
        CHECK(in->GetActionHandle(("/actions/"+set+"/in/"+action).c_str(),&ah)==vr::VRInputError_None);
        vr::VRActiveActionSet_t active{}; active.ulActionSet=sh;
        CHECK(in->UpdateActionState(&active,sizeof active,1)==vr::VRInputError_None);
        vr::InputDigitalActionData_t d{};
        CHECK(in->GetDigitalActionData(ah,&d,sizeof d,vr::k_ulInvalidInputValueHandle)==vr::VRInputError_None);
        if (!d.bActive || !d.bState) fprintf(stderr,"Missing action: %s hand=%d -> %s\n",name.c_str(),hand,action.c_str());
        CHECK(d.bActive && d.bState);
        release_row(r);
        CHECK(in->UpdateActionState(&active,sizeof active,1)==vr::VRInputError_None);
        CHECK(in->GetDigitalActionData(ah,&d,sizeof d,vr::k_ulInvalidInputValueHandle)==vr::VRInputError_None);
        CHECK(!d.bState);
    }
    CHECK(records==20);
    if (argc > 5) {
        // Airlock (Build 99): the profile's gun curl as KleptonControllers publishes it on the weapon hand.
        std::ifstream gun(argv[5]);
        CHECK(gun.good());
        int gun_rows = 0;
        while (std::getline(gun, line)) {
            Row r;
            if (!parse_row(line, &r)) { CHECK(false); continue; }
            ++gun_rows;
            const char *side = r.hand ? "R" : "L";
            const unsigned trigger_bit = r.hand ? 0x04000000u : 0x10000000u, optical_bits = 0x00C00000u;
            if ((r.buttons & optical_bits) == optical_bits) {
                // alyx.opticalFire: the shim hands these bits to the game's Fire action itself (test_shim covers that).
                CHECK(r.trigger == 0 && !(r.buttons & trigger_bit));
                printf("guncurl %s rides the optical-fire bits (alyx.opticalFire), not a Touch binding\n", side);
                continue;
            }
            CHECK(!(r.buttons & optical_bits));
            CHECK(r.trigger >= .75f && (r.buttons & trigger_bit));
            std::string hit = measure(r);
            auto pinch = row_hits.find(std::string("pinch0 ") + side);
            const bool same = pinch != row_hits.end() && hit == pinch->second;
            CHECK(!hit.empty());
            CHECK(same);
            printf("guncurl %s ->%s (%s the trigger pinch's)\n", side, hit.empty() ? " (nothing)" : hit.c_str(),
                   same ? "the same as" : "NOT");
        }
        CHECK(gun_rows <= 1);
    }
    if (!actions.empty()) {
        int buttons = 0, unreached = 0;
        std::string list;
        for (auto &a : actions) {
            if (!button_action(a)) continue;
            ++buttons;
            if (!reached.count(a.name)) { ++unreached; list += " " + a.name; }
        }
        printf("coverage: %d of %d button and axis actions reached by the %d gesture rows (profile %s; %zu pose, "
               "skeleton or haptic actions not counted); unreached:%s\n", buttons - unreached, buttons, records,
               profile_id.c_str(), actions.size() - buttons, list.empty() ? " none" : list.c_str());
        CHECK(buttons > 0);
    }
    fprintf(stderr,"%d actual-binding checks passed, %d failed (scripted input; no game execution)\n",passed,failed);
    return failed ? 1 : 0;
}
