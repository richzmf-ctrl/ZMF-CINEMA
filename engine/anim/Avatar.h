// ZMF Reality Engine - human avatar: skeleton, procedural animation, facial animation,
// lip sync and attachments (wireless lapel microphone).
//
// Skinning model: rigid per-bone body segments (each mesh part follows one bone).
// This is a genuine skeletal hierarchy and is cheap enough for 16+ characters on
// low-end hardware; smooth-skinned imported GLTF rigs are on the roadmap.
#pragma once
#include <vector>
#include <string>
#include <array>
#include "../core/Math.h"
#include "../core/Json.h"
#include "../render/Mesh.h"

namespace zmf {

enum Bone {
    B_PELVIS, B_SPINE, B_CHEST, B_NECK, B_HEAD,
    B_LUPPERARM, B_LFOREARM, B_LHAND, B_RUPPERARM, B_RFOREARM, B_RHAND,
    B_LTHIGH, B_LSHIN, B_LFOOT, B_RTHIGH, B_RSHIN, B_RFOOT, B_COUNT
};

struct Appearance {
    float height = 1.75f;          // metres
    float build = 1.0f;            // width multiplier
    float femininity = 0.5f;       // 0..1 shapes shoulder/hip ratio (purely stylistic)
    Color skin{0.85f, 0.67f, 0.52f};
    Color hair{0.2f, 0.13f, 0.08f};
    Color eyes{0.3f, 0.25f, 0.15f};
    Color shirt{0.2f, 0.4f, 0.8f};
    Color pants{0.15f, 0.15f, 0.2f};
    Color shoes{0.1f, 0.1f, 0.1f};
    int hairStyle = 0;             // 0 short, 1 long, 2 bun, 3 bald, 4 curly, 5 ponytail, 6 buzz
    int facialHair = 0;            // 0 none, 1 stubble, 2 beard
    bool glasses = false;
    bool longSleeves = false;
    Json toJson() const;
    static Appearance fromJson(const Json& j);
};

enum class PoseType { Stand, Sit, Lie, Swim, Soak, Cook, Eat, Exercise, Run, Hang, Balance, Throw, Celebrate, Sad, Hug, Wave, Kneel, Puzzle };
const char* poseName(PoseType p);
PoseType poseFromName(const std::string& s);

enum class Expression { Neutral, Happy, Laugh, Sad, Angry, Surprised, Worried, Smug, Sleep };

struct AnimState {
    float time = 0;
    float walkPhase = 0;
    float speed = 0;               // m/s current locomotion speed
    PoseType pose = PoseType::Stand;
    float poseBlend = 0;           // 0..1 blend into pose from stand
    Expression expr = Expression::Neutral;
    float mouthOpen = 0;           // 0..1 driven by lip sync viseme
    float mouthRound = 0;          // 0..1 for O/U visemes
    float talkGesture = 0;         // gesture intensity while speaking
    float blink = 0;
    float nextBlink = 2.f;
    float headYaw = 0, headPitch = 0;   // look-at offsets (radians)
    float whisper = 0;             // lean-in when whispering
    float effort = 0;              // competition strain
    uint32_t seed = 1;
};

struct BoneXf { Vec3 pos; Quat rot; };

class Avatar {
public:
    void setAppearance(const Appearance& a);
    const Appearance& appearance() const { return app_; }
    void update(AnimState& st, float dt);
    // Compute world bone transforms for a character root at pos/yaw.
    void pose(const AnimState& st, const Vec3& rootPos, float yaw, std::array<Mat4, B_COUNT>& out) const;
    // Emit render items. lod: 0 high, 1 medium, 2 low.
    void draw(const std::array<Mat4, B_COUNT>& bones, const AnimState& st, RenderScene& scene, int lod, bool micLive) const;
    Vec3 micWorldPos(const std::array<Mat4, B_COUNT>& bones) const;
    Vec3 headWorldPos(const std::array<Mat4, B_COUNT>& bones) const;
    float eyeHeight() const { return app_.height * 0.93f; }
private:
    Appearance app_;
    std::array<Vec3, B_COUNT> rest_{};     // local offsets from parent
    float hipHeight_ = 0.9f;
};

// Shared low-poly meshes for all avatars.
struct AvatarMeshes {
    Mesh limb[3], torso[3], head[3], hand, foot, eye, mouth, brow, hairShort, hairLong, hairBun, hairCurly, hairPony, hairBuzz, beard;
    Mesh micClip, micBody, micPack, micLed, glasses, nose, ear, shadow, necklace;
    static const AvatarMeshes& get();
};

} // namespace zmf
