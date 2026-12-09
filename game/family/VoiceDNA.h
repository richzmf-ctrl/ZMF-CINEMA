// ZMF VoiceDNA - generational synthetic voice design over the family tree.
//
// Influence percentages (100/80/60/40/20/independent) are ARTISTIC design parameters,
// not measured genetic similarity. Voices generated without authentic recordings are
// synthetic designs and are never presented as reconstructions of a real voice.
#pragma once
#include "FamilyTree.h"
#include "audio/SpeechSynth.h"
#include <map>

namespace zmf {

enum class VoiceKind { RecordingAnchor, DesignedAnchor, IndependentAnchor, Inherited, Fictional };
const char* voiceKindName(VoiceKind k);

struct VoiceProfile {
    std::string personId;
    int version = 1;
    VoiceKind kind = VoiceKind::Inherited;
    std::string anchorCode;              // "VoiceDNA Anchor 001" for anchors
    std::vector<std::pair<std::string, float>> influences;  // (anchor person id, weight)
    int generationDistance = 0;
    bool locked = false;                 // owner-locked or recording based: never regenerated automatically
    VoiceParams params;
    std::string note;
    Json toJson() const;
    static VoiceProfile fromJson(const Json& j);
};

struct VoiceDNAConfig {
    float influence[6] = {1.0f, 0.8f, 0.6f, 0.4f, 0.2f, 0.0f};  // by generation distance
    bool bothParentalBranches = true;
    float minSiblingDistance = 0.12f;
    uint64_t seed = 0xD7A001;
};

struct RecordingAnalysis {
    float durationSec = 0, speechSec = 0, snrDb = 0;
    float pitchMedian = 0, pitchP10 = 0, pitchP90 = 0;
    float syllableRate = 0, spectralCentroid = 0, breathiness = 0;
    float quality = 0;                   // 0..1
    int segments = 0;
    std::vector<std::string> issues;
    Json toJson() const;
};

class VoiceDNA {
public:
    VoiceDNAConfig config;
    std::map<std::string, VoiceProfile> profiles;       // current profile per person
    std::vector<VoiceProfile> history;                  // every superseded version (continuity)

    // Assign/refresh voices for everyone. Locked profiles and anchors are respected.
    // Returns number of profiles created or changed.
    int regenerate(const FamilyTree& tree);
    // Make a person a designed or recording-based anchor (high priority), archiving the old version.
    void setAnchor(const FamilyTree& tree, const std::string& personId, const VoiceParams& p, VoiceKind kind, const std::string& note);
    // People whose voices would change if an anchor were (re)applied.
    std::vector<std::string> affectedBy(const FamilyTree& tree, const std::string& anchorId) const;
    const VoiceProfile* profile(const std::string& id) const;
    static float distance(const VoiceParams& a, const VoiceParams& b);
    // Fictional contestant voice (not tied to the family tree).
    static VoiceParams fictionalVoice(uint64_t seed, const std::string& sex);
    // Recording analysis + parametric profile derivation (not cloning).
    static RecordingAnalysis analyze(const std::vector<float>& mono);
    static VoiceParams deriveFromRecording(const RecordingAnalysis& a, const std::string& sex);
    Json toJson() const;
    void fromJson(const Json& j);
private:
    VoiceParams personalSeed(const FamilyTree& tree, const Person& p) const;
    static VoiceParams toNormalized(const VoiceParams& v, const std::string& sex);
    static VoiceParams fromNormalized(const VoiceParams& v, const std::string& sex);
    int nextAnchorNumber() const;
};

} // namespace zmf
