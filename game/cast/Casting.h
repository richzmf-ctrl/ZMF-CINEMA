// WorldFamilyTree RTV - contestant registry (permanent simulated careers) and
// JARVIS Casting Director.
#pragma once
#include "anim/Avatar.h"
#include "agents/Traits.h"
#include "family/FamilyTree.h"
#include "family/VoiceDNA.h"
#include <map>

namespace zmf {

struct Career {
    std::vector<std::string> seasons;
    std::vector<int> placements;          // 1 = winner
    int wins = 0, hohWins = 0, vetoWins = 0, compWins = 0, nominations = 0, votesAgainst = 0, juryVotes = 0, fanFavoriteVotes = 0;
    int finalist = 0;
    std::vector<std::string> memorableMoments;
    std::map<std::string, float> pastFriendship;   // contestant id -> final friendship last season
    std::map<std::string, int> betrayedBy;         // contestant id -> count
    Json toJson() const;
    static Career fromJson(const Json& j);
};

struct Contestant {
    std::string id;                       // permanent character id "HG-0001"
    std::string personId;                 // WorldFamilyTree record, empty for original fictional contestants
    std::string name, sex, hometown, occupation, tagline;
    int showAge = 30;                     // adult competition avatar age
    bool fictional = true;
    std::string sourceLabel;              // transparency label shown on screen
    Appearance appearance;
    Personality personality;
    VoiceParams voice;
    int voiceVersion = 1;
    Career career;
    Json toJson() const;
    static Contestant fromJson(const Json& j);
};

struct CastingRequest {
    int slots = 16;
    std::vector<std::string> locked;      // contestant ids or person ids the owner locked into the season
    std::vector<std::string> excluded;    // removed suggestions
    bool includeFamily = true, includeFictional = true, includeReturning = true, includeHistorical = true;
    bool requireOwnerApprovalForLiving = true;
    int minBirthYear = 0, maxBirthYear = 3000; // era filter
    std::vector<std::string> branches;    // documented/unverified/fictional (empty = documented+unverified)
    std::string seasonType = "standard";  // standard, allstars, family
    uint64_t seed = 1;
};

struct CastingChoice { std::string contestantId; std::string category; std::string reason; };

class ContestantRegistry {
public:
    std::map<std::string, Contestant> all;
    Contestant& create(Contestant c);
    Contestant* get(const std::string& id);
    Contestant* byPerson(const std::string& personId);
    Json toJson() const;
    void fromJson(const Json& j);
private:
    int next_ = 1;
};

class CastingDirector {
public:
    // Builds/refreshes a simulated character for a family-tree person (fictional interpretation).
    static Contestant characterFromPerson(const Person& p, const FamilyTree& tree, const VoiceDNA& vdna, int currentYear);
    static Contestant originalFictional(Rng& rng, const std::string& archetype);
    static Appearance randomAppearance(Rng& rng, const std::string& sex);
    std::vector<CastingChoice> cast(const CastingRequest& req, FamilyTree& tree, VoiceDNA& vdna, ContestantRegistry& reg, int currentYear, std::string& report);
};

} // namespace zmf
