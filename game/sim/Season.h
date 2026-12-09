// WorldFamilyTree RTV - season rules: HOH, nominations, Power of Veto, eviction,
// jury, finale, reunion and twists. Every outcome comes from competition results
// or the houseguests' own decisions; the producer only chooses formats and twists.
#pragma once
#include "World.h"
#include "Competition.h"
#include <memory>

namespace zmf {

enum class Phase { MoveIn, HohComp, Nominations, VetoPlayers, VetoComp, VetoMeeting, Campaign, Eviction, Finale, Reunion, Complete };
const char* phaseName(Phase p);

struct SeasonConfig {
    std::string title = "WORLDFAMILYTREE BIG BROTHER - GENERATIONS";
    int seasonNumber = 1;
    int juryStartsAt = 9;           // jury begins when this many houseguests remain
    int finalists = 2;
    bool twistSecretRoom = true;    // an evictee may be secretly kept in the secret room
    bool twistDoubleEviction = true;
    bool twistHiddenImmunity = true;
    // Schedule (hours of day, sim time)
    float hohCompHour = 20.f, nominationHour = 15.f, vetoCompHour = 14.f, vetoMeetingHour = 12.f, evictionHour = 20.f;
    uint64_t seed = 7;
};

struct CeremonyStep { double at; std::string kind; int a = -1, b = -1; std::string text; };

struct WeekRecord {
    int week = 0;
    int hoh = -1, vetoWinner = -1, evicted = -1, saved = -1, renom = -1;
    std::vector<int> nominees, finalNominees, vetoPlayers;
    bool vetoUsed = false, doubleEviction = false;
    std::vector<std::pair<int, int>> votes;   // voter, choice
    std::string hohComp, vetoComp;
    Json toJson() const;
    static WeekRecord fromJson(const Json& j);
};

class Season {
public:
    Season(World& w, const SeasonConfig& cfg);
    void start();
    void update(double dt);
    void draw(RenderScene& sc) const;

    // Queries used by the houseguest AI
    bool isNominee(int hg) const;
    float strategicPressure(int hg) const;
    bool houseAccessible() const { return phase_ != Phase::HohComp && phase_ != Phase::VetoComp; }
    bool requestDiary(int hg);
    void endDiary(int hg);
    bool campaigning() const { return phase_ == Phase::Campaign || phase_ == Phase::VetoMeeting || phase_ == Phase::Nominations; }

    // State
    SeasonConfig cfg;
    int week = 1;
    int hoh = -1, outgoingHoh = -1, vetoHolder = -1;
    std::vector<int> nominees;
    std::vector<WeekRecord> history;
    std::vector<int> jury;
    int winner = -1, runnerUp = -1, americasFavorite = -1;
    std::vector<std::pair<int, int>> juryVotes;
    Phase phase() const { return phase_; }
    const Competition* competition() const { return comp_.get(); }
    std::string statusLine() const;
    std::string nextEventLabel() const;
    double nextEventTime() const { return phaseAt_; }
    int diaryOccupant() const { return diaryUser_; }
    std::string twistLog;

    // Producer controls (format, not outcome)
    void forceNextPhase();          // skip waiting (for testing / broadcast mode)
    bool setNextCompType(const std::string& purpose, CompType t);

    Json save() const;
    void load(const Json& j);
    Json toJson(bool spoilerFree) const;

private:
    void enter(Phase p, double at);
    void beginHoh();
    void beginNominations();
    void beginVetoPlayers();
    void beginVetoComp();
    void beginVetoMeeting();
    void beginEviction();
    void beginFinale();
    void beginReunion();
    void finishCompetition();
    void gatherAll(const std::string& roomType, const std::string& seatTag);
    void releaseAll();
    std::vector<int> chooseNominees(int hohIdx, int count, const std::vector<int>& exclude);
    int evaluateTarget(int hg, const std::vector<int>& candidates) const;  // who hg most wants gone
    int voteFor(int voter, const std::vector<int>& noms) const;
    void evict(int hg, bool secretRoom);
    void returnFromSecretRoom();
    void maybeHideImmunity();
    CompType pickCompType(const std::string& purpose);
    double nextTimeAtHour(float hour, double minDelay = 600) const;
    void runSteps(double dt);
    void announce(const std::string& text);

    World& w_;
    Rng rng_;
    Phase phase_ = Phase::MoveIn;
    double phaseAt_ = 0;            // when the current/next phase action happens
    bool phaseStarted_ = false;
    std::unique_ptr<Competition> comp_;
    std::string compPurpose_;
    std::vector<CeremonyStep> steps_;
    size_t stepIdx_ = 0;
    int diaryUser_ = -1;
    std::vector<int> diaryQueue_;
    bool doubleThisWeek_ = false, secretRoomUsed_ = false, immunityHidden_ = false, doubleDone_ = false;
    int secretGuest_ = -1; double secretReturnAt_ = 0;
    std::map<std::string, CompType> forcedType_;
    std::vector<CompType> recentTypes_;
    WeekRecord cur_;
    int finalPart_ = 0;
};

} // namespace zmf
