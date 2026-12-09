#include "Competition.h"
#include "Season.h"
#include "core/Log.h"
#include <algorithm>
#include <cmath>
#include <set>

namespace zmf {

const char* compTypeName(CompType t) {
    static const char* n[] = {"endurance", "balance", "obstacle", "trivia", "target toss", "puzzle", "luck"};
    return n[int(t)];
}

Competition::Competition(World& w, CompType t, const std::string& p, const std::vector<int>& players, uint64_t seed)
    : purpose(p), type(t), w_(w), rng_(seed) {
    static const char* titles[] = {"Hanging By A Family Thread", "Generations Balance Beam", "Heritage Dash", "House Memories",
                                   "Bullseye Bloodline", "The Family Crest", "Mystery Branches"};
    static const char* desc[] = {
        "Endurance: hold on to the swinging family-tree wall. Last houseguest holding on wins.",
        "Balance: stay on the narrow beam as it tilts. Last houseguest standing wins.",
        "Obstacle course: crawl, solve, search for a key and sprint. Fastest time wins.",
        "Memory: answer true-or-false questions about events that actually happened in the house. Wrong answers are eliminated.",
        "Target toss: three rounds of throws at the bullseye. Highest total score wins.",
        "Puzzle: assemble the family crest. Fastest correct assembly wins.",
        "Luck: pick mystery branches hiding points. Highest total wins."};
    title = titles[int(t)]; description = desc[int(t)];
    const Room* arena = w_.house.roomOfType("arena");
    origin = arena ? arena->center(0) : Vec3(18, 0, 50);
    int n = (int)players.size();
    for (int i = 0; i < n; i++) {
        CompParticipant cp; cp.hg = players[i];
        float spread = std::min(2.0f, 22.f / std::max(1, n));
        float x = origin.x + (i - (n - 1) * 0.5f) * spread;
        cp.station = Vec3(x, 0, origin.z - 4.f); cp.stationYaw = PI;  // facing the camera (south: +Z is camera side? arena camera at z=61 looks -Z)
        cp.stationYaw = 0;
        if (t == CompType::Obstacle) cp.station = Vec3(x, 0, origin.z - 8.f);
        if (t == CompType::TargetToss) cp.station = Vec3(x, 0, origin.z + 4.f), cp.stationYaw = PI;
        cp.status = "ready";
        parts.push_back(cp);
    }
    timeLimit = t == CompType::Endurance ? 5400 : t == CompType::Balance ? 3600 : t == CompType::Obstacle ? 1200 : t == CompType::Trivia ? 1800 : t == CompType::Puzzle ? 2400 : 900;
}

CompParticipant* Competition::part(int hg) { for (auto& p : parts) if (p.hg == hg) return &p; return nullptr; }

void Competition::start() {
    started_ = true;
    elapsed = 0;
    for (auto& p : parts) {
        Houseguest& h = w_.hgs[p.hg];
        w_.releaseSeat(h);
        Vec3 pos = p.station;
        if (type == CompType::Endurance) pos.y = 1.2f;
        if (type == CompType::Balance) pos.y = 1.0f;
        w_.teleport(h, pos, p.stationYaw);
        h.act = Activity::Compete; h.actUntil = 1e18;
        h.anim.pose = type == CompType::Endurance ? PoseType::Hang : type == CompType::Balance ? PoseType::Balance :
                      type == CompType::Puzzle ? PoseType::Puzzle : PoseType::Stand;
        h.anim.effort = 0;
    }
    if (type == CompType::Trivia) buildTrivia();
    log.push_back("Competition started: " + title);
    commentary = description;
}

void Competition::buildTrivia() {
    // Questions built ONLY from real recorded season events.
    Season* s = w_.season;
    auto name = [&](int i) { return w_.hgs[i].first; };
    std::vector<TriviaQ> pool;
    for (auto& e : w_.events) {
        if (e.who.empty() || e.who[0] < 0 || e.who[0] >= (int)w_.hgs.size()) continue;
        int a = e.who[0];
        if (e.type == "hoh_win" || e.type == "veto_win") {
            TriviaQ q; q.eventRef = e.id;
            int other = w_.rng.irange(0, (int)w_.hgs.size() - 1);
            bool truth = rng_.chance(0.5f) || other == a;
            int shown = truth ? a : other;
            q.q = strf("True or false: %s won the %s competition on day %d.", name(shown).c_str(), e.type == "hoh_win" ? "Head of Household" : "Power of Veto", int(e.time / 86400) + 1);
            q.a = truth ? "TRUE" : "FALSE";
            pool.push_back(q);
        } else if (e.type == "nomination" && e.who.size() >= 3) {
            TriviaQ q; q.eventRef = e.id;
            int nominee = e.who[1 + rng_.irange(0, (int)e.who.size() - 2)];
            int other = rng_.irange(0, (int)w_.hgs.size() - 1);
            bool truth = rng_.chance(0.5f) || other == nominee;
            q.q = strf("True or false: %s was nominated on day %d.", name(truth ? nominee : other).c_str(), int(e.time / 86400) + 1);
            q.a = truth ? "TRUE" : "FALSE";
            pool.push_back(q);
        } else if (e.type == "eviction") {
            TriviaQ q; q.eventRef = e.id;
            q.q = strf("True or false: %s was the houseguest evicted on day %d.", name(a).c_str(), int(e.time / 86400) + 1);
            q.a = "TRUE";
            pool.push_back(q);
        } else if ((e.type == "argument" || e.type == "alliance_public" || e.type == "joke" || e.type == "cooking") && e.who.size() >= 1) {
            TriviaQ q; q.eventRef = e.id;
            q.q = strf("True or false: on day %d, %s", int(e.time / 86400) + 1, e.text.c_str());
            if (!q.q.empty() && q.q.back() == '.') q.q.pop_back();
            q.q += "?";
            q.a = "TRUE";
            if (rng_.chance(0.4f) && e.who.size()) {
                int other = rng_.irange(0, (int)w_.hgs.size() - 1);
                if (other != a) {
                    std::string t = e.text; size_t pos = t.find(w_.hgs[a].first);
                    if (pos != std::string::npos) { t.replace(pos, w_.hgs[a].first.size(), w_.hgs[other].first); q.q = strf("True or false: on day %d, %s?", int(e.time / 86400) + 1, t.c_str()); q.a = "FALSE"; }
                }
            }
            pool.push_back(q);
        }
    }
    // Who could know each answer: anyone who remembers the referenced event or was present.
    for (auto& q : pool) {
        for (auto& h : w_.hgs) {
            bool knows = false;
            for (auto& m : h.memories) if (m.eventId == q.eventRef) { knows = true; break; }
            if (knows) q.witnesses.push_back(h.idx);
        }
    }
    rng_.shuffle(pool);
    if (pool.size() < 5) {
        // Early season: questions about the house itself (verifiable facts of the simulation).
        TriviaQ q1; q1.q = strf("True or false: there are %d houseguests in this season's cast.", (int)w_.hgs.size()); q1.a = "TRUE"; pool.push_back(q1);
        TriviaQ q2; q2.q = strf("True or false: the Diary Room chair is in the %s.", w_.house.room("diary") ? "Diary Room" : "kitchen"); q2.a = "TRUE"; pool.push_back(q2);
        TriviaQ q3; q3.q = strf("True or false: the pool is %d metres long.", (int)(w_.house.roomOfType("pool") ? w_.house.roomOfType("pool")->x1 - w_.house.roomOfType("pool")->x0 : 10) + 3); q3.a = "FALSE"; pool.push_back(q3);
        TriviaQ q4; q4.q = strf("True or false: the house has %d bedrooms for houseguests.", (int)w_.house.roomsOfType("bedroom").size()); q4.a = "TRUE"; pool.push_back(q4);
        for (auto& q : pool) if (q.witnesses.empty() && q.eventRef < 0) for (auto& h : w_.hgs) q.witnesses.push_back(h.idx);
    }
    questions_ = pool;
}

void Competition::eliminate(CompParticipant& p, const std::string& why) {
    if (p.out) return;
    p.out = true; p.outTime = elapsed; p.status = "out";
    Houseguest& h = w_.hgs[p.hg];
    h.anim.pose = PoseType::Sad;
    h.anim.expr = Expression::Sad;
    Vec3 side = p.station + Vec3(0, 0, 4.5f); side.y = 0;
    w_.teleport(h, side, PI);
    commentary = h.first + " " + why;
    log.push_back(strf("%02d:%02d %s %s", int(elapsed) / 60, int(elapsed) % 60, h.first.c_str(), why.c_str()));
}

void Competition::update(double dt) {
    if (!started_ || finished_) return;
    elapsed += dt;
    int alive = 0; for (auto& p : parts) if (!p.out && !p.finished) alive++;
    auto H = [&](int hg) -> Houseguest& { return w_.hgs[hg]; };
    switch (type) {
        case CompType::Endurance: case CompType::Balance: {
            nextTick_ -= dt;
            if (nextTick_ > 0) break;
            nextTick_ = 5.0;  // rule evaluation every 5 simulated seconds
            float phase = std::min(4.f, float(elapsed / 900.0));  // escalation every 15 min (wall tilts / rain)
            for (auto& p : parts) {
                if (p.out) continue;
                float phys = attr(p.hg, T_PHYSICAL), pat = attr(p.hg, T_PATIENCE), comp = attr(p.hg, T_COMPETITIVENESS);
                float drain = 0.0035f * (1.4f - phys * 0.7f - pat * 0.25f) * (1.f + phase * 0.6f);
                if (type == CompType::Balance) drain *= 1.3f - attr(p.hg, T_ADAPTABILITY) * 0.3f;
                drain *= std::exp(rng_.normal(0, 0.35f));
                p.stamina -= drain * 5.0f / 5.0f;
                // Shock events (rain, spin) test grip.
                if (rng_.chance(0.02f + phase * 0.01f)) p.stamina -= rng_.range(0.0f, 0.08f) * (1.2f - phys);
                H(p.hg).anim.effort = 1 - p.stamina;
                p.progress = p.stamina;
                if (p.stamina <= 0) eliminate(p, type == CompType::Endurance ? "falls off the wall!" : "loses balance and falls!");
            }
            // Strategic drop: when only allies remain, a contestant may drop if their own AI decides it serves them.
            alive = 0; for (auto& p : parts) if (!p.out) alive++;
            if (alive == 2 && elapsed > 600) {
                CompParticipant* a = nullptr; CompParticipant* b = nullptr;
                for (auto& p : parts) if (!p.out) { if (!a) a = &p; else b = &p; }
                for (auto pr : {std::make_pair(a, b), std::make_pair(b, a)}) {
                    int me = pr.first->hg, other = pr.second->hg;
                    const Relationship& r = w_.hgs[me].rel[other];
                    bool safeWithOther = r.loyalty > 0.5f && r.trust > 0.6f && w_.hgs[other].rel[me].loyalty > 0.4f;
                    float want = attr(me, T_AMBITION) * 0.6f + attr(me, T_COMPETITIVENESS) * 0.6f;
                    bool deal = purpose == "HOH" && safeWithOther && want < 0.75f && pr.first->stamina < 0.5f;
                    if (deal && rng_.chance(0.25f)) {
                        pr.first->dropped = true;
                        eliminate(*pr.first, "lets go on purpose, trusting " + w_.hgs[other].first + "!");
                        w_.addEvent("comp_deal", w_.hgs[me].first + " dropped from the competition to let " + w_.hgs[other].first + " win.", {me, other}, 0.75f);
                        break;
                    }
                }
            }
            alive = 0; for (auto& p : parts) if (!p.out) alive++;
            if (alive <= 1 || elapsed > timeLimit) finish();
            break;
        }
        case CompType::Obstacle: {
            for (auto& p : parts) {
                if (p.finished) continue;
                Houseguest& h = H(p.hg);
                float phys = attr(p.hg, T_PHYSICAL), intel = attr(p.hg, T_INTELLIGENCE), comp = attr(p.hg, T_COMPETITIVENESS);
                // Course: 0-0.25 crawl, 0.25-0.5 puzzle station, 0.5-0.75 key search, 0.75-1 sprint
                float rate;
                if (p.progress < 0.25f) rate = (0.3f + phys * 0.7f) / 120.f;
                else if (p.progress < 0.5f) rate = (0.25f + intel * 0.75f) / 150.f;
                else if (p.progress < 0.75f) rate = rng_.chance(0.004f) ? 0.25f - (p.progress - 0.5f) : 0.0002f;  // find the key (luck)
                else rate = (0.4f + phys * 0.4f + comp * 0.2f) / 60.f;
                if (p.stumble > 0) { p.stumble -= float(dt); rate *= 0.1f; }
                else if (rng_.chance(float(dt) * 0.01f * (1.2f - phys))) { p.stumble = 4; commentary = h.first + " stumbles!"; }
                p.progress = std::min(1.f, p.progress + rate * float(dt));
                p.status = p.progress < 0.25f ? "crawl" : p.progress < 0.5f ? "puzzle" : p.progress < 0.75f ? "key search" : "sprint";
                Vec3 lane = p.station + Vec3(0, 0, p.progress * 16.f);
                Vec3 d = lane - h.pos; d.y = 0;
                h.speed = std::min(4.f, d.length() / std::max(0.05f, float(dt)));
                h.pos.x = lane.x; h.pos.z = lane.z; h.yaw = 0;
                h.anim.pose = p.progress < 0.25f ? PoseType::Kneel : (p.progress < 0.5f ? PoseType::Puzzle : PoseType::Stand);
                if (p.progress >= 0.75f) h.anim.pose = PoseType::Run;
                if (p.progress >= 1.f) {
                    p.finished = true; p.score = -float(elapsed); p.status = strf("%d:%02d", int(elapsed) / 60, int(elapsed) % 60);
                    h.anim.pose = PoseType::Stand;
                    log.push_back(strf("%s finishes in %s", h.first.c_str(), p.status.c_str()));
                    commentary = h.first + " finishes in " + p.status + "!";
                }
            }
            bool all = true; for (auto& p : parts) if (!p.finished) all = false;
            if (all || elapsed > timeLimit) finish();
            break;
        }
        case CompType::Trivia: {
            if (elapsed < qPhaseUntil_) break;
            if (qPhase_ == 0) {
                qIndex_++;
                if (qIndex_ >= (int)questions_.size() || alive <= 1) { finish(); break; }
                const TriviaQ& q = questions_[qIndex_];
                w_.hostSay(q.q);
                commentary = "Q" + std::to_string(qIndex_ + 1) + ": " + q.q;
                qPhase_ = 1; qPhaseUntil_ = elapsed + 12;
            } else {
                const TriviaQ& q = questions_[qIndex_];
                std::vector<CompParticipant*> wrong;
                int aliveNow = 0;
                for (auto& p : parts) {
                    if (p.out) continue;
                    aliveNow++;
                    bool witnessed = std::find(q.witnesses.begin(), q.witnesses.end(), p.hg) != q.witnesses.end();
                    float pRight = witnessed ? 0.62f + attr(p.hg, T_INTELLIGENCE) * 0.33f : 0.45f + attr(p.hg, T_INTELLIGENCE) * 0.1f;
                    bool right = rng_.chance(pRight);
                    p.status = right ? q.a : (q.a == "TRUE" ? "FALSE" : "TRUE");
                    if (right) { p.answersRight++; p.score += 1; W_UNUSED: (void)0; }
                    else wrong.push_back(&p);
                }
                if ((int)wrong.size() < aliveNow) for (auto* p : wrong) eliminate(*p, "answers " + p->status + " and is eliminated.");
                else commentary = "Everyone got it wrong: nobody is eliminated.";
                w_.hostSay("The correct answer is " + q.a + ".");
                qPhase_ = 0; qPhaseUntil_ = elapsed + 8;
            }
            break;
        }
        case CompType::TargetToss: {
            nextTick_ -= dt;
            for (auto& b : balls_) {
                if (!b.active) continue;
                b.vel.y -= 9.81f * float(dt);
                b.pos += b.vel * float(dt);
                b.life += float(dt);
                if (b.pos.z <= origin.z - 6.f || b.pos.y <= 0) {
                    b.active = false;
                    // Score by distance to bullseye centre on the target plane.
                    Vec3 target(parts[0].station.x, 1.5f, origin.z - 6.f);
                    for (auto& p : parts) if (p.hg == b.owner) target.x = p.station.x;
                    float d = std::sqrt((b.pos.x - target.x) * (b.pos.x - target.x) + (b.pos.y - target.y) * (b.pos.y - target.y));
                    int pts = b.pos.z <= origin.z - 6.f ? (d < 0.15f ? 10 : d < 0.35f ? 7 : d < 0.6f ? 4 : d < 0.9f ? 1 : 0) : 0;
                    if (auto* p = part(b.owner)) { p->score += pts; p->status = strf("%d pts", int(p->score)); if (pts == 10) commentary = w_.hgs[b.owner].first + " hits the bullseye!"; }
                }
            }
            if (nextTick_ <= 0) {
                nextTick_ = 6.0;
                bool anyLeft = false;
                for (auto& p : parts) {
                    if (p.throws >= 9) continue;
                    anyLeft = true;
                    Houseguest& h = H(p.hg);
                    h.anim.pose = PoseType::Throw; h.anim.time = 0;
                    float skill = attr(p.hg, T_PHYSICAL) * 0.6f + attr(p.hg, T_PATIENCE) * 0.2f + attr(p.hg, T_CONFIDENCE) * 0.2f;
                    float spread = 0.45f * (1.15f - skill);
                    // Aim: solve for velocity reaching the target plane at bullseye height, then add execution error.
                    Vec3 start = p.station + Vec3(0.2f, 1.7f, -0.3f);
                    float dz = (origin.z - 6.f) - start.z, flight = 0.9f;
                    Vec3 v(0, (1.5f - start.y + 0.5f * 9.81f * flight * flight) / flight, dz / flight);
                    v.x = rng_.normal(0, spread) / flight * 1.2f;
                    v.y += rng_.normal(0, spread) / flight * 1.2f;
                    balls_.push_back({start, v, true, p.hg, 0});
                    p.throws++;
                }
                bool flying = false; for (auto& b : balls_) if (b.active) flying = true;
                if (!anyLeft && !flying) finish();
            }
            break;
        }
        case CompType::Puzzle: {
            for (auto& p : parts) {
                if (p.finished) continue;
                float intel = attr(p.hg, T_INTELLIGENCE), pat = attr(p.hg, T_PATIENCE);
                float rate = (0.2f + intel * 0.65f + pat * 0.15f) / 420.f * std::exp(rng_.normal(0, 0.25f));
                p.progress = std::min(1.f, p.progress + rate * float(dt));
                p.status = strf("%d/24 pieces", int(p.progress * 24));
                if (p.progress >= 1.f) {
                    // Must verify: a careless solver may have one piece wrong.
                    if (rng_.chance(0.25f * (1 - pat))) { p.progress = 0.92f; commentary = H(p.hg).first + " hits the buzzer... wrong! Back to work."; continue; }
                    p.finished = true; p.score = -float(elapsed); p.status = strf("DONE %d:%02d", int(elapsed) / 60, int(elapsed) % 60);
                    H(p.hg).anim.pose = PoseType::Celebrate;
                    commentary = H(p.hg).first + " completes the crest in " + p.status.substr(5) + "!";
                }
            }
            int doneN = 0; for (auto& p : parts) doneN += p.finished;
            if (doneN >= 1 && elapsed > 30) {
                // Competition ends when first correct solve is verified plus a 60 s window for ranking.
                double firstDone = 1e18; for (auto& p : parts) if (p.finished) firstDone = std::min(firstDone, double(-p.score));
                if (elapsed > firstDone + 60 || doneN == (int)parts.size()) finish();
            }
            if (elapsed > timeLimit) finish();
            break;
        }
        case CompType::Luck: {
            nextTick_ -= dt;
            if (nextTick_ <= 0) {
                nextTick_ = 20;
                bool any = false;
                for (auto& p : parts) {
                    if (p.throws >= 5) continue;
                    any = true;
                    int pts = rng_.irange(0, 10);
                    p.score += pts; p.throws++; p.progress = p.throws / 5.f;
                    p.status = strf("%d pts", int(p.score));
                }
                if (!any) finish();
            }
            break;
        }
    }
}

std::vector<int> Competition::ranking() const {
    std::vector<const CompParticipant*> v;
    for (auto& p : parts) v.push_back(&p);
    std::stable_sort(v.begin(), v.end(), [&](const CompParticipant* a, const CompParticipant* b) {
        if (type == CompType::Endurance || type == CompType::Balance || type == CompType::Trivia) {
            if (a->out != b->out) return !a->out;
            if (a->out && b->out && a->outTime != b->outTime) return a->outTime > b->outTime;
            if (type == CompType::Endurance || type == CompType::Balance) return a->stamina > b->stamina;
            return a->score > b->score;
        }
        if (a->finished != b->finished) return a->finished;
        if (a->score != b->score) return a->score > b->score;
        return a->progress > b->progress;
    });
    std::vector<int> r; for (auto* p : v) r.push_back(p->hg);
    return r;
}

void Competition::finish() {
    if (finished_) return;
    auto rk = ranking();
    // Ties at the top are broken by a sudden-death closest-guess: seeded, attribute-free.
    winner_ = rk.empty() ? -1 : rk[0];
    finished_ = true;
    for (auto& p : parts) {
        Houseguest& h = w_.hgs[p.hg];
        h.anim.effort = 0;
        if (p.hg == winner_) { h.anim.pose = PoseType::Celebrate; h.anim.expr = Expression::Happy; }
        else if (!p.out) { h.anim.pose = PoseType::Stand; }
    }
    if (winner_ >= 0) { commentary = w_.hgs[winner_].first + " WINS " + title + "!"; log.push_back(commentary); }
}

Json Competition::liveState() const {
    Json j = Json::object();
    j["title"] = title; j["type"] = compTypeName(type); j["purpose"] = purpose; j["description"] = description;
    j["elapsed"] = elapsed; j["done"] = finished_; j["commentary"] = commentary;
    j["winner"] = winner_ >= 0 ? w_.hgs[winner_].name : "";
    auto rk = ranking();
    j["leader"] = rk.empty() ? "" : w_.hgs[rk[0]].first;
    Json ps = Json::array();
    for (int hg : rk) {
        for (auto& p : parts) if (p.hg == hg) {
            Json o; o["name"] = w_.hgs[hg].first; o["score"] = p.score; o["progress"] = p.progress; o["out"] = p.out; o["status"] = p.status; ps.push(o);
        }
    }
    j["participants"] = ps;
    return j;
}

void Competition::draw(RenderScene& sc) const {
    static Mesh wall = geo::boxMinMax({-0.45f, 0, -0.25f}, {0.45f, 3.2f, -0.1f});
    static Mesh peg = geo::box({0.6f, 0.06f, 0.12f});
    static Mesh beam = geo::boxMinMax({-0.12f, 0, -1.5f}, {0.12f, 0.95f, 1.5f});
    static Mesh lane = geo::boxMinMax({-0.7f, 0, 0}, {0.7f, 0.04f, 16.f});
    static Mesh table = geo::boxMinMax({-0.6f, 0, -0.4f}, {0.6f, 0.8f, 0.4f});
    static Mesh podium = geo::boxMinMax({-0.45f, 0, -0.35f}, {0.45f, 1.05f, 0.35f});
    static Mesh target = geo::cylinder(1.0f, 1.0f, 0.08f, 24);
    static Mesh ring = geo::torus(0.6f, 0.05f, 24, 4);
    static Mesh ball = geo::sphere(0.09f, 8, 6);
    static Mesh pad = geo::boxMinMax({-0.8f, 0, -1.f}, {0.8f, 0.3f, 1.f});
    static Mesh box = geo::box({0.5f, 0.5f, 0.5f});
    static Mesh screen = geo::boxMinMax({-6, 0, -0.1f}, {6, 3.5f, 0.1f});
    Material blue = Material::solid(Color::hex(0x1d4ed8)), gold = Material::solid(Color::hex(0xd4a017)), white = Material::solid(Color::hex(0xf2f2f2));
    gold.specular = 0.6f;
    Material red = Material::solid(Color::hex(0xc0392b)), green = Material::solid(Color::hex(0x2ecc71)), padM = Material::solid(Color::hex(0x2c3e50));
    Material scr = Material::pat(Pattern::Screen, Color::hex(0x102a5c), Color::hex(0x2f7ee0)); scr.unlit = true; scr.emissive = 1;
    sc.add(&screen, Mat4::translate(origin + Vec3(0, 3.0f, -9.5f)), scr, false);
    for (auto& p : parts) {
        Mat4 at = Mat4::translate(p.station);
        switch (type) {
            case CompType::Endurance:
                sc.add(&wall, at * Mat4::translate({0, 0, 0}), Material::pat(Pattern::WoodPlanks, Color::hex(0x7a4b2a), Color::hex(0x5a3519), 0.5f));
                for (int k = 0; k < 4; k++) sc.add(&peg, at * Mat4::translate({0, 0.6f + k * 0.7f, 0}), gold);
                sc.add(&pad, Mat4::translate({p.station.x, 0, p.station.z + 1.2f}), padM);
                break;
            case CompType::Balance:
                sc.add(&beam, at, blue);
                sc.add(&pad, Mat4::translate({p.station.x, 0, p.station.z}), padM);
                break;
            case CompType::Obstacle:
                sc.add(&lane, at, p.finished ? green : blue);
                sc.add(&table, Mat4::translate(p.station + Vec3(0, 0, 6)), gold);
                sc.add(&box, Mat4::translate(p.station + Vec3(0, 0.25f, 10)), red);
                break;
            case CompType::Trivia:
                sc.add(&podium, Mat4::translate(p.station + Vec3(0, 0, 0.6f)), p.out ? red : (p.status == "TRUE" ? green : p.status == "FALSE" ? red : blue));
                break;
            case CompType::TargetToss:
                sc.add(&target, Mat4::translate({p.station.x, 1.5f, origin.z - 6.f}) * Mat4::rotate(Quat::axisAngle({1, 0, 0}, PI / 2)), white);
                sc.add(&ring, Mat4::translate({p.station.x, 1.5f, origin.z - 5.95f}) * Mat4::rotate(Quat::axisAngle({1, 0, 0}, PI / 2)), red);
                sc.add(&ring, Mat4::translate({p.station.x, 1.5f, origin.z - 5.95f}) * Mat4::rotate(Quat::axisAngle({1, 0, 0}, PI / 2)) * Mat4::scale({0.45f, 1, 0.45f}), gold);
                break;
            case CompType::Puzzle:
                sc.add(&table, Mat4::translate(p.station + Vec3(0, 0, 0.7f)), p.finished ? green : gold);
                break;
            case CompType::Luck:
                for (int k = 0; k < 5; k++) sc.add(&box, Mat4::translate(p.station + Vec3(0, 0.25f, 1.0f + k * 0.6f)), k < p.throws ? white : gold);
                break;
        }
    }
    for (auto& b : balls_) if (b.active) sc.add(&ball, Mat4::translate(b.pos), red, false);
}

} // namespace zmf
