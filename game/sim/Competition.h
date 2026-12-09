// WorldFamilyTree RTV - competition engine.
// Results are computed by validated rules from each participant's attributes,
// state and own decisions plus seeded randomness. The producer (JARVIS) chooses the
// competition FORMAT, never the winner.
#pragma once
#include "World.h"

namespace zmf {

enum class CompType { Endurance, Balance, Obstacle, Trivia, TargetToss, Puzzle, Luck };
const char* compTypeName(CompType t);

struct CompParticipant {
    int hg = -1;
    float score = 0;          // higher is better (time-based comps store negative time)
    float progress = 0;       // 0..1 visual progress
    float stamina = 1;        // endurance/balance
    bool out = false, finished = false, dropped = false;
    double outTime = 0;
    std::string status;
    Vec3 station; float stationYaw = 0;
    int answersRight = 0, throws = 0;
    float stumble = 0;
};

struct Ball { Vec3 pos, vel; bool active = true; int owner; float life = 0; };

struct TriviaQ { std::string q, a; std::vector<std::string> options; int eventRef = -1; std::vector<int> witnesses; };

class Competition {
public:
    Competition(World& w, CompType type, const std::string& purpose, const std::vector<int>& players, uint64_t seed);
    void start();
    void update(double dt);
    bool done() const { return finished_; }
    int winner() const { return winner_; }
    std::vector<int> ranking() const;                  // best first
    void draw(RenderScene& sc) const;
    Json liveState() const;
    std::string title, purpose, description;
    CompType type;
    std::vector<CompParticipant> parts;
    double elapsed = 0, timeLimit = 3600;
    std::string commentary;                            // latest notable moment
    std::vector<std::string> log;
    Vec3 origin;                                       // arena centre
private:
    CompParticipant* part(int hg);
    void eliminate(CompParticipant& p, const std::string& why);
    void finish();
    void buildTrivia();
    float attr(int hg, int trait) const { return w_.hgs[hg].pers[trait]; }
    World& w_;
    Rng rng_;
    bool started_ = false, finished_ = false;
    int winner_ = -1;
    double nextTick_ = 0;
    std::vector<Ball> balls_;
    std::vector<TriviaQ> questions_;
    int qIndex_ = -1; double qPhaseUntil_ = 0; int qPhase_ = 0;
    std::vector<int> pendingAnswers_;
    std::vector<std::shared_ptr<Mesh>> props_;
};

} // namespace zmf
