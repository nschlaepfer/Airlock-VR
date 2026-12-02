// The SteamVR hand skeleton, retargeted from optical joints when available,
// with a PSVR2 Sense/controller curl fallback.
//
// Alyx draws its hands from IVRInput's skeletal actions: 31 bones per hand,
// in SteamVR's bone frames. Getting those frames wrong by an axis is not a
// subtle error, so the reference poses are Valve's own data (see
// tools/gen_hand_poses.py) rather than something derived here, and a live pose
// is a per-finger blend between Valve's open hand and Valve's fist.
//
// The Sense controllers report thumb, index and middle-finger contact and the
// trigger's travel, so the blend weights are an estimate — the same kind
// SteamVR itself makes for Oculus Touch ("partial" skeletal tracking).
#include "klvr_internal.h"
#include "klvr_skeleton.h"
#include <cmath>
#include <algorithm>

namespace klvr {
namespace {
#include "generated/klvr_hand_ref.inc"

const char *const kBoneNames[kBoneCount] = {
    "Root", "Wrist",
    "Thumb0", "Thumb1", "Thumb2", "Thumb3",
    "IndexFinger0", "IndexFinger1", "IndexFinger2", "IndexFinger3", "IndexFinger4",
    "MiddleFinger0", "MiddleFinger1", "MiddleFinger2", "MiddleFinger3", "MiddleFinger4",
    "RingFinger0", "RingFinger1", "RingFinger2", "RingFinger3", "RingFinger4",
    "PinkyFinger0", "PinkyFinger1", "PinkyFinger2", "PinkyFinger3", "PinkyFinger4",
    "Aux_Thumb", "Aux_IndexFinger", "Aux_MiddleFinger", "Aux_RingFinger", "Aux_PinkyFinger",
};

// Aux bones hang off the root: checked against the reference data, where each
// sits beside its finger's last joint only when read relative to the root.
const int8_t kParent[kBoneCount] = {
    -1, 0,
    1, 2, 3, 4,
    1, 6, 7, 8, 9,
    1, 11, 12, 13, 14,
    1, 16, 17, 18, 19,
    1, 21, 22, 23, 24,
    0, 0, 0, 0, 0,
};

// Which finger (0 thumb .. 4 pinky) moves each bone; -1 for root and wrist.
int finger_of(int bone) {
    if (bone >= 2 && bone <= 5) return 0;
    if (bone >= 6 && bone <= 25) return 1 + (bone - 6) / 5;
    if (bone >= 26) return bone - 26;
    return -1;
}

vr::VRBoneTransform_t bone(const float r[7]) {
    vr::VRBoneTransform_t b;
    b.position = { { r[0], r[1], r[2], 1.0f } };
    b.orientation = { r[6], r[3], r[4], r[5] };   // HmdQuaternionf_t is w, x, y, z
    return b;
}

Quat q_of(const vr::VRBoneTransform_t &b) { return { b.orientation.x, b.orientation.y, b.orientation.z, b.orientation.w }; }
Vec3 p_of(const vr::VRBoneTransform_t &b) { return { b.position.v[0], b.position.v[1], b.position.v[2] }; }
vr::VRBoneTransform_t make(Vec3 p, Quat q) {
    vr::VRBoneTransform_t b;
    b.position = { { p.x, p.y, p.z, 1.0f } };
    b.orientation = { q.w, q.x, q.y, q.z };
    return b;
}
} // namespace

const char *skel_bone_name(int i) { return i >= 0 && i < kBoneCount ? kBoneNames[i] : nullptr; }
int skel_parent(int i) { return i >= 0 && i < kBoneCount ? kParent[i] : -1; }

// How far toward Valve's full fist a curl of 1 goes while the hand is holding
// a controller. SteamVR ships a separate "grip limit" reference pose for this;
// the Unity plugin does not include it, so it is approximated as a fraction of
// the fist. KLVR_GRIP_LIMIT tunes it on device.
static float grip_limit() {
    static float v = env_float("KLVR_GRIP_LIMIT", 0.8f);
    return v;
}

void skel_reference(int hand, vr::EVRSkeletalReferencePose which, vr::VRBoneTransform_t out[kBoneCount]) {
    hand = hand ? 1 : 0;
    if (which == vr::VRSkeletalReferencePose_GripLimit) {
        float c[5] = { 1, 1, 1, 1, 1 };
        skel_pose(hand, c, vr::VRSkeletalMotionRange_WithController, out);
        return;
    }
    const float (*t)[7] = which == vr::VRSkeletalReferencePose_Fist ? kRefFist[hand]
                        : which == vr::VRSkeletalReferencePose_OpenHand ? kRefOpen[hand]
                        : kRefBind[hand];
    for (int i = 0; i < kBoneCount; i++) out[i] = bone(t[i]);
}

void skel_pose(int hand, const float curl[5], vr::EVRSkeletalMotionRange range, vr::VRBoneTransform_t out[kBoneCount]) {
    hand = hand ? 1 : 0;
    float limit = range == vr::VRSkeletalMotionRange_WithController ? grip_limit() : 1.0f;
    for (int i = 0; i < kBoneCount; i++) {
        vr::VRBoneTransform_t a = bone(kRefOpen[hand][i]), b = bone(kRefFist[hand][i]);
        int f = finger_of(i);
        float t = f < 0 ? 0.0f : std::fmin(std::fmax(curl[f], 0.0f), 1.0f) * limit;
        out[i] = make(vlerp(p_of(a), p_of(b), t), qslerp(q_of(a), q_of(b), t));
    }
}

void skel_to_model(const vr::VRBoneTransform_t parent[kBoneCount], vr::VRBoneTransform_t model[kBoneCount]) {
    Pose m[kBoneCount];
    for (int i = 0; i < kBoneCount; i++) {
        Pose local = { p_of(parent[i]), q_of(parent[i]) };
        m[i] = kParent[i] < 0 ? local : pmul(m[kParent[i]], local);
        model[i] = make(m[i].p, m[i].q);
    }
}

namespace {
float dot(Vec3 a, Vec3 b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
Vec3 cross(Vec3 a, Vec3 b) { return {a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x}; }
float length(Vec3 v) { return std::sqrt(dot(v,v)); }
Vec3 unit(Vec3 v) { float n=length(v); return n > 1e-6f ? vscale(v,1/n) : Vec3{0,0,0}; }
bool finite(Vec3 p) { return std::isfinite(p.x) && std::isfinite(p.y) && std::isfinite(p.z); }
bool palm_basis(const Vec3 *p, Quat &q,int first,int last,int middle) {
    Vec3 center=middle<0?vscale(vadd(p[first],p[last]),0.5f):p[middle];
    Vec3 x=vsub(p[first],p[last]), y=vsub(center,p[1]);
    if (length(x)<0.008f || length(x)>0.25f || length(y)<0.02f || length(y)>0.25f) return false;
    x=unit(x); y=vsub(y,vscale(x,dot(x,y)));
    if (length(y)<0.01f) return false;
    y=unit(y); Vec3 z=cross(x,y);
    vr::HmdMatrix34_t m={{{x.x,y.x,z.x,0},{x.y,y.y,z.y,0},{x.z,y.z,z.z,0}}};
    q=from_mat34(m).q;
    return true;
}
Quat swing(Vec3 from, Vec3 to) {
    from=unit(from); to=unit(to); float d=std::clamp(dot(from,to),-1.0f,1.0f);
    if (d < -0.9999f) {
        Vec3 axis=cross(from,std::fabs(from.x)<0.8f ? Vec3{1,0,0}:Vec3{0,1,0});
        return qfrom_axis_angle(unit(axis),3.14159265359f);
    }
    Vec3 a=cross(from,to); return qnormalize({a.x,a.y,a.z,1+d});
}
const int starts[5]={2,6,11,16,21};
const int tips[5]={5,10,15,20,25};
struct Calibration {
    bool ready=false;
    unsigned samples=0;
    double start=0,last=0;
    Quat basis[26]={};
};
std::mutex calibration_mutex;
Calibration calibration[2];
struct JointHistory { Pose relative[26]={}; double seen[26]={}; uint32_t valid=0; double time=0; };
std::mutex history_mutex;
JointHistory history[2];
bool tracked_finger(const klvr_hand_skeleton &s,int f) {
    for(int i=starts[f];i<=tips[f];i++) {
        if(!(s.valid&(1u<<i))) return false;
        Vec3 p={s.joint[i].p[0],s.joint[i].p[1],s.joint[i].p[2]};
        if(!finite(p)) return false;
        if(i>starts[f]) {
            Vec3 a={s.joint[i-1].p[0],s.joint[i-1].p[1],s.joint[i-1].p[2]};
            float n=length(vsub(p,a)); if(n<0.001f || n>0.15f) return false;
        }
    }
    return true;
}
}

bool skel_tracked(int hand,const klvr_hand_skeleton &input,const klvr_pose &raw,
                  const float fallback_curl[5],vr::VRBoneTransform_t out[kBoneCount]) {
    if(!(input.valid&(1u<<1))) return false;
    klvr_hand_skeleton s=input;
    {
        std::lock_guard<std::mutex> lock(history_mutex);
        JointHistory &h=history[hand?1:0];
        if(s.time<h.time) h=JointHistory{};
        h.time=s.time;
        Pose wrist=to_pose(s.joint[1]),inverse_wrist=pinv(wrist);
        for(int i=1;i<26;i++) {
            if(input.valid&(1u<<i)) {
                h.relative[i]=pmul(inverse_wrist,to_pose(input.joint[i]));
                h.seen[i]=s.time;h.valid|=1u<<i;
            } else if((h.valid&(1u<<i)) && s.time-h.seen[i]<=0.08) {
                Pose held=pmul(wrist,h.relative[i]);
                s.joint[i]={{held.p.x,held.p.y,held.p.z},{held.q.x,held.q.y,held.q.z,held.q.w}};
                s.valid|=1u<<i;
            }
        }
    }
    Pose inv=pinv(to_pose(raw)); Vec3 observed[26]={};
    for(int i=1;i<26;i++) if(s.valid&(1u<<i)) {
        Vec3 p={s.joint[i].p[0],s.joint[i].p[1],s.joint[i].p[2]};
        if(!finite(p)) return false;
        observed[i]=vadd(inv.p,qrot(inv.q,p));
    }
    vr::VRBoneTransform_t ref_parent[kBoneCount],ref[kBoneCount],fallback[kBoneCount];
    skel_reference(hand,vr::VRSkeletalReferencePose_OpenHand,ref_parent);
    skel_to_model(ref_parent,ref);
    skel_pose(hand,fallback_curl,vr::VRSkeletalMotionRange_WithoutController,ref_parent);
    skel_to_model(ref_parent,fallback);
    Vec3 rp[26];for(int i=0;i<26;i++) rp[i]=p_of(ref[i]);
    Quat rotation={0,0,0,1},ref_basis,live_basis;
    int available[4],n=0;
    for(int i:{7,12,17,22}) if(s.valid&(1u<<i)) available[n++]=i;
    bool palm_known=false;
    if(n>=2) {
        int middle=(s.valid&(1u<<12))?12:(n>=3?available[n/2]:-1);
        palm_known=palm_basis(rp,ref_basis,available[0],available[n-1],middle)
            && palm_basis(observed,live_basis,available[0],available[n-1],middle);
        if(palm_known) rotation=qmul(live_basis,qconj(ref_basis));
    }
    if(!palm_known) {
        std::lock_guard<std::mutex> lock(calibration_mutex);
        const Calibration &cal=calibration[hand?1:0];
        if(cal.ready) {
            Quat wrist={s.joint[1].q[0],s.joint[1].q[1],s.joint[1].q[2],s.joint[1].q[3]};
            rotation=qmul(qmul(inv.q,qmul(wrist,cal.basis[1])),qconj(q_of(ref[1])));
        }
    }
    Pose correction={vsub(observed[1],qrot(rotation,rp[1])),rotation};
    Pose model[kBoneCount];model[0]={{0,0,0},{0,0,0,1}};
    for(int i=1;i<kBoneCount;i++) model[i]=pmul(correction,{p_of(fallback[i]),q_of(fallback[i])});
    model[1]={observed[1],qmul(rotation,q_of(ref[1]))};
    for(int f=0;f<5;f++) {
        for(int i=starts[f];i<=tips[f];i++) if(s.valid&(1u<<i)) model[i].p=observed[i];
        for(int i=starts[f];i<tips[f];i++) {
            if(!(s.valid&(1u<<i)) || !(s.valid&(1u<<(i+1)))) continue;
            Vec3 a=qrot(rotation,vsub(rp[i+1],rp[i]));
            Vec3 b=vsub(observed[i+1],observed[i]);
            if(length(b)<0.001f || length(b)>0.15f) continue;
            model[i]={observed[i],qmul(swing(a,b),qmul(rotation,q_of(ref[i])))};
        }
        int tip=tips[f];
        Quat ref_tip_local=qmul(qconj(q_of(ref[tip-1])),q_of(ref[tip]));
        if(s.valid&(1u<<tip)) model[tip]={observed[tip],qmul(model[tip-1].q,ref_tip_local)};
    }
    // Learn the constant ARKit-to-Valve bone bases from a brief open-hand
    // interval. Thereafter retain measured axial rotation too, rather than
    // estimating every bone's roll from the direction to its child.
    {
        std::lock_guard<std::mutex> lock(calibration_mutex);
        Calibration &cal=calibration[hand?1:0];
        if(!cal.ready && s.time!=cal.last) {
            float curl[5]={},splay[4]={};skel_tracked_summary(s,curl,splay);
            // Carried-forward joints are estimates and cannot calibrate a
            // bone basis or promote the advertised tracking level to Full.
            bool neutral=(input.tracked&0x03fffffeu)==0x03fffffeu;
            for(int f=0;f<5;f++) neutral=neutral && tracked_finger(s,f) && curl[f]<0.45f;
            if(!neutral || (cal.samples && (s.time<=cal.last || s.time-cal.last>0.15))) cal=Calibration{};
            if(neutral) {
                if(!cal.samples) cal.start=s.time;
                for(int i=1;i<26;i++) {
                    Quat source={s.joint[i].q[0],s.joint[i].q[1],s.joint[i].q[2],s.joint[i].q[3]};
                    Quat target_world=qmul(to_pose(raw).q,model[i].q);
                    Quat basis=qmul(qconj(source),target_world);
                    cal.basis[i]=cal.samples?qslerp(cal.basis[i],basis,1.0f/(cal.samples+1)):basis;
                }
                cal.samples++;
                cal.ready=cal.samples>=5 && s.time-cal.start>=0.3;
            }
            cal.last=s.time;
        }
        if(cal.ready) for(int i=1;i<26;i++) {
            if(!(s.valid&(1u<<i))) continue;
            Quat source={s.joint[i].q[0],s.joint[i].q[1],s.joint[i].q[2],s.joint[i].q[3]};
            model[i].q=qnormalize(qmul(inv.q,qmul(source,cal.basis[i])));
        }
    }
    for(int f=0;f<5;f++) if(s.valid&(1u<<tips[f])) {
        int tip=tips[f];
        Pose aux_relative=pmul(pinv({p_of(ref[tip]),q_of(ref[tip])}),{p_of(ref[26+f]),q_of(ref[26+f])});
        model[26+f]=pmul(model[tip],aux_relative);
    }
    for(int i=0;i<kBoneCount;i++) {
        Pose local=kParent[i]<0?model[i]:pmul(pinv(model[kParent[i]]),model[i]);
        out[i]=make(local.p,qnormalize(local.q));
    }
    return true;
}

void skel_tracked_summary(const klvr_hand_skeleton &s,float curl[5],float splay[4]) {
    Vec3 direction[5]={}; bool valid[5]={};
    for(int f=0;f<5;f++) {
        valid[f]=tracked_finger(s,f);if(!valid[f]) continue;
        float angles=0;
        auto point=[&](int i){return Vec3{s.joint[i].p[0],s.joint[i].p[1],s.joint[i].p[2]};};
        for(int i=starts[f];i<tips[f]-1;i++) {
            Vec3 a=unit(vsub(point(i+1),point(i))),b=unit(vsub(point(i+2),point(i+1)));
            angles+=std::acos(std::clamp(dot(a,b),-1.0f,1.0f));
        }
        curl[f]=std::clamp(angles/2.5f,0.0f,1.0f);
        direction[f]=unit(vsub(point(starts[f]+1),point(starts[f])));
    }
    // Keep the thumb's existing opposition estimate. The other three gaps
    // articulate at the knuckles, not along the metacarpals inside the palm.
    if(valid[0]&&valid[1])
        splay[0]=std::clamp(std::acos(std::clamp(dot(direction[0],direction[1]),-1.0f,1.0f))/0.6f,0.0f,1.0f);

    Vec3 points[26]={};uint32_t known=0;
    for(int i=1;i<26;i++) if(s.valid&(1u<<i)) {
        points[i]={s.joint[i].p[0],s.joint[i].p[1],s.joint[i].p[2]};
        if(finite(points[i])) known|=1u<<i;
    }
    if(!(known&2u)) return;
    int available[4],count=0;
    for(int i:{7,12,17,22}) if(known&(1u<<i)) available[count++]=i;
    if(count<2) return;
    Quat palm;
    int middle=(known&(1u<<12))?12:(count>=3?available[count/2]:-1);
    if(!palm_basis(points,palm,available[0],available[count-1],middle)) return;
    const Vec3 normal=qrot(palm,{0,0,1});
    bool heading_known[5]={};
    for(int f=1;f<5;f++) {
        int knuckle=starts[f]+1,next=knuckle+1;
        if(!(known&(1u<<knuckle)) || !(known&(1u<<next))) continue;
        Vec3 segment=vsub(points[next],points[knuckle]);
        float n=length(segment);if(n<0.001f || n>0.15f) continue;
        // Remove flexion toward the palm so curling a finger does not count
        // as spreading it sideways. Near-perpendicular or missing segments
        // have no usable lateral heading: retain the caller's fallback.
        Vec3 heading=vsub(segment,vscale(normal,dot(segment,normal)));
        if(length(heading)<0.001f) continue;
        direction[f]=unit(heading);heading_known[f]=true;
    }
    for(int f=1;f<4;f++) if(heading_known[f]&&heading_known[f+1])
        splay[f]=std::clamp(std::acos(std::clamp(dot(direction[f],direction[f+1]),-1.0f,1.0f))/0.6f,0.0f,1.0f);
}

bool skel_tracking_calibrated(int hand) {
    std::lock_guard<std::mutex> lock(calibration_mutex);
    return calibration[hand?1:0].ready;
}

} // namespace klvr
