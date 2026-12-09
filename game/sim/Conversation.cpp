#include "Conversation.h"
#include "Season.h"
#include "ai/LocalLLM.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include <algorithm>
#include <cmath>
#include <set>

namespace zmf {

const char* actName(Act a) {
    static const char* n[] = {"greet", "intro", "smalltalk", "joke", "laugh", "story", "ask", "answer", "compliment", "agree", "disagree", "sympathize",
                              "gametalk", "share_target", "propose_alliance", "accept_alliance", "decline_alliance", "checkin", "reveal", "campaign", "lobby",
                              "deal", "accept_deal", "argue", "defend", "apologize", "forgive", "comfort", "flirt", "goodbye", "jury_talk"};
    return n[int(a)];
}

static bool isStrategicAct(Act a) {
    switch (a) {
        case Act::GameTalk: case Act::ShareTarget: case Act::ProposeAlliance: case Act::AcceptAlliance: case Act::DeclineAlliance:
        case Act::CheckIn: case Act::Reveal: case Act::Campaign: case Act::Lobby: case Act::Deal: case Act::AcceptDeal: return true;
        default: return false;
    }
}

static SpeechStyle styleFor(Act a, const Houseguest& h) {
    switch (a) {
        case Act::Argue: case Act::Defend: return h.anger > 0.3f ? SpeechStyle::Angry : SpeechStyle::Normal;
        case Act::Joke: case Act::Laugh: case Act::Flirt: return SpeechStyle::Happy;
        case Act::Comfort: case Act::Sympathize: case Act::Apologize: return SpeechStyle::Calm;
        case Act::Greet: case Act::Intro: return h.pers[T_SOCIABILITY] > 0.6f ? SpeechStyle::Excited : SpeechStyle::Normal;
        default: break;
    }
    if (h.happiness < 0.3f) return SpeechStyle::Sad;
    return SpeechStyle::Normal;
}

bool ConversationSystem::recentArgument(int a, int b, double hours) const {
    for (auto it = w_.events.rbegin(); it != w_.events.rend() && w_.time - it->time < hours * 3600; ++it)
        if (it->type == "argument" && it->who.size() >= 2 && ((it->who[0] == a && it->who[1] == b) || (it->who[0] == b && it->who[1] == a))) return true;
    return false;
}

Conversation* ConversationSystem::find(int id) {
    for (auto& c : convs_) if (c.id == id) return &c;
    return nullptr;
}

int ConversationSystem::activeCount() const { int n = 0; for (auto& c : convs_) n += c.active; return n; }

void ConversationSystem::reset() {
    for (auto& c : convs_) for (int m : c.members) if (m >= 0 && m < (int)w_.hgs.size()) w_.hgs[m].convo = -1;
    convs_.clear();
}

// Private spots for strategic talk: rooms where few others are present.
bool ConversationSystem::privateEnough(const Conversation& c) const {
    if (c.members.empty()) return false;
    const Houseguest& a = w_.hgs[c.members[0]];
    for (auto& h : w_.hgs) {
        if (!h.active || std::find(c.members.begin(), c.members.end(), h.idx) != c.members.end()) continue;
        if (h.currentRoom == a.currentRoom && (h.pos - a.pos).length() < w_.cfg.hearingRange && !(h.act == Activity::Sleep && h.seated)) return false;
    }
    return true;
}

bool ConversationSystem::tryInitiate(int hgIdx) {
    Houseguest& h = w_.hgs[hgIdx];
    if (h.convo >= 0) return false;
    bool juryMode = h.juror && !h.active;
    float pressure = w_.season ? w_.season->strategicPressure(hgIdx) : 0;
    // Score potential partners.
    int best = -1; float bestScore = -1e9; int joinConv = -1;
    for (auto& o : w_.hgs) {
        if (o.idx == hgIdx) continue;
        if (juryMode ? !(o.juror && !o.active) : (!o.active || o.inSecretRoom)) continue;
        if (o.act == Activity::Sleep || o.act == Activity::Diary || o.act == Activity::Ceremony || o.act == Activity::Compete || o.act == Activity::Leave || o.act == Activity::Shower) continue;
        if (std::fabs(o.pos.y - h.pos.y) > 1.5f && !juryMode && o.currentRoom != h.currentRoom) { /* other floor: allowed but less likely */ }
        const Relationship& r = h.rel[o.idx];
        float s = r.friendship * 0.6f + (1 - r.familiarity) * (0.25f + h.pers[T_SOCIABILITY] * 0.35f) + r.attraction * 0.2f;
        s += pressure * (r.loyalty * 0.6f + r.dependency * 0.4f) * (0.4f + h.pers[T_STRATEGY]);
        if (w_.season && w_.season->hoh == o.idx) s += pressure * 0.5f * h.pers[T_STRATEGY];
        if (r.resentment > 0.5f) s += (h.pers[T_CONFLICT_AVOIDANCE] < 0.35f && w_.time - r.lastTalk > 6 * 3600) ? 0.3f : -0.6f;  // confrontational people seek out rivals (not constantly)
        float d = (o.pos - h.pos).length();
        s -= d * 0.035f;
        if (w_.time - r.lastTalk < 1800) s -= 0.35f;
        s += w_.rng.range(-0.25f, 0.25f);
        Conversation* oc = o.convo >= 0 ? find(o.convo) : nullptr;
        if (oc) {
            if (oc->strategic || oc->members.size() >= 4 || oc->whisper) continue;
            s -= 0.1f;
        } else if (!o.available() && !(juryMode && o.act == Activity::Jury)) continue;
        if (s > bestScore) { bestScore = s; best = o.idx; joinConv = oc ? oc->id : -1; }
    }
    if (best < 0) return false;
    Houseguest& t = w_.hgs[best];
    if (joinConv >= 0) {
        Conversation* c = find(joinConv);
        c->members.push_back(hgIdx);
        h.convo = c->id;
        w_.releaseSeat(h);
        w_.setActivity(h, Activity::Talk, 3600, "chat");
        Vec3 spot = c->meetPoint + Vec3(w_.rng.range(-1.2f, 1.2f), 0, w_.rng.range(-1.2f, 1.2f));
        w_.goTo(h, w_.nav.nearestWalkable(spot));
        return true;
    }
    // Will the target engage? Busy/annoyed people may brush it off.
    const Relationship& tr = t.rel[hgIdx];
    float willing = 0.55f + tr.friendship * 0.4f + t.pers[T_SOCIABILITY] * 0.3f + (1 - t.social) * 0.3f - tr.resentment * 0.6f;
    if (t.act == Activity::Eat || t.act == Activity::Cook) willing += 0.1f;  // easy to chat over food
    if (!w_.rng.chance(clampf(willing, 0.05f, 0.97f))) {
        h.rel[best].friendship -= 0.005f;
        return false;
    }
    Conversation c;
    c.id = nextId_++;
    c.members = {hgIdx, best};
    c.initiator = hgIdx; c.target = best;
    c.jury = juryMode;
    c.strategic = !juryMode && w_.rng.chance(clampf(pressure * (0.3f + h.pers[T_STRATEGY] * 0.7f) + (h.rel[best].loyalty > 0.3f ? 0.15f : 0), 0, 0.9f));
    c.whisper = c.strategic && h.pers[T_STRATEGY] > 0.35f;
    c.started = w_.time; c.gatherDeadline = w_.time + 90;
    c.maxTurns = c.strategic ? w_.rng.irange(5, 9) : w_.rng.irange(4, 10);
    c.reason = c.strategic ? "strategy" : "social";
    // Meeting point: strategic talks move somewhere private; social ones happen where the target is.
    Vec3 meet = t.pos;
    if (c.strategic) {
        static const char* privateTypes[] = {"bedroom", "lounge", "havenot", "storage", "hohlounge", "yard", "landing"};
        const Room* bestRoom = nullptr; int fewest = 1 << 30;
        for (auto* type : privateTypes) {
            for (const Room* r : w_.house.roomsOfType(type)) {
                if (r->production || r->hidden) continue;
                if ((std::string(type) == "hohlounge") && !(w_.season && (w_.season->hoh == hgIdx || w_.season->hoh == best))) continue;
                int n = 0; for (auto& o : w_.hgs) if (o.active && o.currentRoom == r->id) n++;
                n = n * 10 + w_.rng.irange(0, 9);
                if (n < fewest) { fewest = n; bestRoom = r; }
            }
        }
        if (bestRoom) {
            float y = w_.house.levelY(bestRoom->level);
            for (int k = 0; k < 10; k++) {
                Vec3 p(w_.rng.range(bestRoom->x0 + 1, bestRoom->x1 - 1), y, w_.rng.range(bestRoom->z0 + 1, bestRoom->z1 - 1));
                if (w_.nav.walkableAt(bestRoom->level, p.x, p.z)) { meet = p; break; }
            }
            c.movingToPrivate = true;
        }
    }
    c.meetPoint = meet;
    c.room = w_.roomOf(meet);
    for (int m : c.members) {
        Houseguest& x = w_.hgs[m];
        x.convo = c.id;
        bool keepSeat = !c.strategic && x.seated && (x.pos - meet).length() < 3.f;
        if (!keepSeat) w_.releaseSeat(x);
        x.act = Activity::Talk; x.actUntil = w_.time + 3600; x.actNote = c.strategic ? "strategy talk" : "chat";
        if (!keepSeat) {
            Vec3 off = (m == hgIdx ? Vec3(0.55f, 0, 0.3f) : Vec3(-0.55f, 0, -0.3f));
            if ((x.pos - meet).length() > 1.4f || c.movingToPrivate) w_.goTo(x, w_.nav.nearestWalkable(meet + off), 1.25f);
        }
    }
    convs_.push_back(std::move(c));
    return true;
}

bool ConversationSystem::startWith(int a, const std::vector<int>& others, bool strategic, const std::string& reason) {
    std::vector<int> mem = {a};
    for (int o : others) if (o != a && w_.hgs[o].convo < 0 && (w_.hgs[o].active || w_.hgs[o].juror)) mem.push_back(o);
    if (mem.size() < 2 || w_.hgs[a].convo >= 0) return false;
    Conversation c;
    c.id = nextId_++; c.members = mem; c.initiator = a; c.target = mem[1];
    c.strategic = strategic; c.whisper = strategic; c.reason = reason;
    c.started = w_.time; c.gatherDeadline = w_.time + 120;
    c.maxTurns = std::max(4, (int)mem.size() * 3);
    c.meetPoint = w_.hgs[mem[1]].pos; c.room = w_.roomOf(c.meetPoint);
    for (size_t i = 0; i < mem.size(); i++) {
        Houseguest& x = w_.hgs[mem[i]];
        x.convo = c.id; w_.releaseSeat(x);
        x.act = Activity::Talk; x.actUntil = w_.time + 3600; x.actNote = reason;
        float ang = 6.283f * i / mem.size();
        w_.goTo(x, w_.nav.nearestWalkable(c.meetPoint + Vec3(std::cos(ang) * 0.7f, 0, std::sin(ang) * 0.7f)), 1.3f);
    }
    convs_.push_back(std::move(c));
    return true;
}

void ConversationSystem::leave(int hg) {
    Houseguest& h = w_.hgs[hg];
    Conversation* c = h.convo >= 0 ? find(h.convo) : nullptr;
    h.convo = -1;
    if (!c) return;
    c->members.erase(std::remove(c->members.begin(), c->members.end(), hg), c->members.end());
    if (c->pendingTo == hg || c->pendingFrom == hg) c->pendingTo = c->pendingFrom = -1;
}

void ConversationSystem::endAll(const std::vector<int>& hgs) {
    for (int i : hgs) {
        Houseguest& h = w_.hgs[i];
        if (h.convo >= 0) { leave(i); if (h.act == Activity::Talk) { h.act = Activity::Idle; h.nextDecision = w_.time + 1; } }
    }
}

std::string ConversationSystem::allianceName() {
    static const std::vector<std::string> names = {"The Roots", "Family Reunion", "The Legacy", "Night Shift", "Pool Sharks", "The Vault",
        "Kitchen Cabinet", "The Branches", "Heirlooms", "The Bloodline", "Last Generation", "The Lanterns", "Backyard Council", "The Anchors",
        "Silent Partners", "The Keystone", "Midnight Club", "The Compass", "Old Souls", "The Orchard"};
    for (int tries = 0; tries < 40; tries++) {
        const std::string& n = names[w_.rng.next() % names.size()];
        bool used = false; for (auto& a : w_.alliances) if (a.name == n) used = true;
        if (!used) return n;
    }
    return strf("Alliance %d", w_.nextAllianceId);
}

// ---------------------------------------------------------------- update loop
void ConversationSystem::update(double dt) {
    (void)dt;
    for (auto& c : convs_) {
        // drop members who were pulled away (ceremony, eviction, sleep...)
        for (size_t i = 0; i < c.members.size();) {
            Houseguest& m = w_.hgs[c.members[i]];
            if (m.convo != c.id || m.act != Activity::Talk) { if (m.convo == c.id) m.convo = -1; c.members.erase(c.members.begin() + i); }
            else i++;
        }
        if (c.members.size() < 2) { c.members.clear(); continue; }
        if (!c.active) {
            bool all = true;
            for (int m : c.members) if (!w_.arrived(w_.hgs[m]) || (w_.hgs[m].pos - c.meetPoint).length() > 3.5f) all = false;
            if (all || w_.time > c.gatherDeadline) {
                // whoever didn't make it is dropped
                std::vector<int> keep;
                for (int m : c.members) if ((w_.hgs[m].pos - c.meetPoint).length() < 5.f || all) keep.push_back(m);
                    else { w_.hgs[m].convo = -1; w_.hgs[m].act = Activity::Idle; w_.hgs[m].nextDecision = w_.time + 2; }
                c.members = keep;
                if (c.members.size() < 2) { for (int m : c.members) { w_.hgs[m].convo = -1; w_.hgs[m].act = Activity::Idle; } c.members.clear(); continue; }
                c.active = true; c.nextTurn = w_.time + 0.5;
                c.room = w_.hgs[c.members[0]].currentRoom;
                // A strategic chat that could not find privacy becomes quieter (whispers).
                if (c.strategic && !privateEnough(c)) c.whisper = true;
            }
            continue;
        }
        // Face the group.
        Vec3 centre; for (int m : c.members) centre += w_.hgs[m].pos; centre = centre / float(c.members.size());
        for (int m : c.members) {
            Houseguest& x = w_.hgs[m];
            if (x.seated || !w_.arrived(x)) continue;
            Vec3 d = centre - x.pos; d.y = 0;
            if (c.lastSpeaker >= 0 && c.lastSpeaker != m) d = w_.hgs[c.lastSpeaker].pos - x.pos, d.y = 0;
            if (d.lengthSq() > 0.01f) { x.standYaw = std::atan2(d.x, d.z); x.hasStandYaw = true; }
        }
        // Async LLM line in flight?
        if (c.waitingLLM) {
            bool ready = c.llmFuture.valid() && c.llmFuture.wait_for(std::chrono::seconds(0)) == std::future_status::ready;
            if (ready || nowSeconds() > c.llmDeadlineReal) {
                std::string text = ready ? c.llmFuture.get() : "";
                // sanitise: one line, no stage directions, reasonable length
                size_t nl = text.find('\n'); if (nl != std::string::npos) text = text.substr(0, nl);
                text.erase(std::remove(text.begin(), text.end(), '*'), text.end());
                while (!text.empty() && (text.front() == ' ' || text.front() == '"')) text.erase(text.begin());
                while (!text.empty() && (text.back() == ' ' || text.back() == '"')) text.pop_back();
                bool ok = text.size() >= 4 && text.size() <= 220 && text.find(':') == std::string::npos;
                Houseguest& s = w_.hgs[c.llmSpeaker];
                w_.speak(c.llmSpeaker, ok ? text : c.llmFallback, c.llmWhisper, styleFor(c.llmAct, s), actName(c.llmAct));
                if (ok) w_.transcript.back().llm = true;
                c.waitingLLM = false;
                c.nextTurn = w_.speakingUntil(c.llmSpeaker) + w_.rng.range(0.3f, 1.1f);
            }
            continue;
        }
        if (w_.time < c.nextTurn) continue;
        bool busy = false; for (int m : c.members) if (w_.speakingUntil(m) > w_.time + 0.05) busy = true;
        if (busy) continue;
        // Choose next speaker.
        int s = -1;
        if (c.pendingTo >= 0 && std::find(c.members.begin(), c.members.end(), c.pendingTo) != c.members.end()) s = c.pendingTo;
        else {
            float bestW = -1;
            for (int m : c.members) {
                if (m == c.lastSpeaker && c.members.size() > 1) continue;
                float wgt = 0.3f + w_.hgs[m].pers[T_SOCIABILITY] + w_.hgs[m].pers[T_CONFIDENCE] * 0.5f + w_.rng.range(0, 0.8f);
                if (c.turns == 0 && m == c.initiator) wgt += 5;
                if (wgt > bestW) { bestW = wgt; s = m; }
            }
        }
        if (s < 0) continue;
        int listener = -1, subject = -1;
        Act a;
        bool mustAnswer = c.pendingTo >= 0 && (c.pendingAct == Act::ProposeAlliance || c.pendingAct == Act::Deal || c.pendingAct == Act::Apologize);
        if (c.turns >= c.maxTurns + (mustAnswer ? 2 : 0)) { a = Act::Goodbye; c.pendingTo = -1; }
        else a = chooseAct(c, s, listener, subject);
        if (listener < 0) { for (int m : c.members) if (m != s) { listener = m; if (m == c.lastSpeaker) break; } }
        say(c, s, listener, a, subject);
        c.turns++;
        if (a == Act::Goodbye) {
            // Wrap up: everyone returns to their routines.
            for (int m : c.members) {
                Houseguest& x = w_.hgs[m];
                x.convo = -1; x.act = Activity::Idle; x.hasStandYaw = false;
                x.social = clampf(x.social + 0.15f + 0.04f * c.turns, 0, 1);
                x.lastConvoEnd = w_.time;
                x.nextDecision = w_.time + w_.rng.range(3, 10);
            }
            c.members.clear();
        }
    }
    convs_.erase(std::remove_if(convs_.begin(), convs_.end(), [](const Conversation& c) { return c.members.empty(); }), convs_.end());
}

// ---------------------------------------------------------------- decision
Act ConversationSystem::chooseAct(Conversation& c, int s, int& l, int& subject) {
    Houseguest& h = w_.hgs[s];
    const Personality& P = h.pers;
    Season* season = w_.season;
    // Respond to whatever is pending.
    if (c.pendingTo == s) {
        l = c.pendingFrom;
        subject = c.pendingSubject;
        const Relationship& r = h.rel[l];
        Act p = c.pendingAct;
        c.pendingTo = c.pendingFrom = -1;
        c.lastWasResponse = true;
        switch (p) {
            case Act::Greet: return r.familiarity < 0.15f ? Act::Intro : Act::Greet;
            case Act::Intro: return Act::Intro;
            case Act::Ask: return Act::Answer;
            case Act::Joke: return w_.rng.chance(0.35f + P[T_HUMOR] * 0.4f + r.friendship * 0.3f) ? Act::Laugh : Act::SmallTalk;
            case Act::Story: case Act::SmallTalk: return w_.rng.chance(0.4f) ? Act::Agree : (w_.rng.chance(0.5f) ? Act::Ask : Act::Story);
            case Act::Compliment: return Act::Agree;
            case Act::Comfort: return Act::Agree;
            case Act::Flirt: return (r.attraction > 0.5f) ? Act::Flirt : Act::Laugh;
            case Act::JuryTalk: return Act::JuryTalk;
            case Act::ProposeAlliance: {
                float trustAll = r.trust * 0.5f + std::max(0.f, r.friendship) * 0.4f;
                for (int m : c.proposedMembers) if (m != s && m != l) trustAll += h.rel[m].opinion() * 0.15f;
                int existing = 0; for (auto& al : w_.alliances) if (al.active && al.has(s)) existing++;
                float yes = trustAll + P[T_TRUST] * 0.25f + P[T_STRATEGY] * 0.1f - existing * 0.18f - r.suspicion * 0.6f;
                if (h.targetOut >= 0 && std::find(c.proposedMembers.begin(), c.proposedMembers.end(), h.targetOut) != c.proposedMembers.end()) yes -= 0.5f;
                return w_.rng.chance(clampf(yes, 0.03f, 0.95f)) ? Act::AcceptAlliance : Act::DeclineAlliance;
            }
            case Act::Deal: {
                float yes = r.trust * 0.6f + r.friendship * 0.3f + P[T_LOYALTY] * 0.2f - r.suspicion * 0.5f;
                return w_.rng.chance(clampf(yes, 0.05f, 0.95f)) ? Act::AcceptDeal : Act::Disagree;
            }
            case Act::ShareTarget: {
                if (subject >= 0 && (w_.allianceOf(s, subject) >= 0 || h.rel[subject].friendship > 0.5f)) return Act::Defend;
                return h.rel[subject >= 0 ? subject : l].opinion() < 0.1f || w_.rng.chance(0.4f) ? Act::Agree : Act::Disagree;
            }
            case Act::Campaign: case Act::Lobby: case Act::GameTalk: case Act::CheckIn:
                return r.opinion() > 0.2f || P[T_CONFLICT_AVOIDANCE] > 0.6f ? Act::Agree : (w_.rng.chance(0.5f) ? Act::Answer : Act::Disagree);
            case Act::Reveal: return Act::Sympathize;
            case Act::Argue:
                if (P[T_CONFLICT_AVOIDANCE] > 0.65f || r.friendship > 0.4f) return w_.rng.chance(0.5f) ? Act::Apologize : Act::Defend;
                return h.anger > 0.35f && w_.rng.chance(0.6f) ? Act::Argue : Act::Defend;
            case Act::Defend: return h.anger > 0.5f && w_.rng.chance(0.4f) ? Act::Argue : (w_.rng.chance(0.4f) ? Act::Apologize : Act::Disagree);
            case Act::Apologize: return r.resentment < 0.5f || P[T_EMPATHY] > 0.55f ? Act::Forgive : Act::Disagree;
            default: break;
        }
    }
    c.lastWasResponse = false;
    // Pick a listener: usually the person who just spoke, otherwise someone else in the group.
    std::vector<int> others; for (int m : c.members) if (m != s) others.push_back(m);
    l = (c.lastSpeaker >= 0 && c.lastSpeaker != s && w_.rng.chance(0.7f)) ? c.lastSpeaker : others[w_.rng.next() % others.size()];
    const Relationship& r = h.rel[l];
    Houseguest& L = w_.hgs[l];
    if (c.jury) return c.turns == 0 ? Act::Greet : Act::JuryTalk;
    if (c.turns == 0) return r.familiarity < 0.12f ? Act::Intro : Act::Greet;
    if (r.familiarity < 0.18f && w_.rng.chance(0.5f)) return w_.rng.chance(0.5f) ? Act::Ask : Act::Intro;
    // Emotions first.
    if (r.resentment > 0.45f && h.anger > 0.25f && P[T_CONFLICT_AVOIDANCE] < 0.6f && !recentArgument(s, l, 8) && w_.rng.chance(0.5f + P[T_IMPULSIVENESS] * 0.4f)) return Act::Argue;
    if (r.resentment > 0.35f && r.friendship > 0.15f && P[T_EMPATHY] > 0.5f && w_.rng.chance(0.3f)) return Act::Apologize;
    if ((L.stress > 0.6f || (season && season->isNominee(l))) && P[T_EMPATHY] > 0.45f && w_.rng.chance(0.35f)) return Act::Comfort;
    bool canStrategize = c.strategic || c.whisper || privateEnough(c);
    if (canStrategize && season) {
        // Nominee campaigning for votes / veto.
        if (season->isNominee(s) && season->campaigning() && w_.rng.chance(0.6f)) return Act::Campaign;
        // Lobby the HOH about my target.
        if (season->hoh == l && h.targetOut >= 0 && h.targetOut != l && w_.rng.chance(0.55f)) { subject = h.targetOut; return Act::Lobby; }
        // Share secrets (betray a confidence or warn an ally).
        for (auto& f : h.knowledge) {
            if (f.shared || f.type != FactType::WantsOut) continue;
            if (f.b == l && f.a != l && r.trust > 0.45f && h.rel[f.a].opinion() < r.opinion() && w_.rng.chance(0.4f + P[T_LOYALTY] * 0.3f)) { f.shared = true; subject = f.a; return Act::Reveal; }
        }
        int existing = 0; for (auto& al : w_.alliances) if (al.active && al.has(s)) existing++;
        bool together = w_.allianceOf(s, l) >= 0;
        if (!together && existing < 2 && r.trust > 0.42f && r.friendship > 0.22f && w_.rng.chance(0.2f + P[T_STRATEGY] * 0.35f + P[T_LEADERSHIP] * 0.15f)) {
            c.proposedMembers = {s, l};
            // Invite another trusted ally of mine who is liked by the listener.
            if (w_.rng.chance(0.5f)) {
                int extra = -1; float bestO = 0.3f;
                for (auto& o : w_.hgs) if (o.active && o.idx != s && o.idx != l && h.rel[o.idx].opinion() > bestO && L.rel[o.idx].opinion() > 0) { bestO = h.rel[o.idx].opinion(); extra = o.idx; }
                if (extra >= 0) c.proposedMembers.push_back(extra);
            }
            return Act::ProposeAlliance;
        }
        if (h.targetOut >= 0 && h.targetOut != l && w_.rng.chance(0.35f + P[T_STRATEGY] * 0.2f)) { subject = h.targetOut; return Act::ShareTarget; }
        if (together && w_.activeCount() <= 8 && r.trust > 0.6f && w_.rng.chance(0.15f)) return Act::Deal;
        if (w_.rng.chance(0.45f)) return together ? Act::CheckIn : Act::GameTalk;
    }
    // Social.
    if (r.attraction > 0.55f && L.rel[s].attraction > 0.55f && w_.rng.chance(0.25f)) return Act::Flirt;
    float joke = P[T_HUMOR] * 0.5f, story = 0.25f, ask = 0.2f + P[T_EMPATHY] * 0.1f, small = 0.35f, compl_ = P[T_EMPATHY] * 0.15f + P[T_MANIPULATION] * 0.1f;
    float game = season && season->week > 0 ? 0.12f + P[T_STRATEGY] * 0.1f : 0;
    float tot = joke + story + ask + small + compl_ + game, x = w_.rng.range(0, tot);
    if ((x -= joke) < 0) return Act::Joke;
    if ((x -= story) < 0) return Act::Story;
    if ((x -= ask) < 0) return Act::Ask;
    if ((x -= small) < 0) return Act::SmallTalk;
    if ((x -= compl_) < 0) return Act::Compliment;
    return Act::GameTalk;
}

// ---------------------------------------------------------------- effects
static void informBetrayal(World& w, int holder, const Fact& f) {
    // holder learned that f.a wants holder out; if they are allies that is a betrayal.
    if (f.type != FactType::WantsOut || f.b != holder || f.a == holder) return;
    Relationship& r = w.rel(holder, f.a);
    bool allies = w.allianceOf(holder, f.a) >= 0;
    r.suspicion = clampf(r.suspicion + 0.25f * f.confidence, 0, 1);
    r.trust = clampf(r.trust - 0.2f * f.confidence, 0, 1);
    r.resentment = clampf(r.resentment + (allies ? 0.35f : 0.15f) * f.confidence, 0, 1);
    w.hgs[holder].anger = clampf(w.hgs[holder].anger + 0.3f, 0, 1);
    if (allies) {
        r.betrayal = clampf(r.betrayal + 0.5f, 0, 1);
        int ev = w.addEvent("betrayal_discovered", w.hgs[holder].first + " learns that ally " + w.hgs[f.a].first + " wants them out.", {holder, f.a}, 0.75f,
                            "Source: " + (f.source >= 0 ? w.hgs[f.source].first : std::string("overheard")));
        w.hgs[holder].remember({w.time, "Found out " + w.hgs[f.a].first + " wants me gone, even though we're in an alliance.", "betrayal", {f.a}, 0.9f, -0.9f, ev});
    }
    if (w.hgs[holder].targetOut < 0 || w.rng.chance(0.5f)) w.hgs[holder].targetOut = f.a;
}

void ConversationSystem::apply(Conversation& c, Act a, int s, int l, int subject, const std::vector<int>& heard) {
    Houseguest& S = w_.hgs[s];
    auto& rng = w_.rng;
    std::vector<int> members = c.members;
    // Everyone in the conversation gets to know each other a little.
    for (int m : members) if (m != s) {
        Relationship& r = w_.hgs[m].rel[s];
        r.familiarity = clampf(r.familiarity + 0.03f, 0, 1);
        r.lastTalk = w_.time;
        Relationship& r2 = S.rel[m];
        r2.familiarity = clampf(r2.familiarity + 0.02f, 0, 1);
        r2.lastTalk = w_.time;
    }
    std::vector<int> eavesdroppers;
    for (int x : heard) if (std::find(members.begin(), members.end(), x) == members.end()) eavesdroppers.push_back(x);
    float lis = l >= 0 ? w_.hgs[l].pers[T_HUMOR] : 0.5f;
    int pendingBefore = c.pendingTo;
    switch (a) {
        case Act::Greet: case Act::Intro: case Act::Ask: case Act::Story: case Act::SmallTalk:
            if (l >= 0) { w_.adjust(l, s, 0.012f + S.pers[T_SOCIABILITY] * 0.01f, 0.005f); w_.adjust(s, l, 0.008f); }
            if (a != Act::Answer && a != Act::Intro && l >= 0) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; }
            if (a == Act::Intro && l >= 0 && w_.hgs[l].rel[s].familiarity < 0.25f) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = Act::Intro; }
            if (a == Act::Intro && l >= 0 && S.rel[l].conversations == 0) {
                w_.addEvent("introduction", S.first + " introduces themselves to " + w_.hgs[l].first + ".", {s, l}, 0.3f);
            }
            if (l >= 0) S.rel[l].conversations++;
            break;
        case Act::Answer:
            if (l >= 0) { w_.adjust(l, s, 0.015f, 0.01f); w_.adjust(s, l, 0.01f); }
            break;
        case Act::Joke:
            if (l >= 0) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; }
            for (int m : members) if (m != s) w_.adjust(m, s, 0.01f + w_.hgs[m].pers[T_HUMOR] * 0.02f);
            break;
        case Act::Laugh:
            if (l >= 0) { w_.adjust(s, l, 0.03f); w_.adjust(l, s, 0.02f); S.happiness = clampf(S.happiness + 0.05f, 0, 1); S.anim.expr = Expression::Laugh;
                if (rng.chance(0.08f)) w_.addEvent("joke", S.first + " cracks up at " + w_.hgs[l].first + "'s joke in the " + w_.house.room(S.currentRoom)->name + ".", {l, s}, 0.35f); }
            break;
        case Act::Compliment:
            if (l >= 0) { float k = 1 - w_.hgs[l].rel[s].suspicion; w_.adjust(l, s, 0.035f * k, 0.01f * k); c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; }
            break;
        case Act::Agree:
            if (l >= 0) { w_.adjust(l, s, 0.02f, 0.01f); w_.adjust(s, l, 0.01f); }
            if (l >= 0 && (c.lastAct == Act::Campaign || c.lastAct == Act::Lobby) ) {
                // Agreeing to a campaign nudges the voter's intention; the promise is remembered by both.
                Fact f{FactType::Promise, s, l, -1}; w_.witnessAll(f, {s, l}, s);
                if (c.lastAct == Act::Lobby && subject >= 0 && w_.season && w_.season->hoh == s) {
                    if (S.targetOut < 0 || rng.chance(0.3f * S.rel[l].trust)) S.targetOut = subject;
                }
            }
            if (l >= 0 && c.lastAct == Act::ShareTarget && subject >= 0) {
                if (S.targetOut < 0 && rng.chance(0.5f)) S.targetOut = subject;
                S.rel[subject].suspicion = clampf(S.rel[subject].suspicion + 0.05f, 0, 1);
            }
            break;
        case Act::Disagree:
            if (l >= 0) { w_.adjust(l, s, -0.02f, -0.01f); }
            break;
        case Act::Sympathize: case Act::Comfort:
            if (l >= 0) { w_.adjust(l, s, 0.04f, 0.02f); w_.hgs[l].stress = clampf(w_.hgs[l].stress - 0.06f, 0, 1); w_.hgs[l].happiness = clampf(w_.hgs[l].happiness + 0.04f, 0, 1);
                if (a == Act::Comfort) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; if (w_.hgs[l].stress > 0.5f && rng.chance(0.25f)) S.anim.pose = PoseType::Hug; } }
            break;
        case Act::GameTalk: case Act::CheckIn:
            if (l >= 0) { w_.adjust(l, s, 0.01f, 0.015f); S.rel[l].dependency = clampf(S.rel[l].dependency + 0.03f, 0, 1); c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; }
            break;
        case Act::ShareTarget: {
            if (l < 0 || subject < 0) break;
            Fact f{FactType::WantsOut, s, subject, -1, w_.time, s, 0.9f};
            w_.hgs[l].learn(f);
            w_.adjust(l, s, 0.01f, 0.03f);
            c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; c.pendingSubject = subject;
            for (int e : eavesdroppers) { Fact g = f; g.source = -1; g.confidence = c.whisper ? 0.6f : 0.85f; if (w_.hgs[e].learn(g)) { informBetrayal(w_, e, g);
                w_.hgs[e].rel[s].suspicion = clampf(w_.hgs[e].rel[s].suspicion + 0.1f, 0, 1);
                w_.addEvent("overheard", w_.hgs[e].first + " overhears " + S.first + " talking about getting " + w_.hgs[subject].first + " out.", {e, s, subject}, 0.65f); } }
            if (std::find(heard.begin(), heard.end(), subject) != heard.end() && subject != l) informBetrayal(w_, subject, Fact{FactType::WantsOut, s, subject, -1, w_.time, -1, 1});
            w_.addEvent("strategy", S.first + " tells " + w_.hgs[l].first + " they want " + w_.hgs[subject].first + " out.", {s, l, subject}, 0.5f, "target: " + w_.hgs[subject].name);
            break;
        }
        case Act::ProposeAlliance:
            if (l >= 0) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; }
            for (int e : eavesdroppers) for (int m : c.proposedMembers) w_.hgs[e].rel[m].suspicion = clampf(w_.hgs[e].rel[m].suspicion + 0.08f, 0, 1);
            break;
        case Act::AcceptAlliance: {
            if (l < 0) break;
            std::vector<int> mem = c.proposedMembers.empty() ? std::vector<int>{s, l} : c.proposedMembers;
            if (std::find(mem.begin(), mem.end(), s) == mem.end()) mem.push_back(s);
            Alliance al; al.id = w_.nextAllianceId++; al.name = allianceName(); al.members = mem; al.founder = l; al.formed = w_.time;
            w_.alliances.push_back(al);
            for (int x : mem) for (int y : mem) if (x != y) { Relationship& rr = w_.rel(x, y); rr.loyalty = clampf(rr.loyalty + 0.3f, 0, 1); rr.trust = clampf(rr.trust + 0.12f, 0, 1); rr.dependency = clampf(rr.dependency + 0.2f, 0, 1); }
            Fact f{FactType::AllianceExists, mem[0], mem.size() > 1 ? mem[1] : -1, al.id};
            w_.witnessAll(f, mem, -1);
            std::string names; for (size_t i = 0; i < mem.size(); i++) names += (i ? (i + 1 == mem.size() ? " and " : ", ") : "") + w_.hgs[mem[i]].first;
            int ev = w_.addEvent("alliance", "A new alliance forms between " + names + ".", mem, 0.8f, "Alliance name: " + al.name);
            w_.rememberAll(mem, "Formed the alliance '" + al.name + "' with " + names + ".", "alliance", 0.8f, 0.6f, ev);
            for (int e : eavesdroppers) {
                Fact g = f; g.source = -1; g.confidence = 0.7f;
                if (w_.hgs[e].learn(g)) for (int m : mem) { Relationship& rr = w_.rel(e, m); rr.suspicion = clampf(rr.suspicion + 0.2f, 0, 1); rr.trust = clampf(rr.trust - 0.05f, 0, 1); }
                w_.hgs[e].remember({w_.time, "Overheard " + names + " forming an alliance.", "overheard", mem, 0.7f, -0.4f, ev});
            }
            c.proposedMembers.clear();
            break;
        }
        case Act::DeclineAlliance:
            if (l >= 0) { w_.adjust(l, s, -0.04f, -0.08f); w_.rel(l, s).suspicion = clampf(w_.rel(l, s).suspicion + 0.08f, 0, 1);
                w_.addEvent("alliance_declined", S.first + " turns down an alliance offer from " + w_.hgs[l].first + ".", {s, l}, 0.45f); }
            c.proposedMembers.clear();
            break;
        case Act::Reveal:
            if (l >= 0 && subject >= 0) {
                Fact f{FactType::WantsOut, subject, l, -1, w_.time, s, 0.8f};
                if (w_.hgs[l].learn(f)) informBetrayal(w_, l, f);
                w_.adjust(l, s, 0.05f, 0.1f);
                w_.rel(l, s).loyalty = clampf(w_.rel(l, s).loyalty + 0.05f, 0, 1);
                c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; c.pendingSubject = subject;
                w_.addEvent("secret_shared", S.first + " warns " + w_.hgs[l].first + " that " + w_.hgs[subject].first + " is coming after them.", {s, l, subject}, 0.6f);
            }
            break;
        case Act::Campaign:
            if (l >= 0) {
                float persuade = S.pers[T_PERSUASION] * 0.06f;
                w_.adjust(l, s, persuade, persuade * 0.5f);
                c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a;
            }
            break;
        case Act::Lobby:
            if (l >= 0) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; c.pendingSubject = subject;
                if (subject >= 0) { Fact f{FactType::WantsOut, s, subject, -1, w_.time, s, 0.9f}; w_.hgs[l].learn(f); } }
            break;
        case Act::Deal:
            if (l >= 0) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; }
            break;
        case Act::AcceptDeal:
            if (l >= 0) {
                Fact f{FactType::Promise, s, l, 1}; w_.witnessAll(f, {s, l}, -1);
                w_.rel(s, l).loyalty = clampf(w_.rel(s, l).loyalty + 0.25f, 0, 1); w_.rel(l, s).loyalty = clampf(w_.rel(l, s).loyalty + 0.25f, 0, 1);
                w_.addEvent("final_deal", S.first + " and " + w_.hgs[l].first + " make a final-two deal.", {s, l}, 0.7f, "final two deal");
            }
            break;
        case Act::Argue: case Act::Defend:
            if (l >= 0) {
                w_.adjust(l, s, -0.06f, -0.04f, 0.07f); w_.adjust(s, l, -0.04f, 0, 0.04f);
                w_.hgs[l].anger = clampf(w_.hgs[l].anger + 0.15f, 0, 1); S.anger = clampf(S.anger + 0.08f, 0, 1);
                w_.hgs[l].rel[s].rivalry = clampf(w_.hgs[l].rel[s].rivalry + 0.05f, 0, 1);
                c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a;
                bool recentFight = false;
                for (auto it = w_.events.rbegin(); it != w_.events.rend() && w_.time - it->time < 6 * 3600; ++it)
                    if (it->type == "argument" && it->who.size() >= 2 && ((it->who[0] == s && it->who[1] == l) || (it->who[0] == l && it->who[1] == s))) { recentFight = true; break; }
                if (a == Act::Argue && c.lastAct != Act::Argue && !recentFight) {
                    std::vector<int> who = {s, l};
                    int ev = w_.addEvent("argument", S.first + " and " + w_.hgs[l].first + " get into an argument in the " + w_.house.room(S.currentRoom)->name + ".", who, 0.7f);
                    std::vector<int> all = heard; all.push_back(s);
                    w_.rememberAll(all, S.first + " and " + w_.hgs[l].first + " argued.", "argument", 0.6f, -0.6f, ev);
                }
                if (c.turns > 3 && rng.chance(0.3f)) c.maxTurns = c.turns + 1;  // someone storms off soon
            }
            break;
        case Act::Apologize:
            if (l >= 0) { c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a; S.anger = clampf(S.anger - 0.2f, 0, 1); }
            break;
        case Act::Forgive:
            if (l >= 0) {
                Relationship& rr = S.rel[l]; rr.resentment = clampf(rr.resentment - 0.25f, 0, 1); rr.friendship = clampf(rr.friendship + 0.06f, -1, 1);
                Relationship& r2 = w_.rel(l, s); r2.resentment = clampf(r2.resentment - 0.15f, 0, 1); r2.friendship = clampf(r2.friendship + 0.05f, -1, 1);
                S.anger = clampf(S.anger - 0.3f, 0, 1); w_.hgs[l].anger = clampf(w_.hgs[l].anger - 0.3f, 0, 1);
                w_.addEvent("reconcile", S.first + " and " + w_.hgs[l].first + " make up.", {s, l}, 0.55f);
                if (rng.chance(0.4f)) { S.anim.pose = PoseType::Hug; }
            }
            break;
        case Act::Flirt:
            if (l >= 0) { Relationship& rr = w_.rel(l, s); rr.attraction = clampf(rr.attraction + 0.04f, 0, 1); w_.adjust(l, s, 0.02f);
                c.pendingTo = l; c.pendingFrom = s; c.pendingAct = a;
                bool recent = false;
                for (auto it = w_.events.rbegin(); it != w_.events.rend() && w_.time - it->time < 86400 * 3; ++it)
                    if (it->type == "showmance" && it->who.size() == 2 && ((it->who[0] == s && it->who[1] == l) || (it->who[0] == l && it->who[1] == s))) { recent = true; break; }
                if (!recent && w_.rel(s, l).attraction > 0.7f && rr.attraction > 0.7f && rng.chance(0.1f)) w_.addEvent("showmance", S.first + " and " + w_.hgs[l].first + " are getting close.", {s, l}, 0.6f); }
            break;
        case Act::JuryTalk:
            if (l >= 0) { w_.adjust(l, s, 0.01f); c.pendingTo = rng.chance(0.6f) ? l : -1; c.pendingFrom = s; c.pendingAct = a; }
            break;
        case Act::Goodbye: default: break;
    }
    (void)lis;
    // A reply only asks for a reply back when it escalates (argument) or makes a new proposal.
    if (c.lastWasResponse && c.pendingTo != pendingBefore && !(a == Act::Argue || a == Act::Defend || a == Act::Apologize || a == Act::ProposeAlliance || a == Act::Deal || a == Act::Flirt))
        c.pendingTo = c.pendingFrom = -1;
    if (c.lastWasResponse && (a == Act::Argue || a == Act::Defend) && w_.rng.chance(0.3f)) c.pendingTo = c.pendingFrom = -1;
    // Attraction grows slowly between compatible adult fictional contestants who spend time together.
    if (l >= 0 && (a == Act::Laugh || a == Act::Compliment) && S.sourceLabel.find("Original fictional") != std::string::npos &&
        w_.hgs[l].sourceLabel.find("Original fictional") != std::string::npos && S.sex != w_.hgs[l].sex)
        S.rel[l].attraction = clampf(S.rel[l].attraction + 0.01f * (1 + S.pers[T_IMPULSIVENESS]), 0, 1);
    // Memorable moments.
    if (l >= 0 && (a == Act::Story || a == Act::Joke) && rng.chance(0.1f)) w_.hgs[l].remember({w_.time, S.first + " told me " + (a == Act::Joke ? "a joke" : "a story") + " in the " + w_.house.room(S.currentRoom)->name + ".", actName(a), {s}, 0.25f, 0.3f, -1});
    if (isStrategicAct(a) && l >= 0) S.rel[l].dependency = clampf(S.rel[l].dependency + 0.01f, 0, 1);
}

void ConversationSystem::say(Conversation& c, int s, int l, Act a, int subject) {
    Houseguest& h = w_.hgs[s];
    bool whisper = c.whisper || (isStrategicAct(a) && !privateEnough(c));
    std::string text = realize(a, s, l, c, subject);
    if (!text.empty() && text[0] >= 'a' && text[0] <= 'z') text[0] = char(text[0] - 'a' + 'A');
    std::vector<int> heard = w_.listeners(s, whisper);
    // Ensure conversation members hear the line even when spread out.
    for (int m : c.members) if (m != s && std::find(heard.begin(), heard.end(), m) == heard.end()) heard.push_back(m);
    apply(c, a, s, l, subject, heard);
    c.lastAct = a; c.lastActBy = s; c.lastSpeaker = s;
    // Optional local LLM rewrites the line in the character's voice. The act and its effects are already decided.
    if (w_.llm && w_.cfg.useLLM && w_.llm->available() && a != Act::Laugh && a != Act::Goodbye) {
        Houseguest& L = w_.hgs[l >= 0 ? l : s];
        std::string prompt = strf(
            "You write one line of natural spoken dialogue for a fictional reality-TV houseguest. Stay under 25 words. No stage directions.\n"
            "Speaker: %s, %s, personality: %s.\nTalking to: %s.\nIntent: %s.\nWhispering: %s.\nPlain meaning to express: \"%s\"\nLine:",
            h.first.c_str(), h.occupation.c_str(), h.pers.archetype.c_str(), L.first.c_str(), actName(a), whisper ? "yes" : "no", text.c_str());
        c.llmFuture = w_.llm->complete(prompt);
        c.waitingLLM = true; c.llmDeadlineReal = nowSeconds() + w_.llm->config().timeoutSeconds;
        c.llmSpeaker = s; c.llmWhisper = whisper; c.llmAct = a; c.llmFallback = text;
    } else {
        w_.speak(s, text, whisper, styleFor(a, h), actName(a));
        c.nextTurn = w_.speakingUntil(s) + w_.rng.range(0.25f, 1.1f) * (a == Act::Argue ? 0.4f : 1.f);
        if (h.pers[T_IMPULSIVENESS] > 0.7f && w_.rng.chance(0.15f)) c.nextTurn = w_.speakingUntil(s) - 0.4;  // interruption
    }
    if (a == Act::Laugh) h.anim.expr = Expression::Laugh;
    if (a == Act::Argue) h.anim.expr = Expression::Angry;
    if (a == Act::Joke || a == Act::Flirt) h.anim.expr = Expression::Happy;
}

// ---------------------------------------------------------------- language
std::string ConversationSystem::pick(Houseguest& h, const std::string& key, const std::vector<std::string>& v) {
    // Avoid variants this speaker used recently.
    std::vector<int> idx; for (int i = 0; i < (int)v.size(); i++) idx.push_back(i);
    w_.rng.shuffle(idx);
    for (int i : idx) {
        std::string tag = key + "#" + std::to_string(i);
        if (std::find(h.recentTemplates.begin(), h.recentTemplates.end(), tag) == h.recentTemplates.end()) {
            h.recentTemplates.push_back(tag);
            if (h.recentTemplates.size() > 40) h.recentTemplates.erase(h.recentTemplates.begin());
            return v[i];
        }
    }
    return v[idx[0]];
}

static std::string fill(std::string t, const std::map<std::string, std::string>& vars) {
    for (auto& kv : vars) {
        std::string k = "{" + kv.first + "}";
        size_t p;
        while ((p = t.find(k)) != std::string::npos) t.replace(p, k.size(), kv.second);
    }
    return t;
}

std::string ConversationSystem::topicLine(Conversation& c, int s, int l) {
    Houseguest& h = w_.hgs[s];
    // 1) Something public that actually happened recently and that the speaker remembers.
    static const std::set<std::string> publicKinds = {"argument", "joke", "competition", "ceremony", "eviction", "twist", "conversation"};
    std::vector<const GameEvent*> evs;
    for (auto& m : h.memories) {
        if (w_.time - m.time > 86400 * 2 || m.eventId < 0 || !publicKinds.count(m.kind)) continue;
        if (std::find(c.topicsUsed.begin(), c.topicsUsed.end(), m.eventId) != c.topicsUsed.end()) continue;
        for (auto it = w_.events.rbegin(); it != w_.events.rend(); ++it) if (it->id == m.eventId) { if (it->spoiler.empty()) evs.push_back(&*it); break; }
    }
    if (!evs.empty() && w_.rng.chance(0.55f)) {
        const GameEvent* e = evs[w_.rng.next() % evs.size()];
        c.topicsUsed.push_back(e->id);
        std::string t = e->text;
        bool involvesMe = std::find(e->who.begin(), e->who.end(), s) != e->who.end();
        if (involvesMe) return pick(h, "memself", {"I'm still thinking about what happened. " + t, "Can we talk about yesterday? " + t + " I didn't expect that.", "Honestly? " + t + " I'm still processing it."});
        return pick(h, "mem", {"Did you see that? " + t, "Everyone's talking about it. " + t, "I keep thinking about this: " + t, "Okay, so, " + t + " Thoughts?"});
    }
    // 2) What is going on around them.
    float hr = w_.hour();
    std::vector<std::string> v;
    std::string roomName = w_.house.room(h.currentRoom) ? w_.house.room(h.currentRoom)->name : "house";
    if (hr < 11) v = {"I did not sleep at all last night. Somebody was snoring like a chainsaw.", "Is there coffee? Please tell me there's still coffee.", "Morning already? The days in here run together."};
    else if (hr < 17) v = {"It is so hot out by the pool today.", "I could eat again and we just had lunch.", "I counted the tiles in the " + roomName + " earlier. That's where I'm at mentally."};
    else v = {"What's for dinner tonight? I'm starving.", "The lights in here at night make everything feel dramatic.", "Day " + std::to_string(w_.day()) + ". Can you believe it's only day " + std::to_string(w_.day()) + "?"};
    for (auto& e : w_.events) if (w_.time - e.time < 3600 * 3 && e.type == "cooking" && !e.who.empty() && e.who[0] != s) { v.push_back("Did you try what " + w_.hgs[e.who[0]].first + " cooked? It was actually good."); break; }
    for (auto& e : w_.events) if (w_.time - e.time < 3600 * 4 && e.type == "exercise" && !e.who.empty() && e.who[0] != s) { v.push_back(w_.hgs[e.who[0]].first + " has been working out every single day. It's intimidating."); break; }
    v.push_back("Back home in " + h.hometown + " I'd be at work right now. " + h.occupation + " life never stops.");
    v.push_back("What do you miss most from the outside? For me it's my own bed.");
    (void)l;
    return pick(h, "topic", v);
}

std::string ConversationSystem::realize(Act a, int s, int l, Conversation& c, int subject) {
    Houseguest& h = w_.hgs[s];
    Houseguest& L = w_.hgs[l >= 0 ? l : s];
    const Personality& P = h.pers;
    std::string sub = subject >= 0 ? w_.hgs[subject].first : "";
    std::string hoh = w_.season && w_.season->hoh >= 0 ? w_.hgs[w_.season->hoh].first : "the HOH";
    std::map<std::string, std::string> V = {{"L", L.first}, {"S", sub}, {"ME", h.first}, {"JOB", h.occupation}, {"TOWN", h.hometown},
                                            {"LJOB", L.occupation}, {"LTOWN", L.hometown}, {"HOH", hoh}, {"DAY", std::to_string(w_.day())}};
    bool warm = h.rel[L.idx].friendship > 0.3f;
    bool blunt = P[T_CONFLICT_AVOIDANCE] < 0.35f;
    switch (a) {
        case Act::Greet:
            return fill(pick(h, "greet", warm ? std::vector<std::string>{"Hey {L}! There you are.", "{L}, my favorite person in this house.", "Okay {L}, sit with me for a second.", "Hey you. How are you holding up?"}
                                              : std::vector<std::string>{"Hey {L}.", "Hi {L}, how's it going?", "{L}, got a minute?", "Hey, what's up?"}), V);
        case Act::Intro: {
            std::string extra = h.sourceLabel.find("Family") != std::string::npos ? pick(h, "introfam", {" I'm here representing my branch of the family tree.", " Apparently we're all connected somewhere in the family tree, which is wild.", ""})
                                                                                   : pick(h, "introfic", {" I came here to win, but nicely.", " First time doing anything like this.", ""});
            return fill(pick(h, "intro", {"I'm {ME}, by the way. I'm a {JOB} from {TOWN}.", "We haven't really talked yet. I'm {ME}, {JOB}, from {TOWN}.",
                                          "Hi, I'm {ME}. {TOWN} born and raised.", "I'm {ME}. What do you do outside of here, {L}?"}), V) + extra;
        }
        case Act::Ask:
            return fill(pick(h, "ask", {"So what's your strategy for the week, {L}? Or is that too forward?", "How are you really doing in here?", "What do you do back home, {L}?",
                                        "Who in this house do you trust the most? You don't have to say.", "What's the first thing you'll eat when you get out?",
                                        "Have you been sleeping at all?", "What do you think of the HOH room so far?"}), V);
        case Act::Answer:
            if (c.lastAct == Act::Campaign || c.lastAct == Act::Lobby || c.lastAct == Act::GameTalk || c.lastAct == Act::CheckIn)
                return fill(pick(h, "ansgame", {"I hear you. I haven't decided anything yet.", "Let me think about it. I don't want to promise something I can't keep.", "Honestly, I'm keeping my options open."}), V);
            return fill(pick(h, "ans", {"Honestly? Up and down. Today's a good day though.", "I'm a {JOB}. It's a lot less exciting than this.", "Fine, I think. This house messes with your head.",
                                        "I'm trying not to overthink everything.", "Pizza. Absolutely pizza.", "Barely. The lights never really go off."}), V);
        case Act::SmallTalk: return topicLine(c, s, l);
        case Act::Story: {
            std::string t = topicLine(c, s, l);
            if (w_.rng.chance(0.5f)) return t;
            return fill(pick(h, "story", {"Okay, so this one time back in {TOWN}, my car broke down in a snowstorm and a stranger towed me with a tractor.",
                                          "I once got lost at a family reunion. At my own family reunion.", "When I started working as a {JOB}, I was terrible at it. Like, legendary bad.",
                                          "My grandmother used to say you learn more at a kitchen table than anywhere else. I think about that in here.",
                                          "Did I ever tell you I tried out for a cooking show once? I burned the rice."}), V);
        }
        case Act::Joke:
            return fill(pick(h, "joke", {"If anyone needs me I'll be in the pantry, emotionally.", "I've been in this house so long I started naming the cameras.",
                                         "My strategy is to be so boring nobody remembers to nominate me.", "The have-not food tastes like cardboard that lost a bet.",
                                         "I'd do a cooking competition but my only recipe is cereal.", "At this point the hot tub knows more secrets than the diary room.",
                                         "Someone used my towel again. I'm not saying I'll go to war, but I'm not not saying it."}), V);
        case Act::Laugh:
            return pick(h, "laugh", {"Ha! Stop it.", "Oh my gosh, that's so true.", "I can't with you.", "That's terrible. I love it.", "Ha, okay, that got me."});
        case Act::Compliment:
            return fill(pick(h, "compl", {"You've been really good to people in here, {L}. People notice.", "You were incredible in that last competition.",
                                          "Honestly you're one of the few people I can actually relax around.", "Your cooking is keeping this house alive."}), V);
        case Act::Agree:
            if (c.lastAct == Act::Campaign) return fill(pick(h, "agreecamp", {"I hear you, {L}. I'll think hard about it.", "You've always been straight with me. That counts.", "Okay. I think you can count on me."}), V);
            if (c.lastAct == Act::Lobby) return fill(pick(h, "agreelobby", {"You're not the first person to say that about {S}.", "That's a good point about {S}. Let me sleep on it.", "Noted. I'm listening."}), V);
            if (c.lastAct == Act::ShareTarget) return fill(pick(h, "agreetarget", {"Yeah, I've noticed {S} too.", "I wouldn't cry if {S} went home.", "Same page. Keep it quiet though."}), V);
            if (c.lastAct == Act::Comfort) return fill(pick(h, "agreecomfort", {"Thank you, {L}. I needed that.", "That means a lot, honestly.", "Okay. Okay, I'm good. Thanks."}), V);
            return fill(pick(h, "agree", {"Exactly.", "Right? That's what I keep saying.", "Totally.", "Hundred percent.", "Yeah, that's fair."}), V);
        case Act::Disagree:
            return fill(pick(h, "disagree", blunt ? std::vector<std::string>{"No. I don't see it that way at all.", "That's not happening, {L}.", "I really don't agree with that."}
                                                  : std::vector<std::string>{"Hmm, I'm not sure about that.", "Maybe. I see it a little differently.", "I don't know, {L}. I need to think about it."}), V);
        case Act::Sympathize:
            if (c.lastAct == Act::Reveal) return fill(pick(h, "react_reveal", {"Wait, {S} said that? About me?", "Are you serious? I trusted {S}.", "Thank you for telling me. I won't forget it."}), V);
            return fill(pick(h, "symp", {"That's really hard. I'm sorry.", "I get it. I've felt that too.", "You're not alone in this."}), V);
        case Act::Comfort:
            return fill(pick(h, "comfort", {"Hey. Whatever happens this week, you're going to be okay.", "Come here. Breathe. We'll figure it out.", "You've got more people on your side than you think.",
                                            "Don't let this place get in your head, {L}."}), V);
        case Act::GameTalk:
            return fill(pick(h, "game", {"So where's your head at this week?", "What are you hearing about the vote?", "I feel like the house is splitting into two sides.",
                                         "{HOH} has a lot of power right now. We should be careful.", "Who do you think is running this game right now?",
                                         "I think somebody big is going to get blindsided soon."}), V);
        case Act::CheckIn:
            return fill(pick(h, "checkin", {"Are we still good? Just checking in.", "We're solid, right? I need to hear it.", "Nothing's changed on my end. You?", "Just making sure we're still on the same page."}), V);
        case Act::ShareTarget:
            return fill(pick(h, "target", {"I'll be honest with you. I think {S} has to go.", "I don't trust {S}. At all.", "If I win HOH, {S} is going up. Just between us.",
                                           "{S} is playing everyone. Watch them.", "{S} is too dangerous to keep around."}), V);
        case Act::ProposeAlliance: {
            std::string others;
            for (int m : c.proposedMembers) if (m != s && m != l) others += (others.empty() ? "" : " and ") + w_.hgs[m].first;
            V["O"] = others;
            if (!others.empty()) return fill(pick(h, "propose3", {"What if it's you, me and {O}? Nobody would see it coming.", "I want to work with you and {O}. Final three, quietly."}), V);
            return fill(pick(h, "propose", {"What if we worked together? For real. Just us.", "I want to make a deal with you. You and me, as far as we can go.",
                                            "I trust you, {L}. Let's look out for each other.", "Nobody suspects us. We could ride this together."}), V);
        }
        case Act::AcceptAlliance:
            return fill(pick(h, "accept", {"I'm in. Let's do this.", "Okay. Deal. But we keep it quiet.", "Yes. I've been waiting for someone to say that.", "Done. You and me."}), V);
        case Act::DeclineAlliance:
            return fill(pick(h, "decline", {"I like you, but I'm not ready to lock in with anyone.", "Let me think about it, okay?", "I'm going to play this on my own for now."}), V);
        case Act::Reveal:
            return fill(pick(h, "reveal", {"You didn't hear this from me, but {S} wants you out.", "Watch your back with {S}. I heard them say your name.", "I need to tell you something. {S} is coming after you."}), V);
        case Act::Campaign:
            return fill(pick(h, "campaign", {"I need your vote this week, {L}. I've never come after you.", "If I stay, I've got your back. I mean that.",
                                             "Please keep me here. I'm not a threat to you.", "Think about who's actually dangerous in this house. It's not me."}), V);
        case Act::Lobby:
            return fill(pick(h, "lobby", {"If I were you, I'd be looking hard at {S}.", "{S} is going to come after you the second they can.", "Honestly? {S} needs to be on the block."}), V);
        case Act::Deal:
            return fill(pick(h, "deal", {"Final two. You and me. Can we promise that?", "If we make it to the end, I want to sit next to you.", "Let's make a final deal, {L}."}), V);
        case Act::AcceptDeal:
            return fill(pick(h, "acceptdeal", {"Final two. I promise.", "Deal. Don't make me regret it.", "You've got it. To the end."}), V);
        case Act::Argue:
            return fill(pick(h, "argue", blunt ? std::vector<std::string>{"You know exactly what you did, {L}.", "Don't talk to me like that.", "I'm done pretending everything's fine between us.", "You've been lying to everyone!"}
                                                : std::vector<std::string>{"I'm sorry, but that really hurt me.", "Why would you say that about me?", "I feel like you've been avoiding me, and I want to know why."}), V);
        case Act::Defend:
            return fill(pick(h, "defend", {"That's not what happened and you know it.", "I never said that.", "Don't put that on me, {L}.", "I've been nothing but honest with you."}), V);
        case Act::Apologize:
            return fill(pick(h, "apology", {"I'm sorry. I said things I shouldn't have.", "I owe you an apology, {L}. I was wrong.", "Can we start over? I hate this tension."}), V);
        case Act::Forgive:
            return fill(pick(h, "forgive", {"Thank you. I appreciate that.", "Okay. Water under the bridge.", "I'm sorry too. Come here."}), V);
        case Act::Flirt:
            return fill(pick(h, "flirt", {"You know you're the best part of this house, right?", "Sit with me tonight by the fire?", "Stop smiling at me like that, people will talk."}), V);
        case Act::Goodbye:
            return fill(pick(h, "bye", {"Okay, I'm going to go grab some food.", "Let's talk later.", "I'll catch you later, {L}.", "Alright, I need a nap.", "Okay, people are coming. Later."}), V);
        case Act::JuryTalk: {
            std::vector<std::string> v = {"I still can't believe I got evicted that week.", "Who do you think is winning this thing?", "I want to see who actually played a good game."};
            for (auto& hg : w_.hgs) if (hg.active && h.rel[hg.idx].resentment > 0.4f) { v.push_back("I'm not voting for " + hg.first + ". Not after what happened."); break; }
            for (auto& hg : w_.hgs) if (hg.active && h.rel[hg.idx].respect > 0.6f) { v.push_back(hg.first + " has played a really smart game, honestly."); break; }
            return fill(pick(h, "jury", v), V);
        }
    }
    return "Hm.";
}

// ---------------------------------------------------------------- monologues & ceremony speech
std::string ConversationSystem::diaryMonologue(int hg) {
    Houseguest& h = w_.hgs[hg];
    std::vector<std::string> parts;
    // Most important recent memory.
    const Memory* best = nullptr;
    for (auto& m : h.memories) if (w_.time - m.time < 86400 && (!best || m.importance > best->importance)) best = &m;
    if (best) {
        std::string t = best->text; if (!t.empty() && t.back() == '.') t.pop_back();
        parts.push_back(pick(h, "diarymem", {"Today was a lot. " + t + ".", "The big thing today: " + t + ".", "So. " + t + ". I'm still thinking about it."}));
        if (best->valence < -0.4f) parts.push_back(pick(h, "diaryneg", {"And honestly, that hurt.", "I'm not going to forget that.", "That changes things for me."}));
        else if (best->valence > 0.4f) parts.push_back(pick(h, "diarypos", {"Which honestly made my day.", "So that felt really good.", "I needed that."}));
    }
    // Strategy (private thoughts).
    int fav = -1, worst = -1; float bo = -9, wo = 9;
    for (auto& o : w_.hgs) if (o.active && o.idx != hg) { float op = h.rel[o.idx].opinion(); if (op > bo) { bo = op; fav = o.idx; } if (op < wo) { wo = op; worst = o.idx; } }
    if (fav >= 0 && bo > 0.2f) parts.push_back(pick(h, "diaryfav", {"Right now my closest person in here is " + w_.hgs[fav].first + ".", "I trust " + w_.hgs[fav].first + " more than anyone right now."}));
    if (h.targetOut >= 0 && w_.hgs[h.targetOut].active) parts.push_back(pick(h, "diarytarget", {"My target is " + w_.hgs[h.targetOut].first + ". Period.", "If I get the chance, " + w_.hgs[h.targetOut].first + " is going home."}));
    else if (worst >= 0 && wo < -0.1f) parts.push_back("I don't really trust " + w_.hgs[worst].first + ".");
    auto allies = w_.alliesOf(hg);
    if (!allies.empty()) parts.push_back(pick(h, "diaryally", {"My alliance is still intact. For now.", "I've got people. That's what matters this week.", "I think my alliance is solid, but you never know in here."}));
    if (w_.season && w_.season->isNominee(hg)) parts.push_back(pick(h, "diarynom", {"Being on the block is the worst feeling. I have to fight.", "I'm on the block. I need votes, and I need them now."}));
    if (w_.season && w_.season->hoh == hg) parts.push_back(pick(h, "diaryhoh", {"Being HOH is power, but it's also a target on my back.", "Everybody wants to be my friend now. Funny how that works."}));
    if (parts.empty()) parts.push_back(pick(h, "diaryquiet", {"Quiet day. Sometimes quiet is good in this game.", "Nothing major today, which honestly scares me.", "Just trying to keep my head down."}));
    std::string out;
    for (auto& p : parts) { if (!out.empty()) out += " "; out += p; }
    return out;
}

std::string ConversationSystem::nominationSpeech(int hoh, int nominee, bool first) {
    Houseguest& h = w_.hgs[hoh];
    const Relationship& r = h.rel[nominee];
    std::string n = w_.hgs[nominee].first;
    if (r.friendship > 0.3f) return pick(h, "nomfriend", {n + ", this isn't personal. This is strictly a game move.", n + ", I hate doing this to you. I hope you understand."});
    if (r.resentment > 0.4f || r.betrayal > 0.3f) return pick(h, "nomenemy", {n + ", you know why you're sitting there.", n + ", you came after me first."});
    return pick(h, first ? "nom1" : "nom2", {n + ", I just don't feel like I know where I stand with you.", n + ", you're a big threat in this game.", n + ", I had to make a decision for my game."});
}

std::string ConversationSystem::vetoSpeech(int holder, bool use, int saved) {
    Houseguest& h = w_.hgs[holder];
    if (!use) return pick(h, "vetono", {"I have decided not to use the Power of Veto.", "I'm keeping nominations the same. I've decided not to use the veto.", "After a lot of thought, I will not use the Power of Veto."});
    std::string n = saved == holder ? "myself" : w_.hgs[saved].first;
    return pick(h, "vetoyes", {"I have decided to use the Power of Veto on " + n + ".", "I'm using the veto on " + n + "."});
}

std::string ConversationSystem::campaignSpeech(int nominee) {
    Houseguest& h = w_.hgs[nominee];
    auto allies = w_.alliesOf(nominee);
    std::vector<std::string> v = {"I've loved living with all of you. I'm asking for your vote to stay.", "I'm not done playing this game. Please keep me here.",
                                  "I've been loyal, and I've kept my word. Please vote to keep me."};
    if (h.compWins > 0) v.push_back("I'm a competitor, and I'll keep fighting every week if you keep me.");
    if (!allies.empty()) v.push_back("To the people I've made promises to: I meant every word.");
    return pick(h, "campspeech", v) + " Thank you.";
}

std::string ConversationSystem::voteStatement(int voter, int evictee) {
    Houseguest& h = w_.hgs[voter];
    return pick(h, "vote", {"I vote to evict " + w_.hgs[evictee].name + ".", "I vote to evict " + w_.hgs[evictee].first + ".", "Sorry. I vote to evict " + w_.hgs[evictee].first + "."});
}

std::string ConversationSystem::juryQuestion(int juror, int finalist) {
    Houseguest& h = w_.hgs[juror];
    const Relationship& r = h.rel[finalist];
    if (r.betrayal > 0.3f || r.resentment > 0.45f) return pick(h, "jqangry", {"Why did you lie to me, " + w_.hgs[finalist].first + "?", "How do you justify the way you treated me?"});
    return pick(h, "jq", {"What was your biggest move in this game?", "Why do you deserve to win over the person next to you?", "Who did you trust the most, and did they deserve it?"});
}

std::string ConversationSystem::juryAnswer(int finalist, int juror) {
    Houseguest& h = w_.hgs[finalist];
    std::vector<std::string> v = {"I made the moves I had to make to get here, and I own every one of them.", "I built real relationships, and I never forgot who stood by me."};
    if (h.compWins >= 2) v.push_back(strf("I won %d competitions. When I had to fight, I fought.", h.compWins));
    if (h.rel[juror].friendship > 0.3f) v.push_back("It was never personal, " + w_.hgs[juror].first + ". I respect you a lot.");
    return pick(h, "ja", v);
}

std::string ConversationSystem::finalSpeech(int finalist) {
    Houseguest& h = w_.hgs[finalist];
    std::string s = strf("I won %d competitions, survived %d nominations, and I played my own game.", h.compWins, h.nominations);
    return pick(h, "final", {"Jury, thank you for this experience. ", "This game changed me. "}) + s + " I hope you'll vote for me to win.";
}

std::string ConversationSystem::reunionAnswer(int hg, int about) {
    Houseguest& h = w_.hgs[hg];
    const Relationship& r = h.rel[about];
    std::string n = w_.hgs[about].first;
    if (r.betrayal > 0.3f) return "Honestly, " + n + " and I still need to talk. That one stung.";
    if (r.friendship > 0.5f) return n + " is family to me now. Inside the house and out.";
    if (r.rivalry > 0.3f) return "Me and " + n + "? Let's just say we respect each other now. Mostly.";
    return n + " and I didn't get a lot of time together, but I respect their game.";
}

} // namespace zmf
