#include "Season.h"
#include "Conversation.h"
#include "core/Log.h"
#include <algorithm>
#include <cmath>

namespace zmf {

const char* phaseName(Phase p) {
    static const char* n[] = {"Move-in", "HOH Competition", "Nomination Ceremony", "Veto Player Pick", "Power of Veto Competition", "Veto Meeting",
                              "Campaigning", "Live Eviction", "Finale", "Reunion", "Season Complete"};
    return n[int(p)];
}

Json WeekRecord::toJson() const {
    Json j = Json::object();
    auto arr = [](const std::vector<int>& v) { Json a = Json::array(); for (int x : v) a.push(x); return a; };
    j["week"] = week; j["hoh"] = hoh; j["veto"] = vetoWinner; j["evicted"] = evicted; j["saved"] = saved; j["renom"] = renom;
    j["nominees"] = arr(nominees); j["finalNominees"] = arr(finalNominees); j["vetoPlayers"] = arr(vetoPlayers);
    j["vetoUsed"] = vetoUsed; j["double"] = doubleEviction; j["hohComp"] = hohComp; j["vetoComp"] = vetoComp;
    Json v = Json::array(); for (auto& p : votes) { Json o = Json::array(); o.push(p.first); o.push(p.second); v.push(o); } j["votes"] = v;
    return j;
}
WeekRecord WeekRecord::fromJson(const Json& j) {
    WeekRecord w;
    auto arr = [](const Json& a) { std::vector<int> v; for (auto& x : a.items()) v.push_back(x.i()); return v; };
    w.week = j.get("week").i(); w.hoh = j.get("hoh").i(-1); w.vetoWinner = j.get("veto").i(-1); w.evicted = j.get("evicted").i(-1);
    w.saved = j.get("saved").i(-1); w.renom = j.get("renom").i(-1);
    w.nominees = arr(j.get("nominees")); w.finalNominees = arr(j.get("finalNominees")); w.vetoPlayers = arr(j.get("vetoPlayers"));
    w.vetoUsed = j.get("vetoUsed").boolean(); w.doubleEviction = j.get("double").boolean(); w.hohComp = j.get("hohComp").str(); w.vetoComp = j.get("vetoComp").str();
    for (auto& p : j.get("votes").items()) w.votes.push_back({p[0].i(), p[1].i()});
    return w;
}

Season::Season(World& w, const SeasonConfig& c) : cfg(c), w_(w), rng_(c.seed) {}

void Season::announce(const std::string& text) { w_.hostSay(text); }

double Season::nextTimeAtHour(float hour, double minDelay) const {
    double t = w_.time + minDelay;
    double dayStart = std::floor(t / 86400.0) * 86400.0;
    double cand = dayStart + hour * 3600.0;
    if (cand < t) cand += 86400.0;
    return cand;
}

void Season::start() {
    if (w_.time < 1) w_.time = 10 * 3600;   // Day 1, 10:00 move-in
    week = 1;
    cur_ = WeekRecord(); cur_.week = 1;
    phase_ = Phase::MoveIn; phaseStarted_ = false; phaseAt_ = w_.time + 5;
    // Pre-choose twist timing (JARVIS Twist Designer, pre-approved twists only).
    if (cfg.twistHiddenImmunity && (int)w_.hgs.size() >= 8) {
        static const char* rooms[] = {"kitchen", "pantry", "storage", "lounge", "bedroom", "yard"};
        auto rs = w_.house.roomsOfType(rooms[rng_.irange(0, 5)]);
        if (!rs.empty()) immunityRoom_ = rs[0]->id;
    }
    twistLog = "Twists planned: ";
    if (cfg.twistSecretRoom) twistLog += "secret room; ";
    if (cfg.twistDoubleEviction) twistLog += "double eviction; ";
    if (!immunityRoom_.empty()) twistLog += "hidden immunity token; ";
}

// ---------------------------------------------------------------- queries
int Season::jurySize() const {
    if (cfg.jurySize > 0) return cfg.jurySize;
    int n = (int)w_.hgs.size();
    return n >= 14 ? 9 : n >= 10 ? 7 : 5;
}

bool Season::isNominee(int hg) const { return std::find(nominees.begin(), nominees.end(), hg) != nominees.end(); }

float Season::strategicPressure(int hg) const {
    float p = 0.15f + 0.25f * (1.f - float(w_.activeCount()) / std::max<size_t>(1, w_.hgs.size()));
    if (phase_ == Phase::Campaign || phase_ == Phase::Eviction || phase_ == Phase::VetoMeeting) p += 0.3f;
    if (phase_ == Phase::Nominations) p += 0.25f;
    if (isNominee(hg)) p += 0.5f;
    if (hoh == hg) p += 0.2f;
    if (week == 1 && phase_ <= Phase::HohComp) p *= 0.4f;   // first days are mostly social
    return clampf(p, 0, 1);
}

bool Season::requestDiary(int hg) {
    if (diaryUser_ >= 0 || inCeremony() || (comp_ && !comp_->done())) return false;
    Houseguest& h = w_.hgs[hg];
    if (!w_.goToSeat(h, "diary_chair")) return false;
    diaryUser_ = hg; diarySpoken_ = false;
    w_.setActivity(h, Activity::Diary, 420, "diary room");
    return true;
}

void Season::endDiary(int hg) { if (diaryUser_ == hg) diaryUser_ = -1; }

std::string Season::statusLine() const {
    std::string s = strf("Week %d | %s", week, phaseName(phase_));
    if (hoh >= 0) s += " | HOH: " + w_.hgs[hoh].first;
    if (!nominees.empty()) { s += " | Nominees:"; for (int n : nominees) s += " " + w_.hgs[n].first; }
    if (vetoHolder >= 0) s += " | POV: " + w_.hgs[vetoHolder].first;
    return s;
}

std::string Season::nextEventLabel() const {
    if (phase_ == Phase::Complete) return "Season complete";
    double dt = phaseAt_ - w_.time;
    if (phaseStarted_) return std::string(phaseName(phase_)) + " (in progress)";
    int day = int(phaseAt_ / 86400) + 1; float hr = float(std::fmod(phaseAt_, 86400.0) / 3600.0);
    return strf("%s - Day %d %02d:%02d (in %dh%02dm)", phaseName(phase_), day, int(hr), int((hr - int(hr)) * 60), int(std::max(0.0, dt) / 3600), int(std::max(0.0, dt) / 60) % 60);
}

void Season::forceNextPhase() { if (!phaseStarted_) phaseAt_ = w_.time; }

bool Season::setNextCompType(const std::string& purpose, CompType t) { forcedType_[purpose] = t; return true; }

// ---------------------------------------------------------------- AI judgements
int Season::evaluateTarget(int hg, const std::vector<int>& cands) const {
    const Houseguest& h = w_.hgs[hg];
    int best = -1; float bestScore = -1e9;
    for (int c : cands) {
        if (c == hg) continue;
        const Relationship& r = h.rel[c];
        const Houseguest& o = w_.hgs[c];
        int fans = 0; for (auto& x : w_.hgs) if (x.active && x.idx != c && x.rel[c].friendship > 0.4f) fans++;
        float threat = o.compWins * 0.07f + fans * 0.025f + o.pers[T_STRATEGY] * 0.05f * r.familiarity;
        float score = -r.opinion() + threat * (0.4f + h.pers[T_STRATEGY]) + (h.targetOut == c ? 0.35f : 0);
        // What trusted people have told me about c wanting me out.
        for (auto& f : h.knowledge) if (f.type == FactType::WantsOut && f.a == c && f.b == hg) score += 0.3f * f.confidence;
        if (w_.allianceOf(hg, c) >= 0) score -= 0.4f * h.pers[T_LOYALTY] + 0.2f;
        for (auto& f : h.knowledge) if (f.type == FactType::Promise && ((f.a == hg && f.b == c) || (f.a == c && f.b == hg)) && f.c == 1) score -= 0.5f * h.pers[T_LOYALTY];
        score += const_cast<Rng&>(rng_).range(-0.08f, 0.08f);
        if (score > bestScore) { bestScore = score; best = c; }
    }
    return best;
}

std::vector<int> Season::chooseNominees(int hohIdx, int count, const std::vector<int>& exclude) {
    std::vector<int> cands;
    for (auto& h : w_.hgs) if (h.active && h.idx != hohIdx && std::find(exclude.begin(), exclude.end(), h.idx) == exclude.end()) cands.push_back(h.idx);
    std::vector<int> out;
    for (int k = 0; k < count && !cands.empty(); k++) {
        int t = evaluateTarget(hohIdx, cands);
        if (t < 0) break;
        out.push_back(t);
        cands.erase(std::remove(cands.begin(), cands.end(), t), cands.end());
    }
    return out;
}

int Season::voteFor(int voter, const std::vector<int>& noms) const {
    const Houseguest& v = w_.hgs[voter];
    int best = -1; float bestScore = -1e9;
    for (int n : noms) {
        const Relationship& r = v.rel[n];
        float s = -r.opinion();
        // Campaign promises made to this nominee weigh on loyal voters.
        for (auto& f : v.knowledge) if (f.type == FactType::Promise && f.a == voter && f.b == n) s -= 0.25f * (0.5f + v.pers[T_LOYALTY]);
        if (w_.allianceOf(voter, n) >= 0) s -= 0.35f;
        if (v.targetOut == n) s += 0.3f;
        // Strategic voters consider competition threat.
        s += w_.hgs[n].compWins * 0.06f * v.pers[T_STRATEGY];
        // Voting with the HOH keeps you safe (unless you dislike the HOH).
        if (hoh >= 0 && hoh != voter) {
            for (auto& f : v.knowledge) if (f.type == FactType::WantsOut && f.a == hoh && f.b == n) s += 0.15f * clampf(v.rel[hoh].opinion() + 0.5f, 0, 1);
        }
        s += const_cast<Rng&>(rng_).range(-0.1f, 0.1f) * (0.5f + v.pers[T_IMPULSIVENESS]);
        if (s > bestScore) { bestScore = s; best = n; }
    }
    return best;
}

CompType Season::pickCompType(const std::string& purpose) {
    auto it = forcedType_.find(purpose);
    if (it != forcedType_.end()) { CompType t = it->second; forcedType_.erase(it); return t; }
    std::vector<std::pair<CompType, float>> w = {{CompType::Endurance, purpose == "HOH" ? 1.2f : 0.5f}, {CompType::Balance, 0.9f}, {CompType::Obstacle, 1.f},
                                                  {CompType::Trivia, week >= 2 ? 1.1f : 0.1f}, {CompType::TargetToss, 0.9f}, {CompType::Puzzle, 1.f}, {CompType::Luck, 0.3f}};
    for (auto& p : w) for (size_t k = 0; k < recentTypes_.size() && k < 3; k++) if (recentTypes_[recentTypes_.size() - 1 - k] == p.first) p.second *= 0.15f;
    float tot = 0; for (auto& p : w) tot += p.second;
    float x = rng_.range(0, tot);
    for (auto& p : w) { if ((x -= p.second) < 0) { recentTypes_.push_back(p.first); return p.first; } }
    return CompType::Obstacle;
}

// ---------------------------------------------------------------- scheduling
void Season::enter(Phase p, double at) { phase_ = p; phaseAt_ = at; phaseStarted_ = false; steps_.clear(); stepIdx_ = 0; }

void Season::gatherAll(const std::string& roomType, const std::string& seatTag) {
    std::vector<int> act = w_.activeIds();
    w_.convos->endAll(act);
    const Room* r = w_.house.roomOfType(roomType);
    for (int i : act) {
        Houseguest& h = w_.hgs[i];
        if (diaryUser_ == i) diaryUser_ = -1;
        w_.releaseSeat(h);
        h.act = Activity::Ceremony; h.actUntil = 1e18;
        bool ok = false;
        if (isNominee(i)) ok = w_.goToSeat(h, "eviction_couch", true, r ? r->id : "");
        if (!ok && !seatTag.empty()) ok = w_.goToSeat(h, seatTag, true, r ? r->id : "");
        if (!ok) ok = w_.goToSeat(h, "couch", true, r ? r->id : "");
        if (!ok && r) {
            for (int k = 0; k < 8 && !ok; k++) {
                Vec3 p(rng_.range(r->x0 + 1, r->x1 - 1), w_.house.levelY(r->level), rng_.range(r->z0 + 1.5f, r->z1 - 1));
                if (w_.nav.walkableAt(r->level, p.x, p.z)) ok = w_.goTo(h, p);
            }
        }
        h.act = Activity::Ceremony; h.actUntil = 1e18;
    }
}

void Season::releaseAll() {
    for (auto& h : w_.hgs) {
        if (h.act == Activity::Ceremony || h.act == Activity::Compete || h.act == Activity::Spectate) {
            if (!h.active && !h.juror && !h.inSecretRoom) continue;
            h.act = Activity::Idle; h.actUntil = 0; h.nextDecision = w_.time + rng_.range(1, 20);
            h.anim.pose = PoseType::Stand; w_.releaseSeat(h);
            if (h.pos.y > 0.5f && w_.roomType(h.currentRoom) == "arena") h.pos.y = 0;
        }
    }
}

static bool allArrived(World& w, const std::vector<int>& ids) { for (int i : ids) if (!w.arrived(w.hgs[i])) return false; return true; }

void Season::runSteps(double) {
    if (stepIdx_ >= steps_.size()) return;
    CeremonyStep& s = steps_[stepIdx_];
    if (w_.time < nextStepAt_) return;
    // Wait until nobody is talking.
    if (w_.speakingUntil(w_.hostSpeakerId()) > w_.time) { nextStepAt_ = w_.speakingUntil(w_.hostSpeakerId()) + s.gap * 0.5; return; }
    for (auto& h : w_.hgs) if (w_.speakingUntil(h.idx) > w_.time) { nextStepAt_ = w_.speakingUntil(h.idx) + 0.4; return; }
    if (s.waitFor && !s.waitFor() && w_.time - stepStarted_ < s.timeout) return;
    if (s.fn) s.fn();
    stepIdx_++;
    stepStarted_ = w_.time;
    if (stepIdx_ < steps_.size()) nextStepAt_ = w_.time + steps_[stepIdx_].gap;
}

// ---------------------------------------------------------------- main update
void Season::update(double dt) {
    // Diary room sessions: speak once seated.
    if (diaryUser_ >= 0) {
        Houseguest& h = w_.hgs[diaryUser_];
        if (h.act != Activity::Diary) diaryUser_ = -1;
        else if (!diarySpoken_ && h.seated) {
            diarySpoken_ = true;
            std::string text = w_.convos->diaryMonologue(diaryUser_);
            w_.speak(diaryUser_, text, false, h.stress > 0.6f ? SpeechStyle::Sad : SpeechStyle::Normal, "diary", 0.5);
            h.lastDiary = w_.time; h.diarySessions++;
            int ev = w_.addEvent("diary", h.first + " visits the Diary Room.", {diaryUser_}, 0.45f, text, w_.cameraForRoom("diary"));
            h.remember({w_.time, "Talked to the Diary Room.", "diary", {}, 0.1f, 0, ev});
            h.actUntil = std::min(h.actUntil, w_.speakingUntil(diaryUser_) + 8);
        }
    }
    // Evictees walking out of the house.
    for (size_t i = 0; i < leaving_.size();) {
        Houseguest& h = w_.hgs[leaving_[i]];
        if (w_.arrived(h)) {
            if (h.inSecretRoom) {
                const Room* sr = w_.house.roomOfType("secret");
                if (sr) w_.teleport(h, w_.nav.nearestWalkable(sr->center(w_.house.levelY(sr->level))), 0);
                h.act = Activity::SecretRoom; h.actUntil = 0; h.nextDecision = w_.time + 30;
            } else if (h.juror) {
                const Room* jr = w_.house.roomOfType("jury");
                if (jr) w_.teleport(h, w_.nav.nearestWalkable(jr->center(0)), 0);
                h.act = Activity::Jury; h.actUntil = 0; h.nextDecision = w_.time + 30;
            } else {
                h.act = Activity::Idle; h.pos = Vec3(15, 0, -12); // off set: not rendered (inactive)
            }
            leaving_.erase(leaving_.begin() + i);
        } else i++;
    }
    // Secret room return.
    if (secretGuest_ >= 0 && w_.time >= secretReturnAt_ && !inCeremony() && !(comp_ && !comp_->done())) returnFromSecretRoom();
    // Hidden immunity search.
    if (!immunityRoom_.empty() && !immunityHidden_ && week >= 2) immunityHidden_ = true;
    if (immunityHidden_ && !immunityRoom_.empty()) {
        for (auto& h : w_.hgs) {
            if (!h.active || h.currentRoom != immunityRoom_ || h.act == Activity::Sleep || h.act == Activity::Ceremony) continue;
            if (rng_.chance(float(dt) * 0.00004f * (0.5f + h.pers[T_INTELLIGENCE] + h.pers[T_RISK]))) {
                h.hasHiddenImmunity = true;
                std::string rn = w_.house.room(immunityRoom_)->name;
                immunityRoom_.clear();
                int ev = w_.addEvent("twist_found", h.first + " finds something hidden in the " + rn + ".", {h.idx}, 0.8f, "Hidden immunity token found by " + h.name);
                h.remember({w_.time, "I found the hidden immunity token. Nobody can know.", "secret", {}, 1.f, 0.9f, ev});
                twistLog += "Immunity token found (" + h.first + "). ";
                break;
            }
        }
    }
    // Competitions in progress.
    if (comp_) {
        if (!comp_->done()) { comp_->update(dt); return; }
        if (!compFinalized_) { compFinalized_ = true; compDoneAt_ = w_.time; announce(comp_->commentary); }
        if (w_.time - compDoneAt_ > 12 && w_.speakingUntil(w_.hostSpeakerId()) < w_.time) finishCompetition();
        return;
    }
    if (inCeremony()) { runSteps(dt); if (!inCeremony()) { /* ceremony finished; the last step sets the next phase */ } return; }
    if (phase_ == Phase::Complete) return;
    if (!phaseStarted_ && w_.time >= phaseAt_) {
        phaseStarted_ = true;
        switch (phase_) {
            case Phase::MoveIn: {
                steps_.clear(); stepIdx_ = 0; nextStepAt_ = w_.time + 2;
                gatherAll("living", "couch");
                std::vector<int> all = w_.activeIds();
                steps_.push_back({2, nullptr, [this, all] { return allArrived(w_, all); }, 240});
                steps_.push_back({1, [this] { announce("Welcome, houseguests, to " + cfg.title + ". This house is your home now. Get to know each other. The first Head of Household competition is tonight."); }});
                steps_.push_back({2, [this] { w_.addEvent("move_in", "The houseguests move in and meet for the first time.", w_.activeIds(), 0.9f); releaseAll(); enter(Phase::HohComp, nextTimeAtHour(cfg.hohCompHour, 3600)); }});
                break;
            }
            case Phase::HohComp: beginHoh(); break;
            case Phase::Nominations: beginNominations(); break;
            case Phase::VetoPlayers: beginVetoPlayers(); break;
            case Phase::VetoComp: beginVetoComp(); break;
            case Phase::VetoMeeting: beginVetoMeeting(); break;
            case Phase::Campaign: enter(Phase::Eviction, nextTimeAtHour(cfg.evictionHour, 600)); break;
            case Phase::Eviction: beginEviction(); break;
            case Phase::Finale: beginFinale(); break;
            case Phase::Reunion: beginReunion(); break;
            case Phase::Complete: break;
        }
    }
}

// ---------------------------------------------------------------- HOH
void Season::beginHoh() {
    int n = w_.activeCount();
    if (n <= 3) { enter(Phase::Finale, w_.time + 60); phaseStarted_ = false; return; }
    if (secretGuest_ >= 0 && n <= 5) returnFromSecretRoom();
    std::vector<int> players;
    for (int i : w_.activeIds()) if (i != outgoingHoh || n <= 4) players.push_back(i);
    compPurpose_ = "HOH";
    CompType t = pickCompType("HOH");
    gatherAll("arena", "");
    comp_ = std::make_unique<Competition>(w_, t, "HOH", players, rng_.next());
    compFinalized_ = false;
    comp_->start();
    cur_.hohComp = comp_->title + " (" + compTypeName(t) + ")";
    for (int i : w_.activeIds()) if (std::find(players.begin(), players.end(), i) == players.end()) {
        // outgoing HOH watches from the side of the arena
        Houseguest& h = w_.hgs[i]; h.act = Activity::Spectate; w_.teleport(h, w_.nav.nearestWalkable(comp_->origin + Vec3(8, 0, 6)), PI);
    }
    announce(strf("Houseguests, it's time for the Head of Household competition: %s. %s", comp_->title.c_str(), comp_->description.c_str()));
    w_.addEvent("competition_start", "Head of Household competition begins: " + comp_->title + ".", players, 0.85f, "", 14);
}

void Season::beginVetoComp() {
    if (cur_.vetoPlayers.empty()) beginVetoPlayers();
    compPurpose_ = "POV";
    CompType t = pickCompType("POV");
    gatherAll("arena", "");
    comp_ = std::make_unique<Competition>(w_, t, "POV", cur_.vetoPlayers, rng_.next());
    compFinalized_ = false;
    comp_->start();
    cur_.vetoComp = comp_->title + " (" + compTypeName(t) + ")";
    for (int i : w_.activeIds()) if (std::find(cur_.vetoPlayers.begin(), cur_.vetoPlayers.end(), i) == cur_.vetoPlayers.end()) {
        Houseguest& h = w_.hgs[i]; h.act = Activity::Spectate; w_.teleport(h, w_.nav.nearestWalkable(comp_->origin + Vec3(rng_.range(6, 10), 0, rng_.range(4, 7))), PI);
    }
    announce("The Power of Veto competition begins now: " + comp_->title + ". " + comp_->description);
    w_.addEvent("competition_start", "Power of Veto competition begins: " + comp_->title + ".", cur_.vetoPlayers, 0.8f, "", 14);
}

void Season::finishCompetition() {
    int win = comp_->winner();
    std::string purpose = compPurpose_;
    std::vector<int> parts; for (auto& p : comp_->parts) parts.push_back(p.hg);
    // Everyone who competed remembers it; competition respect grows toward the winner.
    if (win >= 0) {
        w_.hgs[win].compWins++;
        for (int p : parts) if (p != win) { Relationship& r = w_.rel(p, win); r.compRespect = clampf(r.compRespect + 0.1f, 0, 1); r.respect = clampf(r.respect + 0.04f, 0, 1); }
    }
    std::string title = comp_->title;
    comp_.reset();
    releaseAll();
    if (win < 0) { enter(phase_, w_.time + 600); return; }
    if (purpose == "HOH") {
        outgoingHoh = hoh;
        hoh = win; cur_.hoh = win; w_.hgs[win].hohWins++;
        int ev = w_.addEvent("hoh_win", w_.hgs[win].first + " wins Head of Household!", {win}, 0.95f, "", 14);
        w_.rememberAll(w_.activeIds(), w_.hgs[win].first + " won HOH in " + title + ".", "competition", 0.7f, 0.f, ev);
        w_.hgs[win].remember({w_.time, "I won Head of Household!", "competition", {}, 1.f, 0.9f, ev});
        w_.hgs[win].happiness = 1;
        announce(w_.hgs[win].first + ", congratulations, you are the new Head of Household.");
        if (finalPart_ == 1) {   // final HOH: immediately choose who to take to the end
            finalPart_ = 2;
            enter(Phase::Finale, w_.time + 120);
            return;
        }
        if (doubleThisWeek_) enter(Phase::Nominations, w_.time + 1200);
        else enter(Phase::Nominations, nextTimeAtHour(cfg.nominationHour, 6 * 3600));
    } else if (purpose == "POV") {
        vetoHolder = win; cur_.vetoWinner = win; w_.hgs[win].vetoWins++;
        int ev = w_.addEvent("veto_win", w_.hgs[win].first + " wins the Power of Veto!", {win}, 0.9f, "", 14);
        w_.rememberAll(w_.activeIds(), w_.hgs[win].first + " won the Power of Veto.", "competition", 0.6f, 0.f, ev);
        announce(w_.hgs[win].first + " has won the Power of Veto.");
        if (doubleThisWeek_) enter(Phase::VetoMeeting, w_.time + 900);
        else enter(Phase::VetoMeeting, nextTimeAtHour(cfg.vetoMeetingHour, 12 * 3600));
    }
}

// ---------------------------------------------------------------- Nominations
void Season::beginNominations() {
    if (hoh < 0 || !w_.hgs[hoh].active) { enter(Phase::HohComp, w_.time + 60); return; }
    int count = w_.activeCount() <= 4 ? 2 : 2;
    steps_.clear(); stepIdx_ = 0; nextStepAt_ = w_.time + 2;
    gatherAll("living", "couch");
    std::vector<int> all = w_.activeIds();
    int h = hoh;
    steps_.push_back({2, nullptr, [this, all] { return allArrived(w_, all); }, 300});
    steps_.push_back({1, [this, h] { announce("This is the nomination ceremony. It is my responsibility as Head of Household to nominate two houseguests for eviction."); (void)h; }});
    steps_.push_back({1.5, [this, h, count] {
        // The decision is made now from the HOH's current state (it may have changed since last night).
        auto noms = chooseNominees(h, count, {});
        nominees = noms; cur_.nominees = noms;
        for (int n : noms) { w_.hgs[n].nominations++; w_.hgs[n].stress = clampf(w_.hgs[n].stress + 0.4f, 0, 1); }
        if (!noms.empty()) w_.hgs[h].targetOut = noms[0];
    }});
    for (int k = 0; k < count; k++) {
        steps_.push_back({2.5, [this, h, k] {
            if (k >= (int)nominees.size()) return;
            int n = nominees[k];
            w_.speak(h, w_.convos->nominationSpeech(h, n, k == 0), false, SpeechStyle::Calm, "nomination");
            Houseguest& nh = w_.hgs[n]; nh.anim.expr = Expression::Surprised;
            w_.rel(n, h).resentment = clampf(w_.rel(n, h).resentment + 0.3f, 0, 1);
            w_.rel(n, h).friendship = clampf(w_.rel(n, h).friendship - 0.15f, -1, 1);
            if (w_.allianceOf(n, h) >= 0) { w_.rel(n, h).betrayal = clampf(w_.rel(n, h).betrayal + 0.5f, 0, 1); w_.hgs[n].anger = 0.7f; }
            w_.hgs[n].targetOut = h;
        }});
    }
    steps_.push_back({2, [this, h] {
        std::string names; for (size_t i = 0; i < nominees.size(); i++) names += (i ? " and " : "") + w_.hgs[nominees[i]].first;
        std::vector<int> who = {h}; who.insert(who.end(), nominees.begin(), nominees.end());
        int ev = w_.addEvent("nomination", w_.hgs[h].first + " nominates " + names + " for eviction.", who, 1.f, "", 1);
        w_.rememberAll(w_.activeIds(), w_.hgs[h].first + " nominated " + names + ".", "ceremony", 0.8f, -0.2f, ev);
        announce("This nomination ceremony is adjourned.");
    }});
    steps_.push_back({3, [this] {
        releaseAll();
        if (doubleThisWeek_) enter(Phase::VetoPlayers, w_.time + 600);
        else enter(Phase::VetoPlayers, nextTimeAtHour(cfg.vetoCompHour - 3, 8 * 3600));
    }});
}

void Season::beginVetoPlayers() {
    std::vector<int> players;
    if (hoh >= 0) players.push_back(hoh);
    for (int n : nominees) players.push_back(n);
    std::vector<int> pool; for (int i : w_.activeIds()) if (std::find(players.begin(), players.end(), i) == players.end()) pool.push_back(i);
    rng_.shuffle(pool);   // random draw of veto players (a game mechanic, not a producer choice)
    for (int i = 0; i < (int)pool.size() && players.size() < 6; i++) players.push_back(pool[i]);
    cur_.vetoPlayers = players;
    std::string names; for (int p : players) names += (names.empty() ? "" : ", ") + w_.hgs[p].first;
    w_.addEvent("veto_players", "Veto players drawn: " + names + ".", players, 0.6f);
    announce("The players in this week's Power of Veto competition are " + names + ".");
    if (doubleThisWeek_) enter(Phase::VetoComp, w_.time + 300);
    else enter(Phase::VetoComp, nextTimeAtHour(cfg.vetoCompHour, 1800));
}

// ---------------------------------------------------------------- Veto meeting
void Season::beginVetoMeeting() {
    if (vetoHolder < 0 || !w_.hgs[vetoHolder].active) { enter(Phase::Campaign, w_.time + 60); return; }
    steps_.clear(); stepIdx_ = 0; nextStepAt_ = w_.time + 2;
    gatherAll("living", "couch");
    std::vector<int> all = w_.activeIds();
    int v = vetoHolder;
    steps_.push_back({2, nullptr, [this, all] { return allArrived(w_, all); }, 300});
    steps_.push_back({1, [this, v] { w_.speak(v, "This is the veto meeting. I have the power to veto one of the nominations. Each nominee may give me a reason to use it.", false, SpeechStyle::Calm, "veto_meeting"); }});
    for (int n : nominees) if (n != v) steps_.push_back({1.5, [this, n] { w_.speak(n, w_.convos->campaignSpeech(n), false, SpeechStyle::Normal, "veto_plea"); }});
    steps_.push_back({2, [this, v] {
        // Decide.
        Houseguest& H = w_.hgs[v];
        int save = -1;
        if (isNominee(v)) save = v;
        else {
            float best = 0.3f;
            for (int n : nominees) {
                float o = H.rel[n].opinion() + (w_.allianceOf(v, n) >= 0 ? 0.35f : 0) - (H.targetOut == n ? 0.5f : 0);
                // Using the veto against the HOH's wishes is risky; cautious players weigh it.
                if (hoh >= 0) o -= (1 - H.pers[T_RISK]) * 0.15f * clampf(H.rel[hoh].opinion() + 0.5f, 0, 1);
                if (o > best) { best = o; save = n; }
            }
        }
        bool use = save >= 0;
        w_.speak(v, w_.convos->vetoSpeech(v, use, save), false, SpeechStyle::Calm, "veto_decision");
        cur_.vetoUsed = use; cur_.saved = save;
        if (use) {
            nominees.erase(std::remove(nominees.begin(), nominees.end(), save), nominees.end());
            w_.adjust(save, v, 0.35f, 0.25f); w_.rel(save, v).loyalty = clampf(w_.rel(save, v).loyalty + 0.3f, 0, 1);
            w_.hgs[save].stress = clampf(w_.hgs[save].stress - 0.4f, 0, 1);
            int ev = w_.addEvent("veto_used", w_.hgs[v].first + " uses the Power of Veto on " + (save == v ? std::string("themselves") : w_.hgs[save].first) + ".", {v, save}, 0.95f, "", 1);
            w_.rememberAll(w_.activeIds(), w_.hgs[v].first + " used the veto on " + w_.hgs[save].first + ".", "ceremony", 0.7f, 0, ev);
        } else {
            int ev = w_.addEvent("veto_not_used", w_.hgs[v].first + " decides not to use the Power of Veto.", {v}, 0.85f, "", 1);
            w_.rememberAll(w_.activeIds(), w_.hgs[v].first + " didn't use the veto.", "ceremony", 0.5f, 0, ev);
            for (int n : nominees) w_.adjust(n, v, -0.05f, -0.03f);
        }
    }});
    steps_.push_back({2, [this, v] {
        if (!cur_.vetoUsed || hoh < 0) return;
        std::vector<int> excl = nominees; excl.push_back(v); excl.push_back(cur_.saved);
        auto rn = chooseNominees(hoh, 1, excl);
        if (rn.empty()) return;
        int r = rn[0];
        nominees.push_back(r); cur_.renom = r; w_.hgs[r].nominations++;
        w_.speak(hoh, "Since I have just been informed that one of my nominations has been vetoed, I must name a replacement nominee. " + w_.convos->nominationSpeech(hoh, r, false), false, SpeechStyle::Calm, "renomination");
        w_.rel(r, hoh).resentment = clampf(w_.rel(r, hoh).resentment + 0.3f, 0, 1);
        w_.hgs[r].anim.expr = Expression::Surprised;
        w_.addEvent("renomination", w_.hgs[hoh].first + " names " + w_.hgs[r].first + " as the replacement nominee.", {hoh, r}, 0.95f, "", 1);
    }});
    steps_.push_back({2, [this, v] {
        w_.speak(v, "This veto meeting is adjourned.", false, SpeechStyle::Calm, "veto_meeting");
        cur_.finalNominees = nominees;
    }});
    steps_.push_back({3, [this] {
        releaseAll();
        if (doubleThisWeek_) enter(Phase::Eviction, w_.time + 600);
        else enter(Phase::Campaign, w_.time + 600);
    }});
}

// ---------------------------------------------------------------- Eviction
void Season::beginEviction() {
    if (nominees.empty()) { enter(Phase::HohComp, w_.time + 60); return; }
    {
        int remainingAfter = w_.activeCount() - 1;
        doubleTonight_ = cfg.twistDoubleEviction && !doubleDone_ && !doubleThisWeek_ && remainingAfter <= 2 + jurySize() && remainingAfter >= 6;
    }
    steps_.clear(); stepIdx_ = 0; nextStepAt_ = w_.time + 2;
    gatherAll("living", "couch");
    std::vector<int> all = w_.activeIds();
    steps_.push_back({2, nullptr, [this, all] { return allArrived(w_, all); }, 300});
    steps_.push_back({1, [this] { announce(doubleThisWeek_ ? "Houseguests, tonight is a double eviction. Two of you will leave the house tonight." : "Good evening, houseguests. It's time for the live eviction."); }});
    // Hidden immunity: a nominee who fears the vote may play it.
    steps_.push_back({1, [this] {
        for (int n : std::vector<int>(nominees)) {
            Houseguest& h = w_.hgs[n];
            if (!h.hasHiddenImmunity) continue;
            int against = 0, voters = 0;
            for (int v : w_.activeIds()) if (v != hoh && !isNominee(v)) { voters++; if (h.rel[v].opinion() < 0.15f) against++; }
            if (against * 2 >= voters || rng_.chance(h.pers[T_RISK] * 0.3f)) {
                h.hasHiddenImmunity = false;
                w_.speak(n, "Before the vote, I have something to say. I found the hidden immunity token, and I'm using it tonight.", false, SpeechStyle::Excited, "twist");
                nominees.erase(std::remove(nominees.begin(), nominees.end(), n), nominees.end());
                int ev = w_.addEvent("twist_immunity", h.first + " plays a hidden immunity token and is safe!", {n}, 1.f, "", 1);
                w_.rememberAll(w_.activeIds(), h.first + " played the hidden immunity token.", "twist", 0.9f, 0, ev);
                twistLog += "Immunity played by " + h.first + ". ";
                if (hoh >= 0) {
                    std::vector<int> excl = nominees; excl.push_back(n); if (vetoHolder >= 0) excl.push_back(vetoHolder);
                    auto rn = chooseNominees(hoh, 1, excl);
                    if (!rn.empty()) { nominees.push_back(rn[0]); w_.hgs[rn[0]].nominations++; w_.speak(hoh, "Then I nominate " + w_.hgs[rn[0]].first + " in their place.", false, SpeechStyle::Calm, "renomination"); }
                }
            }
        }
    }});
    steps_.push_back({1.5, [this] {
        for (int n : nominees) w_.speak(n, w_.convos->campaignSpeech(n), false, SpeechStyle::Normal, "final_plea", 0.5);
        announce("It is now time for the live vote. One by one, the eligible houseguests will go to the Diary Room to cast their vote.");
    }});
    // Diary room votes (each voter walks to the Diary Room).
    std::vector<int> voters;
    for (int v : w_.activeIds()) if (v != hoh) voters.push_back(v);   // nominees are filtered at vote time
    auto votes = std::make_shared<std::vector<std::pair<int, int>>>();
    for (int v : voters) {
        steps_.push_back({0.5, [this, v] {
            if (isNominee(v)) return;
            Houseguest& h = w_.hgs[v]; w_.releaseSeat(h); h.act = Activity::Ceremony;
            if (!w_.goToSeat(h, "diary_chair")) { const Room* d = w_.house.roomOfType("diary"); if (d) w_.goTo(h, w_.nav.nearestWalkable(d->center(0))); }
        }});
        steps_.push_back({0.5, [this, v, votes] {
            if (isNominee(v)) return;
            int choice = voteFor(v, nominees);
            votes->push_back({v, choice});
            w_.speak(v, w_.convos->voteStatement(v, choice), false, SpeechStyle::Calm, "vote");
            w_.hgs[v].voteIntent = choice;
            w_.addEvent("vote", w_.hgs[v].first + " casts a vote in the Diary Room.", {v}, 0.4f, "Voted to evict " + w_.hgs[choice].name, w_.cameraForRoom("diary"));
        }, [this, v] { return isNominee(v) || (w_.arrived(w_.hgs[v]) && w_.hgs[v].seated); }, 90});
        steps_.push_back({1, [this, v] {
            if (isNominee(v)) return;
            Houseguest& h = w_.hgs[v]; w_.releaseSeat(h);
            if (!w_.goToSeat(h, "couch", true, "living")) w_.goToRoom(h, "living");
        }});
    }
    steps_.push_back({2, [this, votes] {
        std::map<int, int> tally; for (int n : nominees) tally[n] = 0;
        for (auto& v : *votes) tally[v.second]++;
        int top = -1, topVotes = -1; bool tie = false;
        for (auto& kv : tally) { if (kv.second > topVotes) { topVotes = kv.second; top = kv.first; tie = false; } else if (kv.second == topVotes) tie = true; }
        cur_.votes = *votes;
        for (auto& kv : tally) w_.hgs[kv.first].votesAgainst += kv.second;
        if (tie && hoh >= 0) {
            announce("We have a tie. The Head of Household must cast the deciding vote in front of everyone.");
            std::vector<int> tied; for (auto& kv : tally) if (kv.second == topVotes) tied.push_back(kv.first);
            top = voteFor(hoh, tied);
            w_.speak(hoh, w_.convos->voteStatement(hoh, top), false, SpeechStyle::Calm, "tiebreak", 3.0);
            cur_.votes.push_back({hoh, top});
        }
        std::string count;
        if (tally.size() == 2) {
            auto it = tally.begin(); int a = it->first, av = it->second; ++it; int b = it->first, bv = it->second;
            int ev = top == a ? av : bv, st = top == a ? bv : av;
            count = strf("By a vote of %d to %d", ev, st);
        } else count = strf("With %d votes", tally[top]);
        announce(count + ", " + w_.hgs[top].name + ", you have been evicted from the house.");
        cur_.evicted = top;
        // Blindside detection: evictee expected to be safe.
        int friendsVoted = 0; for (auto& v : *votes) if (v.second == top && w_.allianceOf(v.first, top) >= 0) friendsVoted++;
        std::vector<int> who = {top}; for (auto& v : *votes) if (v.second == top) who.push_back(v.first);
        int ev = w_.addEvent("eviction", w_.hgs[top].first + " is evicted. " + count + ".", who, 1.f, friendsVoted ? strf("%d alliance member(s) voted out their ally", friendsVoted) : "", 1);
        w_.rememberAll(w_.activeIds(), w_.hgs[top].first + " was evicted " + count + ".", "eviction", 0.9f, -0.3f, ev);
        for (auto& v : *votes) if (v.second == top) { Relationship& r = w_.rel(top, v.first); r.betrayal = clampf(r.betrayal + (w_.allianceOf(v.first, top) >= 0 ? 0.6f : 0.1f), 0, 1); }
        if (friendsVoted) w_.addEvent("blindside", w_.hgs[top].first + " is blindsided by their own alliance.", who, 0.9f);
    }});
    steps_.push_back({3, [this] {
        int e = cur_.evicted;
        if (e < 0) return;
        for (int i : w_.activeIds()) if (i != e && w_.rel(i, e).friendship > 0.35f) { w_.hgs[i].anim.pose = PoseType::Hug; w_.hgs[i].happiness = clampf(w_.hgs[i].happiness - 0.2f, 0, 1); }
        bool secret = cfg.twistSecretRoom && !secretRoomUsed_ && w_.activeCount() >= 8 && week >= 3 && !doubleThisWeek_ && !doubleTonight_ && w_.house.roomOfType("secret");
        w_.speak(e, pick3(e), false, SpeechStyle::Sad, "goodbye", 1.0);
        evict(e, secret);
    }});
    steps_.push_back({4, [this] {
        history.push_back(cur_);
        int remaining = w_.activeCount();
        hoh = hoh;  // outgoing HOH keeps title until the next HOH comp
        nominees.clear(); vetoHolder = -1;
        week++;
        WeekRecord nw; nw.week = week; cur_ = nw;
        // Double eviction twist: when the jury phase starts, run a whole week tonight.
        bool startDouble = doubleTonight_;
        doubleTonight_ = false;
        if (doubleThisWeek_) { doubleThisWeek_ = false; doubleDone_ = true; cur_.doubleEviction = true; }
        releaseAll();
        if (startDouble) {
            doubleThisWeek_ = true; cur_.doubleEviction = true;
            announce("But wait. Tonight is a double eviction. Houseguests, head to the backyard right now for the Head of Household competition.");
            w_.addEvent("twist_double", "Double eviction! A full week plays out tonight.", w_.activeIds(), 0.95f);
            twistLog += "Double eviction on week " + std::to_string(week - 1) + ". ";
            enter(Phase::HohComp, w_.time + 300);
        } else if (remaining <= 3) enter(Phase::Finale, nextTimeAtHour(cfg.hohCompHour, 3600 * 8));
        else enter(Phase::HohComp, w_.time + 1800);
    }});
}

std::string Season::pick3(int hg) {
    static const std::vector<std::string> v = {"I love you all. Play hard.", "This was the experience of a lifetime. Thank you.", "Okay. I'll see you on the other side.", "No regrets. Good luck, everybody."};
    return v[(hg + week) % v.size()];
}

void Season::evict(int hg, bool secretRoom) {
    Houseguest& h = w_.hgs[hg];
    // Houseguests hidden in the secret room are still in the game and count as remaining.
    int remainingBefore = w_.activeCount();
    for (auto& o : w_.hgs) if (o.inSecretRoom && !o.active) remainingBefore++;
    h.active = false; h.evicted = true;
    h.placement = remainingBefore;
    w_.convos->leave(hg);
    w_.releaseSeat(h);
    h.act = Activity::Leave; h.actUntil = 1e18;
    if (secretRoom) {
        h.inSecretRoom = true; h.evicted = false; h.placement = 0;
        secretRoomUsed_ = true; secretGuest_ = hg; secretReturnAt_ = w_.time + 86400 * 5;
        int ev = w_.addEvent("twist_secret_room", h.first + " walks out the door... and is secretly taken to the Secret Room, where they can watch the live feeds.", {hg}, 1.f,
                             "Secret room: " + h.name + " is still in the game", w_.cameraForRoom("secret"));
        h.remember({w_.time, "I was evicted, but I'm in a secret room watching everything.", "twist", {}, 1.f, 0.4f, ev});
        twistLog += "Secret room: " + h.first + ". ";
    } else if (remainingBefore <= 2 + jurySize()) {
        h.juror = true; jury.push_back(hg);
        w_.addEvent("jury", h.first + " becomes a member of the jury.", {hg}, 0.6f);
    }
    // Walk out through the main entrance.
    const Room* foyer = w_.house.roomOfType("foyer");
    if (foyer) w_.goTo(h, w_.nav.nearestWalkable(Vec3(15, 0, 0.6f)), 1.0f);
    leaving_.push_back(hg);
}

void Season::returnFromSecretRoom() {
    if (secretGuest_ < 0) return;
    Houseguest& h = w_.hgs[secretGuest_];
    h.inSecretRoom = false; h.active = true; h.evicted = false;
    const Room* living = w_.house.roomOfType("living");
    w_.teleport(h, w_.nav.nearestWalkable(living ? living->center(0) : Vec3(18, 0, 8)), 0);
    h.act = Activity::Idle; h.nextDecision = w_.time + 5;
    announce("Houseguests, please welcome back " + h.first + ", who has been watching every move you made from the Secret Room.");
    int ev = w_.addEvent("twist_return", h.first + " returns to the house from the Secret Room!", w_.activeIds(), 1.f);
    w_.rememberAll(w_.activeIds(), h.first + " came back from the Secret Room.", "twist", 0.9f, 0, ev);
    for (auto& o : w_.hgs) if (o.active && o.idx != h.idx) { o.rel[h.idx].suspicion = clampf(o.rel[h.idx].suspicion + 0.1f, 0, 1); o.fear = clampf(o.fear + 0.1f, 0, 1); }
    secretGuest_ = -1;
}

// ---------------------------------------------------------------- Finale
void Season::beginFinale() {
    std::vector<int> act = w_.activeIds();
    if (finalPart_ == 0) {
        // Final HOH among the final three.
        finalPart_ = 1;
        compPurpose_ = "HOH";
        gatherAll("arena", "");
        comp_ = std::make_unique<Competition>(w_, pickCompType("HOH"), "HOH", act, rng_.next());
        compFinalized_ = false;
        comp_->start();
        announce("Welcome to the finale! The final three will now compete for the final Head of Household. " + comp_->description);
        w_.addEvent("finale_start", "The finale begins: final Head of Household competition.", act, 1.f, "", 14);
        phaseStarted_ = true;
        return;
    }
    // Final HOH evicts one of the other two; the remaining two face the jury.
    steps_.clear(); stepIdx_ = 0; nextStepAt_ = w_.time + 2;
    gatherAll("living", "couch");
    std::vector<int> others; for (int i : act) if (i != hoh) others.push_back(i);
    steps_.push_back({2, nullptr, [this, act] { return allArrived(w_, act); }, 300});
    steps_.push_back({1, [this, others] {
        if (others.size() < 2) return;
        int out = voteFor(hoh, others);
        w_.speak(hoh, "This is the hardest decision of the game. I vote to evict " + w_.hgs[out].first + ".", false, SpeechStyle::Sad, "final_eviction");
        cur_.evicted = out; cur_.votes = {{hoh, out}};
        w_.addEvent("eviction", w_.hgs[out].first + " is evicted by the final Head of Household and becomes the final juror.", {hoh, out}, 1.f, "", 1);
        evict(out, false);
        if (!w_.hgs[out].juror) { w_.hgs[out].juror = true; jury.push_back(out); }
        history.push_back(cur_);
    }});
    steps_.push_back({4, [this] {
        finalists_ = w_.activeIds();
        for (int f : finalists_) w_.hgs[f].finalist = true;
        // Bring the jury into the living room.
        const Room* living = w_.house.roomOfType("living");
        for (int j : jury) {
            Houseguest& h = w_.hgs[j];
            if (!living) break;
            w_.teleport(h, w_.nav.nearestWalkable(living->center(0) + Vec3(rng_.range(-4, 4), 0, rng_.range(2, 4))), PI);
            h.act = Activity::Ceremony; h.actUntil = 1e18;
            if (!w_.goToSeat(h, "couch", true, living->id)) {}
        }
        announce("Jurors, you now have the chance to question the final two.");
    }});
    for (size_t k = 0; k < jury.size() + 1 && k < 9; k++) {
        steps_.push_back({1.5, [this, k] {
            if (k >= jury.size() || finalists_.size() < 2) return;
            int j = jury[k];
            int f = finalists_[rng_.irange(0, (int)finalists_.size() - 1)];
            w_.speak(j, w_.convos->juryQuestion(j, f), false, SpeechStyle::Normal, "jury_question");
            w_.speak(f, w_.convos->juryAnswer(f, j), false, SpeechStyle::Normal, "jury_answer", 1.0);
            // Answers shape juror impressions.
            float impress = w_.hgs[f].pers[T_PERSUASION] * 0.1f + w_.hgs[f].pers[T_CONFIDENCE] * 0.05f + rng_.range(-0.05f, 0.05f);
            w_.rel(j, f).respect = clampf(w_.rel(j, f).respect + impress, 0, 1);
        }});
    }
    for (size_t k = 0; k < 2; k++) steps_.push_back({2, [this, k] { if (k < finalists_.size()) w_.speak(finalists_[k], w_.convos->finalSpeech(finalists_[k]), false, SpeechStyle::Normal, "final_speech"); }});
    steps_.push_back({2, [this] {
        announce("Jurors, it is time to vote for the winner.");
        juryVotes.clear();
        for (int j : jury) {
            if (finalists_.size() < 2) break;
            int best = -1; float bs = -1e9;
            for (int f : finalists_) {
                const Relationship& r = w_.hgs[j].rel[f];
                float s = r.respect * 0.5f + r.compRespect * 0.3f + r.friendship * 0.3f - r.betrayal * 0.45f - r.resentment * 0.4f
                        + w_.hgs[f].compWins * 0.04f * w_.hgs[j].pers[T_COMPETITIVENESS] + rng_.range(-0.08f, 0.08f);
                if (s > bs) { bs = s; best = f; }
            }
            juryVotes.push_back({j, best});
        }
    }});
    steps_.push_back({3, [this] {
        std::map<int, int> t; for (int f : finalists_) t[f] = 0;
        for (auto& v : juryVotes) t[v.second]++;
        int w = -1, wv = -1; for (auto& kv : t) if (kv.second > wv) { wv = kv.second; w = kv.first; }
        winner = w;
        for (int f : finalists_) if (f != w) runnerUp = f;
        if (winner < 0) return;
        w_.hgs[winner].placement = 1; if (runnerUp >= 0) w_.hgs[runnerUp].placement = 2;
        announce(strf("By a vote of %d to %d, the winner of %s is... %s!", wv, (int)juryVotes.size() - wv, cfg.title.c_str(), w_.hgs[winner].name.c_str()));
        w_.hgs[winner].anim.pose = PoseType::Celebrate; w_.hgs[winner].anim.expr = Expression::Happy;
        std::vector<int> who = {winner}; if (runnerUp >= 0) who.push_back(runnerUp);
        w_.addEvent("winner", w_.hgs[winner].first + " wins the season!", who, 1.f, "", 1);
        // Fan favorite: only from real votes.
        int fv = -1, fc = 0; for (auto& kv : fanVotes) if (kv.second > fc) { fc = kv.second; fv = kv.first; }
        americasFavorite = fv;
        if (fv >= 0) { announce("And your fan favorite, chosen by real viewer votes, is " + w_.hgs[fv].first + "!"); w_.addEvent("fan_favorite", w_.hgs[fv].first + " is voted fan favorite.", {fv}, 0.8f); }
    }});
    steps_.push_back({6, [this] { releaseAll(); enter(Phase::Reunion, w_.time + 3600 * 2); }});
    phaseStarted_ = true;
}

void Season::beginReunion() {
    steps_.clear(); stepIdx_ = 0; nextStepAt_ = w_.time + 2;
    const Room* living = w_.house.roomOfType("living");
    std::vector<int> everyone;
    for (auto& h : w_.hgs) {
        everyone.push_back(h.idx);
        w_.convos->leave(h.idx);
        if (living && (!h.active || h.juror)) w_.teleport(h, w_.nav.nearestWalkable(living->center(0) + Vec3(rng_.range(-5, 5), 0, rng_.range(-3, 3))), 0);
        h.act = Activity::Ceremony; h.actUntil = 1e18; h.inSecretRoom = false;
        w_.releaseSeat(h);
        if (!w_.goToSeat(h, "couch", true, living ? living->id : "")) w_.goToSeat(h, "eviction_couch", true, living ? living->id : "");
    }
    steps_.push_back({1, [this] { announce("Welcome to the reunion. Every houseguest of this season is back together."); }});
    // Pair up the strongest relationships (positive and negative) that actually developed.
    std::vector<std::tuple<float, int, int>> pairs;
    for (auto& a : w_.hgs) for (auto& b : w_.hgs) if (a.idx < b.idx) {
        float m = std::fabs(a.rel[b.idx].opinion()) + a.rel[b.idx].betrayal + b.rel[a.idx].betrayal;
        pairs.push_back({m, a.idx, b.idx});
    }
    std::sort(pairs.rbegin(), pairs.rend());
    for (size_t k = 0; k < pairs.size() && k < 5; k++) {
        int a = std::get<1>(pairs[k]), b = std::get<2>(pairs[k]);
        steps_.push_back({1.5, [this, a, b] {
            announce(w_.hgs[a].first + ", tell us about you and " + w_.hgs[b].first + ".");
            w_.speak(a, w_.convos->reunionAnswer(a, b), false, SpeechStyle::Normal, "reunion", 1.0);
            w_.speak(b, w_.convos->reunionAnswer(b, a), false, SpeechStyle::Normal, "reunion", 1.0);
        }});
    }
    steps_.push_back({2, [this] {
        announce("That's our season. Thank you for watching " + cfg.title + ".");
        w_.addEvent("reunion", "The season reunion airs.", w_.activeIds(), 0.8f);
        enter(Phase::Complete, w_.time);
        phaseStarted_ = true;
    }});
    phaseStarted_ = true;
}

void Season::maybeHideImmunity() {}

// ---------------------------------------------------------------- render
void Season::draw(RenderScene& sc) const {
    if (comp_) comp_->draw(sc);
    // Veto medallion: worn by the holder (original gold design).
    static Mesh medal = geo::cylinder(0.07f, 0.07f, 0.015f, 16);
    static Mesh key = geo::box({0.06f, 0.06f, 0.06f});
    Material gold = Material::solid(Color::hex(0xd4a017)); gold.specular = 0.8f;
    Material blue = Material::solid(Color::hex(0x2f7ee0)); blue.emissive = 0.6f;
    if (vetoHolder >= 0 && vetoHolder < (int)w_.hgs.size()) {
        const Houseguest& h = w_.hgs[vetoHolder];
        if (h.active) {
            Vec3 fwd(std::sin(h.yaw), 0, std::cos(h.yaw));
            float chest = h.seated && h.anim.pose != PoseType::Stand ? 1.0f : 1.3f;
            sc.add(&medal, Mat4::translate(h.pos + Vec3(0, chest * h.avatar.appearance().height / 1.75f, 0) + fwd * 0.16f) * Mat4::rotateY(h.yaw) * Mat4::rotate(Quat::axisAngle({1, 0, 0}, PI / 2)), gold);
        }
    }
    // HOH key glow on the HOH (small key fob at the hip).
    if (hoh >= 0 && hoh < (int)w_.hgs.size() && w_.hgs[hoh].active) {
        const Houseguest& h = w_.hgs[hoh];
        Vec3 side(std::cos(h.yaw), 0, -std::sin(h.yaw));
        sc.add(&key, Mat4::translate(h.pos + Vec3(0, 0.95f, 0) + side * 0.2f), blue);
    }
}

// ---------------------------------------------------------------- persistence
Json Season::save() const {
    Json j = Json::object();
    auto arr = [](const std::vector<int>& v) { Json a = Json::array(); for (int x : v) a.push(x); return a; };
    j["week"] = week; j["phase"] = int(phase_); j["phaseAt"] = phaseAt_; j["phaseStarted"] = phaseStarted_ || inCeremony() || comp_ != nullptr;
    j["hoh"] = hoh; j["outgoingHoh"] = outgoingHoh; j["veto"] = vetoHolder; j["nominees"] = arr(nominees); j["jury"] = arr(jury);
    j["winner"] = winner; j["runnerUp"] = runnerUp; j["fanFavorite"] = americasFavorite;
    Json h = Json::array(); for (auto& w : history) h.push(w.toJson()); j["history"] = h;
    j["current"] = cur_.toJson();
    j["doubleThisWeek"] = doubleThisWeek_; j["doubleDone"] = doubleDone_; j["secretUsed"] = secretRoomUsed_; j["secretGuest"] = secretGuest_; j["secretReturn"] = secretReturnAt_;
    j["immunityRoom"] = immunityRoom_; j["immunityHidden"] = immunityHidden_; j["finalPart"] = finalPart_; j["twistLog"] = twistLog;
    Json jv = Json::array(); for (auto& p : juryVotes) { Json o = Json::array(); o.push(p.first); o.push(p.second); jv.push(o); } j["juryVotes"] = jv;
    Json fv = Json::object(); for (auto& kv : fanVotes) fv[std::to_string(kv.first)] = kv.second; j["fanVotes"] = fv;
    j["rngA"] = strf("%llu", (unsigned long long)rng_.stateA()); j["rngB"] = strf("%llu", (unsigned long long)rng_.stateB());
    j["compPurpose"] = compPurpose_;
    return j;
}

void Season::load(const Json& j) {
    auto arr = [](const Json& a) { std::vector<int> v; for (auto& x : a.items()) v.push_back(x.i()); return v; };
    week = j.get("week").i(1); phase_ = Phase(j.get("phase").i()); phaseAt_ = j.get("phaseAt").num();
    hoh = j.get("hoh").i(-1); outgoingHoh = j.get("outgoingHoh").i(-1); vetoHolder = j.get("veto").i(-1);
    nominees = arr(j.get("nominees")); jury = arr(j.get("jury"));
    winner = j.get("winner").i(-1); runnerUp = j.get("runnerUp").i(-1); americasFavorite = j.get("fanFavorite").i(-1);
    history.clear(); for (auto& w : j.get("history").items()) history.push_back(WeekRecord::fromJson(w));
    cur_ = WeekRecord::fromJson(j.get("current"));
    doubleThisWeek_ = j.get("doubleThisWeek").boolean(); doubleDone_ = j.get("doubleDone").boolean(); secretRoomUsed_ = j.get("secretUsed").boolean();
    secretGuest_ = j.get("secretGuest").i(-1); secretReturnAt_ = j.get("secretReturn").num();
    immunityRoom_ = j.get("immunityRoom").str(); immunityHidden_ = j.get("immunityHidden").boolean(); finalPart_ = j.get("finalPart").i(); twistLog = j.get("twistLog").str();
    juryVotes.clear(); for (auto& p : j.get("juryVotes").items()) juryVotes.push_back({p[0].i(), p[1].i()});
    fanVotes.clear(); for (auto& kv : j.get("fanVotes").fields()) fanVotes[atoi(kv.first.c_str())] = kv.second.i();
    rng_.setState(strtoull(j.get("rngA").str().c_str(), nullptr, 10), strtoull(j.get("rngB").str().c_str(), nullptr, 10));
    // A ceremony or competition interrupted by a shutdown is restarted from its beginning
    // shortly after recovery (its outcome had not been decided yet).
    comp_.reset(); steps_.clear(); stepIdx_ = 0; leaving_.clear(); diaryUser_ = -1;
    if (j.get("phaseStarted").boolean() && phase_ != Phase::Complete) {
        if (phase_ == Phase::Finale && finalPart_ == 1) finalPart_ = 0;
        phaseStarted_ = false; phaseAt_ = w_.time + 120;
    } else phaseStarted_ = false;
    // Evictees in transit.
    for (auto& h : w_.hgs) {
        if (h.inSecretRoom) { const Room* sr = w_.house.roomOfType("secret"); if (sr) w_.teleport(h, w_.nav.nearestWalkable(sr->center(0)), 0); }
        else if (h.juror && !h.active) { const Room* jr = w_.house.roomOfType("jury"); if (jr) w_.teleport(h, w_.nav.nearestWalkable(jr->center(0)), 0); }
    }
}

Json Season::toJson(bool spoilerFree) const {
    Json j = Json::object();
    auto nm = [&](int i) { return i >= 0 && i < (int)w_.hgs.size() ? Json(w_.hgs[i].name) : Json(); };
    j["title"] = cfg.title; j["season"] = cfg.seasonNumber; j["week"] = week; j["day"] = w_.day(); j["phase"] = phaseName(phase_);
    j["next"] = nextEventLabel(); j["hoh"] = nm(hoh); j["veto"] = nm(vetoHolder);
    Json n = Json::array(); for (int x : nominees) n.push(nm(x)); j["nominees"] = n;
    Json ju = Json::array(); for (int x : jury) ju.push(nm(x)); j["jury"] = ju;
    j["winner"] = nm(winner); j["runnerUp"] = nm(runnerUp); j["fanFavorite"] = nm(americasFavorite);
    j["remaining"] = w_.activeCount();
    if (comp_) j["competition"] = comp_->liveState();
    Json hist = Json::array();
    for (auto& w : history) {
        Json o = Json::object();
        o["week"] = w.week; o["hoh"] = nm(w.hoh); o["veto"] = nm(w.vetoWinner); o["evicted"] = nm(w.evicted); o["vetoUsed"] = w.vetoUsed;
        o["hohComp"] = w.hohComp; o["vetoComp"] = w.vetoComp; o["double"] = w.doubleEviction;
        Json no = Json::array(); for (int x : w.nominees) no.push(nm(x)); o["nominees"] = no;
        Json fn = Json::array(); for (int x : w.finalNominees) fn.push(nm(x)); o["finalNominees"] = fn;
        if (!spoilerFree) { Json vv = Json::array(); for (auto& v : w.votes) { Json p = Json::object(); p["voter"] = nm(v.first); p["evict"] = nm(v.second); vv.push(p); } o["votes"] = vv; }
        int against = 0; for (auto& v : w.votes) if (v.second == w.evicted) against++;
        o["voteCount"] = strf("%d-%d", against, (int)w.votes.size() - against);
        hist.push(o);
    }
    j["history"] = hist;
    if (!spoilerFree) j["twists"] = twistLog;
    return j;
}

} // namespace zmf
