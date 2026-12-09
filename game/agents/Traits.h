// WorldFamilyTree RTV - synthetic personality traits for simulated houseguests.
// These are fictional entertainment attributes; they never describe a real person.
#pragma once
#include "core/Json.h"
#include "core/Rng.h"
#include <array>
#include <string>

namespace zmf {

enum Trait {
    T_INTELLIGENCE, T_SOCIABILITY, T_LOYALTY, T_COMPETITIVENESS, T_CONFIDENCE, T_AMBITION, T_HUMOR,
    T_EMPATHY, T_SENSITIVITY, T_MANIPULATION, T_PERSUASION, T_TRUST, T_STRATEGY, T_PHYSICAL,
    T_IMPULSIVENESS, T_PATIENCE, T_RISK, T_ADAPTABILITY, T_LEADERSHIP, T_CONFLICT_AVOIDANCE, T_COUNT
};

inline const char* traitName(int t) {
    static const char* n[] = {"intelligence", "sociability", "loyalty", "competitiveness", "confidence", "ambition", "humor",
                              "empathy", "sensitivity", "manipulation", "persuasion", "trust", "strategy", "physical",
                              "impulsiveness", "patience", "risk", "adaptability", "leadership", "conflictAvoidance"};
    return n[t];
}

struct Personality {
    std::array<float, T_COUNT> t{};   // 0..1
    std::string archetype;            // e.g. "strategic mastermind"
    float operator[](int i) const { return t[i]; }
    float& operator[](int i) { return t[i]; }
    Json toJson() const {
        Json j = Json::object();
        for (int i = 0; i < T_COUNT; i++) j[traitName(i)] = t[i];
        j["archetype"] = archetype;
        return j;
    }
    static Personality fromJson(const Json& j) {
        Personality p;
        for (int i = 0; i < T_COUNT; i++) p.t[i] = j.get(traitName(i)).f(0.5f);
        p.archetype = j.get("archetype").str();
        return p;
    }
    static Personality random(Rng& r, const std::string& archetype = "") {
        Personality p;
        for (auto& v : p.t) v = clampf01(r.normal(0.5f, 0.18f));
        p.archetype = archetype;
        auto boost = [&](int t, float a) { p.t[t] = clampf01(p.t[t] + a); };
        if (archetype == "competition beast") { boost(T_PHYSICAL, 0.35f); boost(T_COMPETITIVENESS, 0.3f); boost(T_CONFIDENCE, 0.2f); }
        else if (archetype == "strategic mastermind") { boost(T_STRATEGY, 0.35f); boost(T_INTELLIGENCE, 0.25f); boost(T_MANIPULATION, 0.25f); boost(T_PATIENCE, 0.2f); }
        else if (archetype == "social butterfly") { boost(T_SOCIABILITY, 0.35f); boost(T_HUMOR, 0.2f); boost(T_EMPATHY, 0.2f); boost(T_PERSUASION, 0.2f); }
        else if (archetype == "loyal heart") { boost(T_LOYALTY, 0.35f); boost(T_EMPATHY, 0.25f); boost(T_TRUST, 0.2f); boost(T_MANIPULATION, -0.25f); }
        else if (archetype == "wildcard") { boost(T_IMPULSIVENESS, 0.35f); boost(T_RISK, 0.3f); boost(T_PATIENCE, -0.25f); }
        else if (archetype == "underdog") { boost(T_PHYSICAL, -0.15f); boost(T_ADAPTABILITY, 0.3f); boost(T_PATIENCE, 0.2f); boost(T_CONFIDENCE, -0.1f); }
        else if (archetype == "leader") { boost(T_LEADERSHIP, 0.35f); boost(T_CONFIDENCE, 0.25f); boost(T_PERSUASION, 0.2f); }
        else if (archetype == "floater") { boost(T_CONFLICT_AVOIDANCE, 0.35f); boost(T_ADAPTABILITY, 0.25f); boost(T_AMBITION, -0.15f); }
        else if (archetype == "villain") { boost(T_MANIPULATION, 0.35f); boost(T_AMBITION, 0.3f); boost(T_EMPATHY, -0.25f); boost(T_LOYALTY, -0.2f); }
        return p;
    }
    static float clampf01(float v) { return v < 0.02f ? 0.02f : (v > 0.98f ? 0.98f : v); }
};

inline const std::vector<std::string>& archetypes() {
    static std::vector<std::string> a = {"competition beast", "strategic mastermind", "social butterfly", "loyal heart", "wildcard",
                                         "underdog", "leader", "floater", "villain"};
    return a;
}

} // namespace zmf
