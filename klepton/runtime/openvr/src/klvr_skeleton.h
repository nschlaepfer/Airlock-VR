// The SteamVR hand skeleton. See klvr_skeleton.cpp.
#pragma once
#include "openvr.h"
#include "klvr_platform.h"

namespace klvr {
enum { kBoneCount = 31 };

const char *skel_bone_name(int bone);
int skel_parent(int bone);

// Parent-space transforms.
void skel_reference(int hand, vr::EVRSkeletalReferencePose which, vr::VRBoneTransform_t out[kBoneCount]);
// curl[finger] 0 = open .. 1 = closed; fingers are thumb, index, middle, ring, pinky.
void skel_pose(int hand, const float curl[5], vr::EVRSkeletalMotionRange range, vr::VRBoneTransform_t out[kBoneCount]);
void skel_to_model(const vr::VRBoneTransform_t parent[kBoneCount], vr::VRBoneTransform_t model[kBoneCount]);
// Optical points are converted from floor space into the same raw-device
// frame the game receives. Bone bases come from Valve's reference rig; axes
// are reconstructed from anatomy rather than copying ARKit's different bases.
bool skel_tracked(int hand, const klvr_hand_skeleton &sample, const klvr_pose &raw,
                  const float fallback_curl[5], vr::VRBoneTransform_t out[kBoneCount]);
void skel_tracked_summary(const klvr_hand_skeleton &sample, float curl[5], float splay[4]);
bool skel_tracking_calibrated(int hand);
} // namespace klvr
