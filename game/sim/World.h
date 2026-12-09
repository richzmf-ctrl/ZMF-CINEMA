// WorldFamilyTree RTV - the living house: autonomous houseguests, perception,
// memory, relationships, daily routines and the season event log.
#pragma once
#include "house/House.h"
#include "cast/Casting.h"
#include "audio/Mixer.h"
#include "audio/SpeechSynth.h"
#include "anim/Avatar.h"
#include "core/Rng.h"
#include <deque>
#include <functional>
#include <memory>

namespace zmf {

class Season;
class ConversationSystem;
class LocalLLM;

// ---------------------------------------------------------------- Social model
struct Relationship {
    float friendship = 0;      // -1..1
    float familiarity = 0;     // 0..1
    float trust = 0.3f;        // 0..1
    float loyalty = 0;         // 0..1
    float respect = 0.3f;      // 0..1
    float attraction = 0;      // 0..1 (adult fictional contestants only)
    float jealousy = 0, suspicion = 0, rivalry = 0, resentment = 0, betrayal = 0;
    float dependency = 0;      // strategic usefulness
    float compRespect = 0;     // competition respect
    int conversations = 0;
    double lastTalk = -1e9;
    float opinion() const { return friendship * 0.45f + trust * 0.25f + loyalty * 0.3f - resentment * 0.5f - rivalry * 0.3f - suspicion * 0.25f - betrayal * 0.4f; }
    Json toJson() const;
    static Relationship fromJson(const Json& j);
};

enum class FactType { AllianceExists, WantsOut, VotingFor, Promise, Betrayal, HasPower, SaidAbout };
const char* factTypeName(FactType t);

struct Fact {
    FactType type;
    int a = -1, b = -1, c = -1;   // subject, object, extra (alliance id for AllianceExists)
    double time = 0;
    int source = -1;              // -1 witnessed first-hand, otherwise houseguest who told them
    float confidence = 1;
    bool shared = false;          // already passed on by this holder
    bool same(const Fact& o) const { return type == o.type && a == o.a && b == o.b && c == o.c; }
};

struct Memory {
    double time = 0;
    std::string text;
    std::string kind;             // conversation, competition, ceremony, betrayal, joke, argument, ...
    std::vector<int> involved;
    float importance = 0.3f;      // 0..1
    float valence = 0;            // -1..1 emotional colour
    int eventId = -1;
};

struct Alliance {
    int id = 0;
    std::string name;
    std::vector<int> members;
    int founder = -1;
    double formed = 0;
    bool active = true;
    bool has(int hg) const { for (int m : members) if (m == hg) return true; return false; }
};

struct GameEvent {
    int id = 0;
    double time = 0;              // sim seconds
    std::string type;             // conversation, alliance, argument, hoh_win, nomination, veto, eviction, diary, joke, ...
    std::string text;
    std::vector<int> who;
    std::string room;
    int camera = 0;
    float importance = 0.3f;      // 0..1 (episode editor)
    std::string spoiler;          // strategy detail hidden in spoiler-free mode
    Json toJson(const std::vector<std::string>& names, bool spoilerFree) const;
};

struct DialogueLine {
    int id = 0;
    double start = 0, end = 0;
    int speaker = -1;
    std::string text;
    std::string room;
    bool whisper = false;
    std::string act;
    std::vector<int> heardBy;
    bool llm = false;
};

// ---------------------------------------------------------------- Houseguest
enum class Activity { Idle, Wander, Sleep, Eat, Cook, Shower, Exercise, Swim, HotTub, Lounge, Talk, Diary, Chess, Ceremony, Compete, Spectate, Leave, Jury, SecretRoom, Read };
const char* activityName(Activity a);

struct Houseguest {
    int idx = 0;
    std::string contestantId, name, first, sex, occupation, hometown, sourceLabel;
    Personality pers;
    VoiceParams voice;
    Avatar avatar;
    AnimState anim;
    // Physical
    Vec3 pos; float yaw = 0;
    std::vector<Vec3> path; size_t pathIdx = 0;
    float speed = 0, maxSpeed = 1.3f;
    Vec3 standTarget; float standYaw = 0; bool hasStandYaw = false;
    int seatFurniture = -1, seatIndex = -1;  // reserved seat
    bool seated = false;
    // Game status
    bool active = true, evicted = false, juror = false, inSecretRoom = false, haveNot = false, finalist = false;
    int placement = 0;
    // Needs 0..1 (1 = satisfied)
    float energy = 0.9f, hunger = 0.8f, hygiene = 0.9f, social = 0.6f, fun = 0.6f, stress = 0.2f;
    float happiness = 0.6f, anger = 0, fear = 0.1f;
    // Current activity
    Activity act = Activity::Idle;
    double actUntil = 0, nextDecision = 0;
    int convo = -1;                // conversation id
    std::string actNote;
    // Social state
    std::vector<Relationship> rel;
    std::vector<Memory> memories;
    std::vector<Fact> knowledge;
    int targetOut = -1;            // current strategic target
    int voteIntent = -1;
    double lastDiary = -1e9;
    double lastConvoEnd = -1e9;
    bool hasHiddenImmunity = false;
    // Statistics (this season)
    int compWins = 0, hohWins = 0, vetoWins = 0, nominations = 0, votesAgainst = 0, diarySessions = 0, linesSpoken = 0;
    std::vector<std::string> recentTemplates;
    std::string currentRoom;

    bool knows(const Fact& f) const { for (auto& k : knowledge) if (k.same(f)) return true; return false; }
    void remember(const Memory& m);
    bool learn(const Fact& f);     // returns true if new knowledge
    bool available() const { return active && !inSecretRoom && act != Activity::Ceremony && act != Activity::Compete && act != Activity::Leave && act != Activity::Diary; }
    Json toJson(bool includePrivate) const;
};

struct DirectorHint { double time; int camera; std::string room; float importance; std::vector<int> focus; std::string label; };

// ---------------------------------------------------------------- World
struct WorldConfig {
    uint64_t seed = 2026;
    float hearingRange = 7.5f, whisperRange = 1.8f;
    bool synthesizeSpeech = true;   // generate audio for every line (lazy off in turbo)
    bool useLLM = false;
};

class World : public IAudioWorld {
public:
    World();
    ~World();
    bool init(const HouseDef& house, const Theme& theme, const std::vector<Contestant>& cast, const WorldConfig& cfg, std::string& err);
    void update(double dt);   // advance simulation by dt sim-seconds (call with small dt, <= 0.25)

    // Time
    double time = 0;          // sim seconds since season start (Day 1 00:00)
    int day() const { return int(time / 86400.0) + 1; }
    float hour() const { return float(std::fmod(time, 86400.0) / 3600.0); }
    std::string clockString() const;

    // Data
    HouseDef house; Theme theme; NavGrid nav; HouseGeometry geometry;
    std::vector<Houseguest> hgs;
    std::vector<Alliance> alliances;
    std::vector<GameEvent> events;
    std::deque<DialogueLine> transcript;      // recent lines (bounded)
    std::vector<DirectorHint> hints;
    std::vector<bool> seatTaken;              // flattened seat reservations
    std::vector<int> seatBase;                // furniture -> first seat index
    WorldConfig cfg;
    Rng rng;
    Mixer mixer;
    std::unique_ptr<ISpeechBackend> tts;
    std::unique_ptr<ConversationSystem> convos;
    LocalLLM* llm = nullptr;
    Season* season = nullptr;
    int nextEventId = 1, nextLineId = 1, nextAllianceId = 1;
    bool doorsAnimated = true;
    std::vector<float> doorOpen;              // 0..1 per door visual

    // Helpers used by systems
    int addEvent(const std::string& type, const std::string& text, std::vector<int> who, float importance, const std::string& spoiler = "", int camera = 0);
    std::string roomOf(const Vec3& p) const;
    const Room* roomById(const std::string& id) const { return house.room(id); }
    bool goTo(Houseguest& h, const Vec3& target, float speed = 1.3f);
    bool goToRoom(Houseguest& h, const std::string& roomType);
    bool goToSeat(Houseguest& h, const std::string& tagOrType, bool byTag = true, const std::string& room = "");
    bool claimSeat(Houseguest& h, int furniture, int seat);
    void releaseSeat(Houseguest& h);
    void teleport(Houseguest& h, const Vec3& p, float yaw);
    bool arrived(const Houseguest& h) const { return h.path.empty() || h.pathIdx >= h.path.size(); }
    void setActivity(Houseguest& h, Activity a, double duration, const std::string& note = "");
    std::vector<int> listeners(int speaker, bool whisper) const;
    std::vector<int> activeIds() const;
    int activeCount() const;
    Houseguest* byContestant(const std::string& id);
    const Seat* seat(int furniture, int seat) const;
    int cameraForRoom(const std::string& room) const;
    void speak(int speaker, const std::string& text, bool whisper, SpeechStyle style, const std::string& act, double startDelay = 0.2);
    double speakingUntil(int speaker) const;
    void hostSay(const std::string& text);    // JARVIS host announcements (house speakers)
    int hostSpeakerId() const { return 1000; }

    // Social helpers
    Relationship& rel(int a, int b) { return hgs[a].rel[b]; }
    void adjust(int a, int b, float dFriend, float dTrust = 0, float dResent = 0);
    void witnessAll(const Fact& f, const std::vector<int>& who, int source);
    void rememberAll(const std::vector<int>& who, const std::string& text, const std::string& kind, float importance, float valence, int eventId = -1);
    int allianceOf(int a, int b) const;      // id of shared active alliance or -1
    std::vector<int> alliesOf(int a) const;

    // Rendering
    void buildRenderScene(RenderScene& scene, const Vec3& camPos, int maxLayer, int lodBias, const std::string& micLiveFor = "") const;
    void lightingForTime(RenderScene& scene) const;

    // IAudioWorld
    bool speakerInfo(int speaker, SpeakerInfo& out) const override;
    std::string roomType(const std::string& room) const override;

    // Persistence
    Json saveState() const;
    bool loadState(const Json& j, std::string& err);

private:
    void updateNeeds(Houseguest& h, double dt);
    void decide(Houseguest& h);
    void updateMovement(Houseguest& h, double dt);
    void updateAnimation(Houseguest& h, double dt);
    void performActivityTick(Houseguest& h, double dt);
    void juryHouseTick(Houseguest& h);
    std::vector<std::array<Mat4, B_COUNT>> bones_;
};

std::string firstName(const std::string& full);

} // namespace zmf
