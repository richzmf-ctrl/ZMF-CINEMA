// WorldFamilyTree RTV - autonomous conversations.
//
// Conversations are sequences of dialogue ACTS chosen by each speaker's own state
// (personality, relationships, knowledge, goals). Acts have deterministic effects on
// relationships and knowledge; their wording is produced by a surface realiser:
// the built-in JARVIS grammar (combinatorial templates filled from live state) or,
// when enabled and available, a local llama.cpp model. No conversation is scripted.
#pragma once
#include "World.h"
#include <future>

namespace zmf {

enum class Act {
    Greet, Intro, SmallTalk, Joke, Laugh, Story, Ask, Answer, Compliment, Agree, Disagree, Sympathize,
    GameTalk, ShareTarget, ProposeAlliance, AcceptAlliance, DeclineAlliance, CheckIn, Reveal, Campaign, Lobby,
    Deal, AcceptDeal, Argue, Defend, Apologize, Forgive, Comfort, Flirt, Goodbye, JuryTalk
};
const char* actName(Act a);

struct Conversation {
    int id = 0;
    std::vector<int> members;
    int initiator = -1, target = -1;
    bool strategic = false, whisper = false, jury = false;
    bool active = false;                // false while gathering
    double started = 0, gatherDeadline = 0, nextTurn = 0;
    int turns = 0, maxTurns = 8, lastSpeaker = -1;
    Act lastAct = Act::Greet; int lastActBy = -1;
    // pending proposal / question awaiting an answer
    int pendingTo = -1, pendingFrom = -1, pendingSubject = -1; Act pendingAct = Act::Greet;
    std::vector<int> proposedMembers;
    bool lastWasResponse = false;      // the current line answers someone (does not demand a reply)
    std::string room, reason;
    Vec3 meetPoint; bool movingToPrivate = false;
    std::vector<int> topicsUsed;
    // async LLM realisation
    bool waitingLLM = false; double llmDeadlineReal = 0; std::future<std::string> llmFuture;
    int llmSpeaker = -1; bool llmWhisper = false; Act llmAct = Act::Greet; std::string llmFallback;
};

class ConversationSystem {
public:
    explicit ConversationSystem(World& w) : w_(w) {}
    bool tryInitiate(int hg);
    // Directed conversations used by the season (campaigning, HOH meetings, jury questions).
    bool startWith(int a, const std::vector<int>& others, bool strategic, const std::string& reason);
    void update(double dt);
    void leave(int hg);
    void endAll(const std::vector<int>& hgs);
    void reset();
    int activeCount() const;
    const std::vector<Conversation>& list() const { return convs_; }
    std::string diaryMonologue(int hg);
    std::string juryQuestion(int juror, int finalist);
    std::string juryAnswer(int finalist, int juror);
    std::string finalSpeech(int finalist);
    std::string campaignSpeech(int nominee);
    std::string nominationSpeech(int hoh, int nominee, bool first);
    std::string vetoSpeech(int holder, bool use, int saved);
    std::string voteStatement(int voter, int evictee);
    std::string reunionAnswer(int hg, int about);
    std::string realize(Act act, int s, int l, Conversation& c, int subject = -1);  // public for tests
private:
    Conversation* find(int id);
    Act chooseAct(Conversation& c, int s, int& listener, int& subject);
    void apply(Conversation& c, Act a, int s, int l, int subject, const std::vector<int>& heard);
    void say(Conversation& c, int s, int l, Act a, int subject);
    std::string pick(Houseguest& h, const std::string& key, const std::vector<std::string>& variants);
    std::string topicLine(Conversation& c, int s, int l);
    bool privateEnough(const Conversation& c) const;
    bool recentArgument(int a, int b, double hours) const;
    std::string allianceName();
    World& w_;
    std::vector<Conversation> convs_;
    int nextId_ = 1;
};

} // namespace zmf
