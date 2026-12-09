#include "Avatar.h"
#include <map>

namespace zmf {

static const int PARENT[B_COUNT] = {-1, B_PELVIS, B_SPINE, B_CHEST, B_NECK, B_CHEST, B_LUPPERARM, B_LFOREARM, B_CHEST, B_RUPPERARM, B_RFOREARM,
                                    B_PELVIS, B_LTHIGH, B_LSHIN, B_PELVIS, B_RTHIGH, B_RSHIN};

const char* poseName(PoseType p) {
    static const char* n[] = {"stand", "sit", "lie", "swim", "soak", "cook", "eat", "exercise", "run", "hang", "balance", "throw", "celebrate", "sad", "hug", "wave", "kneel", "puzzle"};
    return n[int(p)];
}
PoseType poseFromName(const std::string& s) {
    for (int i = 0; i <= int(PoseType::Puzzle); i++) if (s == poseName(PoseType(i))) return PoseType(i);
    if (s == "use" || s == "shower") return PoseType::Stand;
    return PoseType::Stand;
}

static std::string hexOf(const Color& c) { char b[16]; snprintf(b, sizeof b, "#%02x%02x%02x", int(saturate(c.r) * 255), int(saturate(c.g) * 255), int(saturate(c.b) * 255)); return b; }
static Color colOf(const Json& j, const Color& d) { if (!j.isString() || j.str().size() != 7) return d; return Color::hex((uint32_t)strtoul(j.str().c_str() + 1, nullptr, 16)); }

Json Appearance::toJson() const {
    Json j = Json::object();
    j["height"] = height; j["build"] = build; j["femininity"] = femininity;
    j["skin"] = hexOf(skin); j["hair"] = hexOf(hair); j["eyes"] = hexOf(eyes); j["shirt"] = hexOf(shirt);
    j["pants"] = hexOf(pants); j["shoes"] = hexOf(shoes); j["hairStyle"] = hairStyle; j["facialHair"] = facialHair;
    j["glasses"] = glasses; j["longSleeves"] = longSleeves;
    return j;
}
Appearance Appearance::fromJson(const Json& j) {
    Appearance a;
    a.height = j.get("height").f(a.height); a.build = j.get("build").f(a.build); a.femininity = j.get("femininity").f(a.femininity);
    a.skin = colOf(j.get("skin"), a.skin); a.hair = colOf(j.get("hair"), a.hair); a.eyes = colOf(j.get("eyes"), a.eyes);
    a.shirt = colOf(j.get("shirt"), a.shirt); a.pants = colOf(j.get("pants"), a.pants); a.shoes = colOf(j.get("shoes"), a.shoes);
    a.hairStyle = j.get("hairStyle").i(a.hairStyle); a.facialHair = j.get("facialHair").i(a.facialHair);
    a.glasses = j.get("glasses").boolean(); a.longSleeves = j.get("longSleeves").boolean();
    return a;
}

const AvatarMeshes& AvatarMeshes::get() {
    static AvatarMeshes m = [] {
        AvatarMeshes a;
        int sl[3] = {12, 9, 6}, st[3] = {8, 6, 4};
        for (int l = 0; l < 3; l++) {
            // Unit limb: ellipsoid spanning y in [-1, 0] (hangs below joint), radius 1.
            a.limb[l] = geo::ellipsoid({1, 0.5f, 1}, sl[l], st[l]);
            for (auto& v : a.limb[l].verts) v.pos.y -= 0.5f;
            a.limb[l].computeBounds();
            a.torso[l] = geo::ellipsoid({1, 0.5f, 1}, sl[l] + 2, st[l]);
            a.head[l] = geo::ellipsoid({1, 1, 1}, sl[l] + 2, st[l] + 2);
        }
        a.hand = geo::ellipsoid({0.045f, 0.08f, 0.025f}, 8, 5);
        for (auto& v : a.hand.verts) v.pos.y -= 0.07f;
        a.hand.computeBounds();
        a.foot = geo::boxMinMax({-0.05f, 0, -0.06f}, {0.05f, 0.07f, 0.2f});
        a.eye = geo::sphere(0.016f, 8, 5);
        a.mouth = geo::ellipsoid({1, 1, 0.4f}, 10, 4);
        a.brow = geo::box({0.045f, 0.008f, 0.01f});
        a.nose = geo::ellipsoid({0.016f, 0.028f, 0.022f}, 6, 4);
        a.ear = geo::ellipsoid({0.012f, 0.03f, 0.02f}, 6, 4);
        a.hairShort = geo::hemisphere(1, 12, 4);
        a.hairLong = geo::ellipsoid({1, 1.4f, 0.75f}, 12, 6);
        a.hairBun = geo::sphere(1, 8, 6);
        a.hairCurly = geo::ellipsoid({1.18f, 1.05f, 1.18f}, 10, 6);
        a.hairPony = geo::ellipsoid({0.35f, 1.0f, 0.35f}, 8, 5);
        a.hairBuzz = geo::hemisphere(1, 12, 3);
        a.beard = geo::ellipsoid({0.8f, 0.55f, 0.6f}, 10, 5);
        a.micClip = geo::box({0.022f, 0.012f, 0.012f});
        a.micBody = geo::cylinder(0.008f, 0.008f, 0.03f, 8);
        a.micPack = geo::box({0.065f, 0.09f, 0.025f});
        a.micLed = geo::sphere(0.0045f, 6, 4);
        a.glasses = geo::torus(0.026f, 0.004f, 12, 4);
        a.shadow = geo::disc(0.38f, 14);
        a.necklace = geo::torus(0.085f, 0.008f, 14, 4);
        return a;
    }();
    return m;
}

void Avatar::setAppearance(const Appearance& a) {
    app_ = a;
    float H = a.height;
    hipHeight_ = H * 0.52f;
    float sh = (0.19f + 0.03f * (1 - a.femininity)) * a.build * (H / 1.75f);
    float hip = (0.1f + 0.02f * a.femininity) * a.build;
    rest_[B_PELVIS] = {0, hipHeight_, 0};
    rest_[B_SPINE] = {0, H * 0.06f, 0};
    rest_[B_CHEST] = {0, H * 0.13f, 0};
    rest_[B_NECK] = {0, H * 0.115f, 0};
    rest_[B_HEAD] = {0, H * 0.05f, 0};
    rest_[B_LUPPERARM] = {sh, H * 0.095f, 0};
    rest_[B_RUPPERARM] = {-sh, H * 0.095f, 0};
    rest_[B_LFOREARM] = {0, -H * 0.17f, 0};
    rest_[B_RFOREARM] = {0, -H * 0.17f, 0};
    rest_[B_LHAND] = {0, -H * 0.145f, 0};
    rest_[B_RHAND] = {0, -H * 0.145f, 0};
    rest_[B_LTHIGH] = {hip, -H * 0.02f, 0};
    rest_[B_RTHIGH] = {-hip, -H * 0.02f, 0};
    rest_[B_LSHIN] = {0, -H * 0.245f, 0};
    rest_[B_RSHIN] = {0, -H * 0.245f, 0};
    rest_[B_LFOOT] = {0, -H * 0.235f, 0};
    rest_[B_RFOOT] = {0, -H * 0.235f, 0};
}

void Avatar::update(AnimState& st, float dt) {
    st.time += dt;
    float stride = app_.height * 0.75f;
    st.walkPhase += st.speed * dt / stride * 2 * PI * 0.5f;
    if (st.walkPhase > 2 * PI) st.walkPhase -= 2 * PI;
    float target = st.pose == PoseType::Stand ? 0.f : 1.f;
    st.poseBlend += clampf(target - st.poseBlend, -dt * 2.5f, dt * 2.5f);
    // Blinking
    if (st.expr != Expression::Sleep) {
        st.nextBlink -= dt;
        if (st.nextBlink <= 0) { st.blink = 1; uint32_t h = st.seed * 2654435761u + uint32_t(st.time * 1000); st.nextBlink = 2.f + (h % 4000) / 1000.f; st.seed = h | 1; }
        st.blink = std::max(0.f, st.blink - dt * 8.f);
    }
}

void Avatar::pose(const AnimState& st, const Vec3& root, float yaw, std::array<Mat4, B_COUNT>& out) const {
    std::array<Quat, B_COUNT> rot;
    for (auto& q : rot) q = Quat();
    Vec3 rootOff(0, 0, 0);
    float t = st.time;
    auto rx = [](float a) { return Quat::axisAngle({1, 0, 0}, a); };
    auto ry = [](float a) { return Quat::axisAngle({0, 1, 0}, a); };
    auto rz = [](float a) { return Quat::axisAngle({0, 0, 1}, a); };
    // Base: arms relaxed (slightly away from body), breathing.
    float breathe = std::sin(t * 1.7f) * 0.02f;
    rot[B_LUPPERARM] = rz(0.12f); rot[B_RUPPERARM] = rz(-0.12f);
    rot[B_LFOREARM] = rx(-0.15f); rot[B_RFOREARM] = rx(-0.15f);
    rot[B_CHEST] = rx(breathe);
    // Locomotion
    float sp = st.speed;
    if (sp > 0.05f && (st.pose == PoseType::Stand)) {
        float amp = clampf(sp / 1.4f, 0, 1.4f) * 0.55f;
        float ph = st.walkPhase * 2;
        float s = std::sin(ph), c = std::cos(ph);
        rot[B_LTHIGH] = rx(-s * amp); rot[B_RTHIGH] = rx(s * amp);
        rot[B_LSHIN] = rx(std::max(0.f, c) * amp * 1.3f); rot[B_RSHIN] = rx(std::max(0.f, -c) * amp * 1.3f);
        rot[B_LUPPERARM] = rot[B_LUPPERARM] * rx(s * amp * 0.8f); rot[B_RUPPERARM] = rot[B_RUPPERARM] * rx(-s * amp * 0.8f);
        rot[B_LFOREARM] = rx(-0.3f - (sp > 2.5f ? 1.0f : 0.f)); rot[B_RFOREARM] = rx(-0.3f - (sp > 2.5f ? 1.0f : 0.f));
        rootOff.y = std::fabs(std::cos(ph)) * 0.03f * clampf(sp, 0, 2);
        rot[B_SPINE] = rx(sp > 2.5f ? 0.25f : 0.05f) * ry(s * 0.08f);
    }
    float pb = st.poseBlend;
    auto blendQ = [&](int b, const Quat& target) {
        // simple nlerp between current and target by pb
        Quat a = rot[b];
        float d = a.x * target.x + a.y * target.y + a.z * target.z + a.w * target.w;
        Quat tt = d < 0 ? Quat{-target.x, -target.y, -target.z, -target.w} : target;
        Quat r{lerpf(a.x, tt.x, pb), lerpf(a.y, tt.y, pb), lerpf(a.z, tt.z, pb), lerpf(a.w, tt.w, pb)};
        float n = std::sqrt(r.x * r.x + r.y * r.y + r.z * r.z + r.w * r.w);
        rot[b] = {r.x / n, r.y / n, r.z / n, r.w / n};
    };
    float H = app_.height;
    switch (st.pose) {
        case PoseType::Sit: case PoseType::Eat: case PoseType::Puzzle: {
            blendQ(B_LTHIGH, rx(-1.5f)); blendQ(B_RTHIGH, rx(-1.5f));
            blendQ(B_LSHIN, rx(1.45f)); blendQ(B_RSHIN, rx(1.45f));
            rootOff.y += lerpf(0, -(hipHeight_ - 0.47f), pb);
            if (st.pose == PoseType::Eat) {
                float bite = std::max(0.f, std::sin(t * 1.3f));
                blendQ(B_RUPPERARM, rx(-0.5f - bite * 0.5f) * rz(-0.15f)); blendQ(B_RFOREARM, rx(-1.6f - bite * 0.6f));
                blendQ(B_LUPPERARM, rx(-0.5f) * rz(0.15f)); blendQ(B_LFOREARM, rx(-1.2f));
            } else if (st.pose == PoseType::Puzzle) {
                float m = std::sin(t * 4.f) * 0.2f;
                blendQ(B_RUPPERARM, rx(-0.9f + m)); blendQ(B_RFOREARM, rx(-0.9f));
                blendQ(B_LUPPERARM, rx(-0.9f - m)); blendQ(B_LFOREARM, rx(-0.9f));
                blendQ(B_SPINE, rx(0.25f));
            } else {
                blendQ(B_LUPPERARM, rx(-0.35f) * rz(0.1f)); blendQ(B_RUPPERARM, rx(-0.35f) * rz(-0.1f));
                blendQ(B_LFOREARM, rx(-0.9f)); blendQ(B_RFOREARM, rx(-0.9f));
            }
            break;
        }
        case PoseType::Lie: {
            // Rotate whole body to lie on back along +Z; legs straight.
            rootOff.y += lerpf(0, -(hipHeight_) + 0.12f, pb);
            blendQ(B_PELVIS, rx(-PI / 2));
            blendQ(B_LUPPERARM, rz(0.2f)); blendQ(B_RUPPERARM, rz(-0.2f));
            rootOff.z += lerpf(0, -0.1f, pb);
            break;
        }
        case PoseType::Swim: {
            rootOff.y += lerpf(0, -hipHeight_ - 0.15f, pb);
            blendQ(B_PELVIS, rx(PI / 2 - 0.2f));
            float s = std::sin(t * 3.f);
            blendQ(B_LUPPERARM, rx(-PI + s * 1.2f)); blendQ(B_RUPPERARM, rx(-PI - s * 1.2f));
            blendQ(B_LTHIGH, rx(s * 0.3f)); blendQ(B_RTHIGH, rx(-s * 0.3f));
            blendQ(B_NECK, rx(-0.9f));
            break;
        }
        case PoseType::Soak: {
            rootOff.y += lerpf(0, -(hipHeight_) + 0.05f, pb);
            blendQ(B_LTHIGH, rx(-1.4f)); blendQ(B_RTHIGH, rx(-1.4f)); blendQ(B_LSHIN, rx(1.2f)); blendQ(B_RSHIN, rx(1.2f));
            blendQ(B_LUPPERARM, rz(0.9f)); blendQ(B_RUPPERARM, rz(-0.9f));
            break;
        }
        case PoseType::Cook: {
            float stir = std::sin(t * 4.f);
            blendQ(B_RUPPERARM, rx(-0.7f) * rz(-0.2f + stir * 0.1f)); blendQ(B_RFOREARM, rx(-1.1f + stir * 0.2f));
            blendQ(B_LUPPERARM, rx(-0.5f) * rz(0.2f)); blendQ(B_LFOREARM, rx(-1.2f));
            blendQ(B_SPINE, rx(0.12f));
            break;
        }
        case PoseType::Exercise: {
            float s = std::sin(t * 3.0f);
            float k = 0.5f + 0.5f * s;
            blendQ(B_LTHIGH, rx(-1.1f * k)); blendQ(B_RTHIGH, rx(-1.1f * k));
            blendQ(B_LSHIN, rx(1.6f * k)); blendQ(B_RSHIN, rx(1.6f * k));
            blendQ(B_LUPPERARM, rx(-1.4f)); blendQ(B_RUPPERARM, rx(-1.4f));
            rootOff.y -= 0.35f * k * pb;
            break;
        }
        case PoseType::Run: {
            float ph = t * 9.f; float s = std::sin(ph), c = std::cos(ph);
            blendQ(B_LTHIGH, rx(-s * 0.8f)); blendQ(B_RTHIGH, rx(s * 0.8f));
            blendQ(B_LSHIN, rx(std::max(0.f, c) * 1.2f)); blendQ(B_RSHIN, rx(std::max(0.f, -c) * 1.2f));
            blendQ(B_LUPPERARM, rx(s * 0.7f)); blendQ(B_RUPPERARM, rx(-s * 0.7f));
            blendQ(B_LFOREARM, rx(-1.4f)); blendQ(B_RFOREARM, rx(-1.4f));
            rootOff.y += std::fabs(c) * 0.05f;
            break;
        }
        case PoseType::Hang: {
            float sway = std::sin(t * 0.9f) * 0.05f * (0.5f + st.effort);
            blendQ(B_LUPPERARM, rx(-PI + 0.15f) * rz(0.15f)); blendQ(B_RUPPERARM, rx(-PI + 0.15f) * rz(-0.15f));
            blendQ(B_LFOREARM, rx(-0.1f)); blendQ(B_RFOREARM, rx(-0.1f));
            blendQ(B_PELVIS, rx(sway));
            blendQ(B_LTHIGH, rx(-0.1f - st.effort * 0.3f)); blendQ(B_RTHIGH, rx(-0.1f));
            break;
        }
        case PoseType::Balance: {
            float s = std::sin(t * 2.2f) * (0.15f + st.effort * 0.35f);
            blendQ(B_LUPPERARM, rz(1.4f + s)); blendQ(B_RUPPERARM, rz(-1.4f + s));
            blendQ(B_SPINE, rz(s * 0.4f));
            blendQ(B_LTHIGH, rx(-0.2f)); blendQ(B_LSHIN, rx(0.3f));
            break;
        }
        case PoseType::Throw: {
            float s = std::fmod(t, 2.0f) / 2.0f;
            float a = s < 0.6f ? -PI * 0.9f * (s / 0.6f) : -PI * 0.9f + (s - 0.6f) / 0.4f * PI * 1.2f;
            blendQ(B_RUPPERARM, rx(a)); blendQ(B_RFOREARM, rx(-0.4f));
            blendQ(B_LUPPERARM, rx(-0.6f));
            blendQ(B_SPINE, ry(s < 0.6f ? 0.3f : -0.3f));
            break;
        }
        case PoseType::Celebrate: {
            float s = std::sin(t * 6.f);
            blendQ(B_LUPPERARM, rz(2.6f + s * 0.2f)); blendQ(B_RUPPERARM, rz(-2.6f - s * 0.2f));
            rootOff.y += std::max(0.f, s) * 0.12f;
            break;
        }
        case PoseType::Sad: {
            blendQ(B_NECK, rx(0.5f)); blendQ(B_SPINE, rx(0.25f));
            blendQ(B_LUPPERARM, rx(-0.9f)); blendQ(B_LFOREARM, rx(-1.8f));
            blendQ(B_RUPPERARM, rx(-0.9f)); blendQ(B_RFOREARM, rx(-1.8f));
            break;
        }
        case PoseType::Hug: {
            blendQ(B_LUPPERARM, rx(-1.3f) * rz(0.4f)); blendQ(B_RUPPERARM, rx(-1.3f) * rz(-0.4f));
            blendQ(B_LFOREARM, ry(-1.2f) * rx(-0.4f)); blendQ(B_RFOREARM, ry(1.2f) * rx(-0.4f));
            break;
        }
        case PoseType::Wave: {
            float s = std::sin(t * 7.f);
            blendQ(B_RUPPERARM, rz(-2.5f)); blendQ(B_RFOREARM, rz(s * 0.4f));
            break;
        }
        case PoseType::Kneel: {
            blendQ(B_LTHIGH, rx(-1.6f)); blendQ(B_LSHIN, rx(1.6f));
            blendQ(B_RTHIGH, rx(0.0f)); blendQ(B_RSHIN, rx(1.5f));
            rootOff.y -= 0.45f * pb;
            break;
        }
        default: break;
    }
    // Talking gestures (layered on top of arms when standing or sitting).
    if (st.talkGesture > 0.01f && (st.pose == PoseType::Stand || st.pose == PoseType::Sit)) {
        float g = st.talkGesture;
        float s1 = std::sin(t * 2.3f + st.seed % 7), s2 = std::sin(t * 1.7f + st.seed % 5);
        rot[B_RUPPERARM] = rot[B_RUPPERARM] * rx(-0.4f * g + s1 * 0.25f * g);
        rot[B_RFOREARM] = rot[B_RFOREARM] * rx(-0.6f * g + s2 * 0.3f * g);
        rot[B_LUPPERARM] = rot[B_LUPPERARM] * rx(-0.2f * g + s2 * 0.15f * g);
        rot[B_LFOREARM] = rot[B_LFOREARM] * rx(-0.4f * g);
        rot[B_HEAD] = rot[B_HEAD] * rx(std::sin(t * 3.1f) * 0.05f * g);
    }
    // Whisper lean + head look-at.
    rot[B_SPINE] = rot[B_SPINE] * rx(st.whisper * 0.25f);
    rot[B_NECK] = rot[B_NECK] * ry(clampf(st.headYaw, -1.1f, 1.1f) * 0.5f) * rx(clampf(st.headPitch, -0.5f, 0.5f) * 0.5f);
    rot[B_HEAD] = rot[B_HEAD] * ry(clampf(st.headYaw, -1.1f, 1.1f) * 0.5f) * rx(clampf(st.headPitch, -0.5f, 0.5f) * 0.5f);
    if (st.expr == Expression::Sad) rot[B_NECK] = rot[B_NECK] * rx(0.2f);
    // Build hierarchy
    Mat4 rootM = Mat4::translate(root + Quat::axisAngle({0, 1, 0}, yaw).rotate(rootOff)) * Mat4::rotateY(yaw);
    for (int b = 0; b < B_COUNT; b++) {
        Mat4 local = Mat4::translate(rest_[b]) * Mat4::rotate(rot[b]);
        out[b] = PARENT[b] < 0 ? rootM * local : out[PARENT[b]] * local;
    }
    (void)H;
}

Vec3 Avatar::micWorldPos(const std::array<Mat4, B_COUNT>& bones) const {
    float H = app_.height;
    return bones[B_CHEST].point({0.07f * app_.build, H * 0.07f, 0.11f * app_.build});
}
Vec3 Avatar::headWorldPos(const std::array<Mat4, B_COUNT>& bones) const { return bones[B_HEAD].point({0, app_.height * 0.065f, 0}); }

void Avatar::draw(const std::array<Mat4, B_COUNT>& bones, const AnimState& st, RenderScene& sc, int lod, bool micLive) const {
    const AvatarMeshes& M = AvatarMeshes::get();
    const float H = app_.height, bw = app_.build;
    Material skin = Material::solid(app_.skin); skin.specular = 0.15f;
    Material shirt = Material::pat(Pattern::Fabric, app_.shirt, app_.shirt * 0.85f);
    Material pants = Material::pat(Pattern::Fabric, app_.pants, app_.pants * 0.8f);
    Material shoes = Material::solid(app_.shoes);
    Material hair = Material::solid(app_.hair); hair.specular = 0.25f;
    Material white = Material::solid(Color(0.97f, 0.97f, 0.97f));
    Material iris = Material::solid(app_.eyes);
    Material dark = Material::solid(Color(0.05f, 0.05f, 0.06f));
    Material lip = Material::solid(Color(app_.skin.r * 0.65f, app_.skin.g * 0.35f, app_.skin.b * 0.35f));
    bool swimwear = st.pose == PoseType::Swim || st.pose == PoseType::Soak;
    if (swimwear) shirt = skin;
    const Mesh& limb = M.limb[std::min(lod, 2)];
    auto part = [&](const Mesh& mesh, int bone, const Mat4& local, const Material& m) { sc.add(&mesh, bones[bone] * local, m, true, 0); };
    auto S = [](float x, float y, float z) { return Mat4::scale({x, y, z}); };
    auto T = [](float x, float y, float z) { return Mat4::translate({x, y, z}); };
    float fem = app_.femininity;
    // Torso (chest + abdomen) and pelvis
    part(M.torso[lod], B_CHEST, T(0, H * 0.06f, 0) * S((0.165f + 0.02f * (1 - fem)) * bw, H * 0.11f, 0.11f * bw), shirt);
    part(M.torso[lod], B_SPINE, T(0, H * 0.06f, 0) * S(0.145f * bw, H * 0.075f, 0.1f * bw), shirt);
    part(M.torso[lod], B_PELVIS, T(0, -H * 0.005f, 0) * S((0.15f + 0.02f * fem) * bw, H * 0.06f, 0.105f * bw), swimwear ? Material::solid(app_.pants) : pants);
    // Neck & head
    part(limb, B_NECK, T(0, H * 0.055f, 0) * S(0.05f * bw, H * 0.06f, 0.05f), skin);
    float hr = H * 0.068f;
    part(M.head[lod], B_HEAD, T(0, hr * 0.95f, 0) * S(hr * 0.82f, hr, hr * 0.9f), skin);
    // Face (front of head = +Z)
    if (lod < 2) {
        float eyeY = hr * 1.05f, eyeZ = hr * 0.78f, eyeX = hr * 0.33f;
        float lid = 1.f - st.blink;
        if (st.expr == Expression::Sleep) lid = 0.05f;
        for (int s = -1; s <= 1; s += 2) {
            part(M.eye, B_HEAD, T(s * eyeX, eyeY, eyeZ) * S(1.1f, std::max(0.12f, lid), 0.6f), white);
            if (lid > 0.3f) part(M.eye, B_HEAD, T(s * eyeX, eyeY, eyeZ + 0.008f) * S(0.6f, 0.6f * lid, 0.3f), iris);
            float browTilt = st.expr == Expression::Angry ? 0.35f * s : st.expr == Expression::Worried || st.expr == Expression::Sad ? -0.3f * s : st.expr == Expression::Surprised ? 0 : 0.05f * s;
            float browUp = st.expr == Expression::Surprised ? 0.012f : 0;
            part(M.brow, B_HEAD, T(s * eyeX, eyeY + hr * 0.22f + browUp, eyeZ + 0.005f) * Mat4::rotate(Quat::axisAngle({0, 0, 1}, browTilt)), hair);
            part(M.ear, B_HEAD, T(s * hr * 0.82f, eyeY - 0.01f, 0), skin);
        }
        part(M.nose, B_HEAD, T(0, hr * 0.85f, hr * 0.88f), skin);
        // Mouth: width/height from expression and lip-sync viseme.
        float smile = st.expr == Expression::Happy || st.expr == Expression::Laugh ? 1.f : st.expr == Expression::Smug ? 0.5f : st.expr == Expression::Sad ? -0.6f : 0.f;
        float open = clampf(st.mouthOpen + (st.expr == Expression::Laugh ? 0.5f + 0.3f * std::sin(st.time * 14) : 0) + (st.expr == Expression::Surprised ? 0.6f : 0), 0, 1);
        float mw = hr * (0.28f + 0.1f * smile - 0.12f * st.mouthRound);
        float mh = hr * (0.03f + 0.17f * open);
        part(M.mouth, B_HEAD, T(0, hr * 0.55f + smile * 0.004f, hr * 0.8f) * S(mw, mh, hr * 0.06f), open > 0.08f ? dark : lip);
        if (app_.facialHair == 2) part(M.beard, B_HEAD, T(0, hr * 0.42f, hr * 0.35f) * S(hr * 0.85f, hr * 0.7f, hr * 0.8f), hair);
        else if (app_.facialHair == 1) part(M.beard, B_HEAD, T(0, hr * 0.42f, hr * 0.33f) * S(hr * 0.83f, hr * 0.62f, hr * 0.78f), Material::solid(lerpColor(app_.skin, app_.hair, 0.35f)));
        if (app_.glasses) for (int s = -1; s <= 1; s += 2) part(M.glasses, B_HEAD, T(s * hr * 0.33f, hr * 1.05f, hr * 0.86f) * Mat4::rotate(Quat::axisAngle({1, 0, 0}, PI / 2)), dark);
    }
    // Hair
    switch (app_.hairStyle) {
        case 0: part(M.hairShort, B_HEAD, T(0, hr * 1.05f, -hr * 0.05f) * S(hr * 0.88f, hr * 1.0f, hr * 0.98f), hair); break;
        case 1: part(M.hairShort, B_HEAD, T(0, hr * 1.05f, -hr * 0.05f) * S(hr * 0.9f, hr * 1.0f, hr * 1.0f), hair);
                part(M.hairLong, B_HEAD, T(0, hr * 0.55f, -hr * 0.35f) * S(hr * 0.88f, hr * 0.85f, hr * 0.8f), hair); break;
        case 2: part(M.hairShort, B_HEAD, T(0, hr * 1.05f, -hr * 0.05f) * S(hr * 0.88f, hr * 1.0f, hr * 0.98f), hair);
                part(M.hairBun, B_HEAD, T(0, hr * 1.75f, -hr * 0.55f) * S(hr * 0.38f, hr * 0.38f, hr * 0.38f), hair); break;
        case 4: part(M.hairCurly, B_HEAD, T(0, hr * 1.1f, -hr * 0.12f) * S(hr * 0.88f, hr * 0.95f, hr * 0.92f), hair); break;
        case 5: part(M.hairShort, B_HEAD, T(0, hr * 1.05f, -hr * 0.05f) * S(hr * 0.88f, hr * 1.0f, hr * 0.98f), hair);
                part(M.hairPony, B_HEAD, T(0, hr * 0.9f, -hr * 0.95f) * S(hr * 0.5f, hr * 0.9f, hr * 0.5f), hair); break;
        case 6: part(M.hairBuzz, B_HEAD, T(0, hr * 1.0f, -hr * 0.02f) * S(hr * 0.84f, hr * 0.95f, hr * 0.93f), hair); break;
        default: break;
    }
    // Arms
    Material upperArm = (app_.longSleeves && !swimwear) ? shirt : (swimwear ? skin : shirt);
    Material foreArm = (app_.longSleeves && !swimwear) ? shirt : skin;
    for (int s = 0; s < 2; s++) {
        int ua = s ? B_RUPPERARM : B_LUPPERARM, fa = s ? B_RFOREARM : B_LFOREARM, hd = s ? B_RHAND : B_LHAND;
        part(limb, ua, S(0.05f * bw, H * 0.18f, 0.05f * bw), upperArm);
        part(limb, fa, S(0.042f * bw, H * 0.155f, 0.042f * bw), foreArm);
        part(M.hand, hd, Mat4(), skin);
    }
    // Legs
    for (int s = 0; s < 2; s++) {
        int th = s ? B_RTHIGH : B_LTHIGH, sh = s ? B_RSHIN : B_LSHIN, ft = s ? B_RFOOT : B_LFOOT;
        part(limb, th, S(0.075f * bw, H * 0.26f, 0.075f * bw), swimwear ? skin : pants);
        part(limb, sh, S(0.055f * bw, H * 0.25f, 0.055f * bw), swimwear ? skin : pants);
        if (!swimwear) part(M.foot, ft, T(0, -0.04f, -0.04f), shoes);
        else part(M.foot, ft, T(0, -0.04f, -0.04f) * S(0.8f, 0.6f, 0.8f), skin);
    }
    // Wireless lapel microphone: clip + capsule on the collar, cable, transmitter pack on the waistband.
    {
        Material micM = Material::solid(Color(0.04f, 0.04f, 0.045f)); micM.specular = 0.4f;
        Vec3 off(0.07f * bw, H * 0.07f, 0.11f * bw);
        part(M.micClip, B_CHEST, T(off.x, off.y, off.z), micM);
        part(M.micBody, B_CHEST, T(off.x, off.y + 0.004f, off.z + 0.012f), micM);
        part(M.micPack, B_PELVIS, T(0.06f, H * 0.02f, -0.115f * bw), micM);
        Material led = Material::solid(micLive ? Color(1, 0.15f, 0.1f) : Color(0.2f, 0.9f, 0.2f)); led.unlit = true;
        part(M.micLed, B_PELVIS, T(0.08f, H * 0.045f, -0.13f * bw), led);
    }
    // Contact shadow
    Material sh = Material::solid(Color(0, 0, 0)); sh.unlit = true;
    Vec3 hip = bones[B_PELVIS].point({0, 0, 0});
    (void)hip;
}

} // namespace zmf
