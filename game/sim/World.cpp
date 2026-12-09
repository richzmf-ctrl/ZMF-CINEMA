#include "World.h"
#include "Season.h"
#include "Conversation.h"
#include "core/Log.h"
#include <algorithm>
#include <cmath>

namespace zmf {

std::string firstName(const std::string& full) { auto p = full.find(' '); return p == std::string::npos ? full : full.substr(0, p); }

const char* factTypeName(FactType t) {
    switch (t) {
        case FactType::AllianceExists: return "alliance"; case FactType::WantsOut: return "wants_out"; case FactType::VotingFor: return "voting_for";
        case FactType::Promise: return "promise"; case FactType::Betrayal: return "betrayal"; case FactType::HasPower: return "has_power"; default: return "said_about";
    }
}
const char* activityName(Activity a) {
    static const char* n[] = {"idle", "wandering", "sleeping", "eating", "cooking", "showering", "exercising", "swimming", "in the hot tub", "lounging",
                              "talking", "in the diary room", "playing chess", "at a ceremony", "competing", "spectating", "leaving", "in the jury house", "in the secret room", "reading"};
    return n[int(a)];
}

Json Relationship::toJson() const {
    Json j = Json::object();
    j["friendship"] = friendship; j["familiarity"] = familiarity; j["trust"] = trust; j["loyalty"] = loyalty; j["respect"] = respect;
    j["attraction"] = attraction; j["jealousy"] = jealousy; j["suspicion"] = suspicion; j["rivalry"] = rivalry; j["resentment"] = resentment;
    j["betrayal"] = betrayal; j["dependency"] = dependency; j["compRespect"] = compRespect; j["conversations"] = conversations; j["lastTalk"] = lastTalk;
    return j;
}
Relationship Relationship::fromJson(const Json& j) {
    Relationship r;
    r.friendship = j.get("friendship").f(); r.familiarity = j.get("familiarity").f(); r.trust = j.get("trust").f(0.3f); r.loyalty = j.get("loyalty").f();
    r.respect = j.get("respect").f(0.3f); r.attraction = j.get("attraction").f(); r.jealousy = j.get("jealousy").f(); r.suspicion = j.get("suspicion").f();
    r.rivalry = j.get("rivalry").f(); r.resentment = j.get("resentment").f(); r.betrayal = j.get("betrayal").f(); r.dependency = j.get("dependency").f();
    r.compRespect = j.get("compRespect").f(); r.conversations = j.get("conversations").i(); r.lastTalk = j.get("lastTalk").num(-1e9);
    return r;
}

Json GameEvent::toJson(const std::vector<std::string>& names, bool spoilerFree) const {
    Json j = Json::object();
    j["id"] = id; j["time"] = time; j["type"] = type; j["text"] = text; j["room"] = room; j["camera"] = camera; j["importance"] = importance;
    Json w = Json::array(); for (int i : who) w.push(i >= 0 && i < (int)names.size() ? names[i] : std::string("JARVIS")); j["who"] = w;
    if (!spoilerFree && !spoiler.empty()) j["detail"] = spoiler;
    return j;
}

void Houseguest::remember(const Memory& m) {
    memories.push_back(m);
    if (memories.size() > 400) {
        // Forget the least important old memories first.
        auto it = std::min_element(memories.begin(), memories.end() - 50, [](const Memory& a, const Memory& b) { return a.importance < b.importance; });
        memories.erase(it);
    }
}
bool Houseguest::learn(const Fact& f) {
    for (auto& k : knowledge) if (k.same(f)) { k.time = std::max(k.time, f.time); k.confidence = std::max(k.confidence, f.confidence); return false; }
    knowledge.push_back(f);
    if (knowledge.size() > 300) knowledge.erase(knowledge.begin());
    return true;
}
Json Houseguest::toJson(bool priv) const {
    Json j = Json::object();
    j["idx"] = idx; j["id"] = contestantId; j["name"] = name; j["sex"] = sex; j["occupation"] = occupation; j["hometown"] = hometown;
    j["label"] = sourceLabel; j["active"] = active; j["evicted"] = evicted; j["juror"] = juror; j["placement"] = placement;
    j["activity"] = activityName(act); j["room"] = currentRoom; j["archetype"] = pers.archetype;
    j["stats"] = Json::object();
    j["stats"]["compWins"] = compWins; j["stats"]["hohWins"] = hohWins; j["stats"]["vetoWins"] = vetoWins; j["stats"]["nominations"] = nominations;
    j["stats"]["votesAgainst"] = votesAgainst; j["stats"]["diary"] = diarySessions; j["stats"]["lines"] = linesSpoken;
    j["mood"] = Json::object(); j["mood"]["happiness"] = happiness; j["mood"]["anger"] = anger; j["mood"]["stress"] = stress;
    if (priv) {
        j["personality"] = pers.toJson();
        j["targetOut"] = targetOut; j["voteIntent"] = voteIntent;
        Json mem = Json::array();
        int n = 0;
        for (auto it = memories.rbegin(); it != memories.rend() && n < 12; ++it, n++) { Json m; m["time"] = it->time; m["text"] = it->text; m["importance"] = it->importance; mem.push(m); }
        j["recentMemories"] = mem;
        j["knowledgeCount"] = (int)knowledge.size();
    }
    return j;
}

// ---------------------------------------------------------------- World
World::World() : rng(1) {}
World::~World() = default;

bool World::init(const HouseDef& h, const Theme& th, const std::vector<Contestant>& cast, const WorldConfig& c, std::string& err) {
    house = h; theme = th; cfg = c;
    rng.reseed(cfg.seed);
    nav.build(house);
    HouseBuilder::build(house, theme, geometry);
    auto val = validateHouse(house, nav);
    if (!val.ok) { err = "house validation failed: " + val.errors.front(); return false; }
    for (auto& w : val.warnings) ZLOG_W("House: %s", w.c_str());
    seatBase.clear(); int total = 0;
    for (auto& f : house.furniture) { seatBase.push_back(total); total += (int)f.seats.size(); }
    seatTaken.assign(total, false);
    doorOpen.assign(geometry.doors.size(), 0.f);
    tts = std::make_unique<FormantSynth>();
    convos = std::make_unique<ConversationSystem>(*this);
    hgs.clear();
    const Room* foyer = house.roomOfType("foyer");
    for (size_t i = 0; i < cast.size(); i++) {
        Houseguest g;
        const Contestant& ct = cast[i];
        g.idx = (int)i; g.contestantId = ct.id; g.name = ct.name; g.first = firstName(ct.name); g.sex = ct.sex;
        g.occupation = ct.occupation; g.hometown = ct.hometown; g.sourceLabel = ct.sourceLabel;
        g.pers = ct.personality; g.voice = ct.voice;
        g.avatar.setAppearance(ct.appearance);
        g.anim.seed = (uint32_t)hashString(ct.id) | 1;
        g.rel.assign(cast.size(), Relationship());
        // Returning players remember previous seasons (All-Stars continuity).
        for (size_t k = 0; k < cast.size(); k++) {
            auto it = ct.career.pastFriendship.find(cast[k].id);
            if (it != ct.career.pastFriendship.end()) { g.rel[k].friendship = it->second * 0.7f; g.rel[k].familiarity = 0.6f; }
            auto bt = ct.career.betrayedBy.find(cast[k].id);
            if (bt != ct.career.betrayedBy.end()) { g.rel[k].resentment = std::min(1.f, 0.3f * bt->second); g.rel[k].trust = 0.1f; }
        }
        g.pos = foyer ? Vec3(14.f + (i % 4) * 0.7f, 0, -2.5f - (i / 4) * 0.8f) : Vec3(18, 0, 8);
        g.yaw = 0;
        g.active = true;
        g.nextDecision = rng.range(0, 20);
        hgs.push_back(std::move(g));
    }
    // Pre-season relationships: family-tree relatives start with some familiarity (fictional framing).
    bones_.resize(hgs.size());
    mixer.setChannels([&] { std::vector<std::pair<int, std::string>> v; for (auto& g : hgs) v.push_back({g.idx, g.name}); return v; }());
    ZLOG_I("World ready: %zu houseguests, nav %dx%d, %zu render triangles", hgs.size(), nav.width(), nav.depth(), geometry.triangleCount());
    return true;
}

std::string World::clockString() const {
    int d = day(); float h = hour();
    int hh = int(h), mm = int((h - hh) * 60), ss = int(std::fmod(time, 60.0));
    char b[64]; snprintf(b, sizeof b, "Day %d  %02d:%02d:%02d", d, hh, mm, ss);
    return b;
}

int World::addEvent(const std::string& type, const std::string& text, std::vector<int> who, float importance, const std::string& spoiler, int camera) {
    GameEvent e;
    e.id = nextEventId++; e.time = time; e.type = type; e.text = text; e.who = std::move(who); e.importance = importance; e.spoiler = spoiler;
    if (!e.who.empty() && e.who[0] >= 0 && e.who[0] < (int)hgs.size()) e.room = hgs[e.who[0]].currentRoom;
    e.camera = camera ? camera : cameraForRoom(e.room);
    events.push_back(e);
    if (importance >= 0.5f) hints.push_back({time, e.camera, e.room, importance, e.who, text});
    if (hints.size() > 200) hints.erase(hints.begin(), hints.begin() + 100);
    ZLOG_D("[%s] %s", clockString().c_str(), text.c_str());
    return e.id;
}

std::string World::roomOf(const Vec3& p) const { const Room* r = house.roomAt(p); return r ? r->id : ""; }
std::string World::roomType(const std::string& room) const { const Room* r = house.room(room); return r ? r->type : ""; }

int World::cameraForRoom(const std::string& room) const {
    for (auto& c : house.cameras) if (c.room == room) return c.number;
    const Room* r = house.room(room);
    if (r) {
        if (r->type == "pool" || r->type == "yard") return 11;
        if (r->type == "stairs" || r->type == "foyer") return 1;
        if (r->type == "landing" || r->type == "hohlounge") return 10;
    }
    return 1;
}

bool World::speakerInfo(int speaker, SpeakerInfo& out) const {
    if (speaker == hostSpeakerId()) { out.micPos = {18, 2.5f, 8}; out.room = "*host*"; return true; }
    if (speaker < 0 || speaker >= (int)hgs.size()) return false;
    const Houseguest& h = hgs[speaker];
    out.micPos = speaker < (int)bones_.size() ? h.avatar.micWorldPos(bones_[speaker]) : h.pos + Vec3(0, 1.4f, 0);
    if (out.micPos.lengthSq() < 1e-6f) out.micPos = h.pos + Vec3(0, 1.4f, 0);
    out.room = h.currentRoom;
    out.active = h.active;
    return true;
}

std::vector<int> World::activeIds() const { std::vector<int> v; for (auto& h : hgs) if (h.active) v.push_back(h.idx); return v; }
int World::activeCount() const { int n = 0; for (auto& h : hgs) n += h.active; return n; }
Houseguest* World::byContestant(const std::string& id) { for (auto& h : hgs) if (h.contestantId == id) return &h; return nullptr; }

const Seat* World::seat(int f, int s) const {
    if (f < 0 || f >= (int)house.furniture.size() || s < 0 || s >= (int)house.furniture[f].seats.size()) return nullptr;
    return &house.furniture[f].seats[s];
}

bool World::claimSeat(Houseguest& h, int f, int s) {
    int k = seatBase[f] + s;
    if (seatTaken[k]) return false;
    releaseSeat(h);
    seatTaken[k] = true; h.seatFurniture = f; h.seatIndex = s;
    return true;
}
void World::releaseSeat(Houseguest& h) {
    if (h.seatFurniture >= 0) seatTaken[seatBase[h.seatFurniture] + h.seatIndex] = false;
    h.seatFurniture = h.seatIndex = -1; h.seated = false;
}

void World::teleport(Houseguest& h, const Vec3& p, float yaw) {
    h.pos = p; h.yaw = yaw; h.path.clear(); h.pathIdx = 0; h.speed = 0; h.seated = false;
    h.currentRoom = roomOf(p);
}

bool World::goTo(Houseguest& h, const Vec3& target, float speed) {
    h.seated = false;
    auto p = nav.findPath(h.pos, target);
    if (p.empty()) { h.path.clear(); return false; }
    // Final waypoint is the exact target (e.g. seat approach point) when walkable nearby.
    h.path = p; h.pathIdx = 0; h.maxSpeed = speed; h.hasStandYaw = false;
    return true;
}

bool World::goToRoom(Houseguest& h, const std::string& roomType) {
    auto rooms = house.roomsOfType(roomType);
    if (rooms.empty()) return false;
    const Room* r = rooms[rng.next() % rooms.size()];
    for (int tries = 0; tries < 12; tries++) {
        Vec3 p(rng.range(r->x0 + 0.8f, r->x1 - 0.8f), house.levelY(r->level), rng.range(r->z0 + 0.8f, r->z1 - 0.8f));
        if (nav.walkableAt(r->level, p.x, p.z)) return goTo(h, p);
    }
    return goTo(h, r->center(house.levelY(r->level)));
}

bool World::goToSeat(Houseguest& h, const std::string& key, bool byTag, const std::string& roomId) {
    std::vector<std::pair<float, std::pair<int, int>>> options;
    for (int f = 0; f < (int)house.furniture.size(); f++) {
        const Furniture& fu = house.furniture[f];
        if (byTag ? fu.tag != key : fu.type != key) continue;
        if (!roomId.empty() && fu.room != roomId) continue;
        const Room* rm = house.room(fu.room);
        if (!rm || rm->type == "jury" || rm->type == "secret" || rm->production) continue;
        if (rm->type == "hoh" || rm->type == "hohlounge" || rm->type == "hohbath") {
            bool isHoh = season && season->hoh == h.idx;
            if (!isHoh && !(season && season->hoh >= 0 && rel(season->hoh, h.idx).friendship > 0.3f && (key == "hoh_couch"))) continue;
        }
        for (int s = 0; s < (int)fu.seats.size(); s++) {
            if (seatTaken[seatBase[f] + s]) continue;
            float d = distXZ(fu.seats[s].pos, h.pos) + std::fabs(fu.seats[s].pos.y - h.pos.y) * 4 + rng.range(0, 3);
            options.push_back({d, {f, s}});
        }
    }
    if (options.empty()) return false;
    std::sort(options.begin(), options.end());
    auto [f, s] = options[0].second;
    const Seat& st = house.furniture[f].seats[s];
    Vec3 fwd(std::sin(st.yaw), 0, std::cos(st.yaw));
    Vec3 approach = st.pose == "lie" ? st.pos + Vec3(std::cos(st.yaw), 0, -std::sin(st.yaw)) * 0.9f : st.pos + fwd * 0.65f;
    approach.y = house.levelY(house.room(house.furniture[f].room)->level);
    if (st.pose == "soak" || st.pose == "shower" || st.pose == "run" || st.pose == "exercise") approach = st.pos + fwd * 0.9f;
    if (!claimSeat(h, f, s)) return false;
    if (!goTo(h, nav.nearestWalkable(approach))) { releaseSeat(h); return false; }
    return true;
}

void World::setActivity(Houseguest& h, Activity a, double duration, const std::string& note) {
    if (h.act == Activity::Talk && a != Activity::Talk && h.convo >= 0) convos->leave(h.idx);
    h.act = a; h.actUntil = time + duration; h.actNote = note;
    if (a != Activity::Talk) h.anim.pose = PoseType::Stand;
}

void World::adjust(int a, int b, float dF, float dT, float dR) {
    if (a == b || a < 0 || b < 0) return;
    Relationship& r = hgs[a].rel[b];
    r.friendship = clampf(r.friendship + dF, -1, 1);
    r.trust = clampf(r.trust + dT, 0, 1);
    r.resentment = clampf(r.resentment + dR, 0, 1);
}

void World::witnessAll(const Fact& f, const std::vector<int>& who, int source) {
    for (int i : who) { Fact g = f; g.source = (i == source) ? -1 : source; g.time = time; hgs[i].learn(g); }
}

void World::rememberAll(const std::vector<int>& who, const std::string& text, const std::string& kind, float importance, float valence, int eventId) {
    for (int i : who) hgs[i].remember({time, text, kind, who, importance, valence, eventId});
}

int World::allianceOf(int a, int b) const {
    for (auto& al : alliances) if (al.active && al.has(a) && al.has(b)) return al.id;
    return -1;
}
std::vector<int> World::alliesOf(int a) const {
    std::vector<int> v;
    for (auto& al : alliances) if (al.active && al.has(a)) for (int m : al.members) if (m != a && hgs[m].active && std::find(v.begin(), v.end(), m) == v.end()) v.push_back(m);
    return v;
}

std::vector<int> World::listeners(int speaker, bool whisper) const {
    std::vector<int> out;
    const Houseguest& s = hgs[speaker];
    float range = whisper ? cfg.whisperRange : cfg.hearingRange;
    for (auto& h : hgs) {
        if (h.idx == speaker || (!h.active && !h.juror)) continue;
        if (h.act == Activity::Sleep && h.anim.expr == Expression::Sleep) continue;  // asleep: hears nothing
        if (h.currentRoom != s.currentRoom) continue;
        if ((h.pos - s.pos).length() > range) continue;
        out.push_back(h.idx);
    }
    // Secret-room houseguest watches the live feeds: hears conversations in common rooms (not whispers).
    for (auto& h : hgs) if (h.inSecretRoom && !whisper && s.currentRoom != "diary") out.push_back(h.idx);
    return out;
}

double World::speakingUntil(int speaker) const { return mixer.busyUntil(speaker); }

void World::speak(int speaker, const std::string& text, bool whisper, SpeechStyle style, const std::string& act, double startDelay) {
    Houseguest* h = speaker >= 0 && speaker < (int)hgs.size() ? &hgs[speaker] : nullptr;
    double start = std::max(time + startDelay, speakingUntil(speaker) + 0.15);
    AudioClipPtr clip;
    float dur;
    SpeechRequest req; req.text = text; req.style = whisper ? SpeechStyle::Whisper : style;
    if (h) req.voice = h->voice;
    else { req.voice.pitchHz = 98; req.voice.formantScale = 0.95f; req.voice.rate = 0.95f; req.voice.brightness = 0.6f; req.voice.pitchRange = 0.8f; }
    if (cfg.synthesizeSpeech) { clip = tts->synthesize(req); dur = clip->duration(); }
    else dur = FormantSynth::estimateDuration(text, req.voice.rate);
    if (clip) mixer.play(speaker, clip, start, whisper ? 0.6f : 1.f, whisper);
    DialogueLine L;
    L.id = nextLineId++; L.start = start; L.end = start + dur; L.speaker = speaker; L.text = text; L.whisper = whisper; L.act = act;
    L.room = h ? h->currentRoom : "*house*";
    if (h) { L.heardBy = listeners(speaker, whisper); h->linesSpoken++; }
    transcript.push_back(L);
    while (transcript.size() > 600) transcript.pop_front();
}

void World::hostSay(const std::string& text) { speak(hostSpeakerId(), text, false, SpeechStyle::Calm, "host", 0.3); }

// ---------------------------------------------------------------- Update
void World::update(double dt) {
    time += dt;
    if (season) season->update(dt);
    convos->update(dt);
    for (auto& h : hgs) {
        h.currentRoom = roomOf(h.pos);
        if (h.active && !h.inSecretRoom) updateNeeds(h, dt);
        if ((h.active || h.juror || h.inSecretRoom) && h.available() && h.act != Activity::Talk && time >= h.nextDecision && (time >= h.actUntil || h.act == Activity::Idle)) decide(h);
        performActivityTick(h, dt);
        updateMovement(h, dt);
        updateAnimation(h, dt);
    }
    // Doors open when someone is near.
    for (size_t i = 0; i < geometry.doors.size(); i++) {
        const auto& dv = geometry.doors[i];
        const Door& d = house.doors[dv.doorIndex];
        bool near = false;
        for (auto& h : hgs) if (std::fabs(h.pos.y - house.levelY(d.level)) < 1.5f && distXZ(h.pos, {d.x, 0, d.z}) < 1.6f) near = true;
        doorOpen[i] = clampf(doorOpen[i] + (near ? 1.f : -0.5f) * float(dt) * 2.5f, 0, 1);
    }
    static double lastPrune = 0;
    if (time - lastPrune > 10) { mixer.prune(time); lastPrune = time; }
}

void World::updateNeeds(Houseguest& h, double dt) {
    float k = float(dt) / 3600.f;
    bool sleeping = h.act == Activity::Sleep && h.seated;
    h.energy = clampf(h.energy + (sleeping ? 0.14f : -0.045f) * k, 0, 1);
    h.hunger = clampf(h.hunger - (h.haveNot ? 0.075f : 0.06f) * k, 0, 1);
    h.hygiene = clampf(h.hygiene - 0.03f * k, 0, 1);
    h.social = clampf(h.social - 0.08f * k * (0.5f + h.pers[T_SOCIABILITY]), 0, 1);
    h.fun = clampf(h.fun - 0.05f * k, 0, 1);
    h.stress = clampf(h.stress - 0.02f * k + (season && season->isNominee(h.idx) ? 0.05f * k : 0), 0, 1);
    h.anger = clampf(h.anger - 0.15f * k, 0, 1);
    h.happiness = clampf(h.happiness + (0.6f - h.happiness) * 0.05f * k - h.stress * 0.02f * k, 0, 1);
}

void World::decide(Houseguest& h) {
    releaseSeat(h);
    h.nextDecision = time + rng.range(4, 12);
    if (h.juror && !h.active) { juryHouseTick(h); return; }
    if (h.inSecretRoom) {
        const Room* sr = house.roomOfType("secret");
        if (sr) { bool night = hour() > 23 || hour() < 8; setActivity(h, Activity::SecretRoom, rng.range(600, 1800)); if (!goToSeat(h, night ? "bed" : "secret_monitor_seat", !night, sr->id)) goToRoom(h, "secret"); }
        return;
    }
    float hr = hour();
    bool night = hr >= 23.f || hr < 7.5f;
    bool meal = (hr >= 8 && hr < 9.5f) || (hr >= 12.5f && hr < 14) || (hr >= 18.5f && hr < 20.5f);
    bool isHoh = season && season->hoh == h.idx;
    const Personality& P = h.pers;
    struct Opt { Activity a; float u; };
    std::vector<Opt> o;
    float noise = 0.1f + P[T_IMPULSIVENESS] * 0.25f;
    auto add = [&](Activity a, float u) { o.push_back({a, u + rng.range(-noise, noise)}); };
    add(Activity::Sleep, (1 - h.energy) * 1.6f + (night ? 1.3f - P[T_IMPULSIVENESS] * 0.3f : -0.5f));
    add(Activity::Eat, (1 - h.hunger) * 1.5f + (meal ? 0.5f : -0.1f));
    add(Activity::Cook, meal ? 0.35f + P[T_EMPATHY] * 0.3f + (1 - h.hunger) * 0.3f : -1.f);
    add(Activity::Shower, (1 - h.hygiene) * 1.4f + (hr > 7.5f && hr < 10.5f ? 0.2f : 0));
    add(Activity::Exercise, P[T_PHYSICAL] * 0.55f + ((hr > 9 && hr < 12) || (hr > 16 && hr < 18) ? 0.25f : -0.2f) + (h.energy - 0.5f) * 0.4f);
    add(Activity::Swim, (hr > 11 && hr < 18.5f ? 0.35f : -1.f) + (1 - h.fun) * 0.4f);
    add(Activity::HotTub, (hr > 19 && hr < 23.5f ? 0.3f : -0.6f) + (1 - h.fun) * 0.3f);
    add(Activity::Lounge, 0.35f + (1 - h.fun) * 0.25f);
    add(Activity::Talk, (1 - h.social) * 1.0f + P[T_SOCIABILITY] * 0.4f - (time - h.lastConvoEnd < 1500 ? 0.7f : 0.f) - (night ? 0.3f : 0.f) + (season ? season->strategicPressure(h.idx) * (0.3f + P[T_STRATEGY] * 0.6f) : 0));
    add(Activity::Diary, (time - h.lastDiary > 10 * 3600 && !night ? 0.55f + P[T_SENSITIVITY] * 0.2f : -1.f) + h.stress * 0.3f);
    add(Activity::Chess, P[T_INTELLIGENCE] * 0.3f + P[T_PATIENCE] * 0.15f - 0.1f);
    add(Activity::Read, P[T_PATIENCE] * 0.25f);
    add(Activity::Wander, 0.15f);
    if (season && !season->houseAccessible()) { // during lockdowns (e.g. backyard closed) prefer indoor
        for (auto& x : o) if (x.a == Activity::Swim || x.a == Activity::HotTub || x.a == Activity::Exercise) x.u -= 2;
    }
    std::sort(o.begin(), o.end(), [](const Opt& a, const Opt& b) { return a.u > b.u; });
    for (auto& opt : o) {
        bool ok = false;
        switch (opt.a) {
            case Activity::Sleep: {
                if (isHoh) ok = goToSeat(h, "hoh_bed");
                else if (h.haveNot) ok = goToSeat(h, "cot", false);
                if (!ok) ok = goToSeat(h, "bed", false);
                if (ok) setActivity(h, Activity::Sleep, night ? (hr >= 23 ? (24 - hr + 7.5f + rng.range(-0.5f, 1.f)) * 3600 : (7.5f - hr + rng.range(0, 1.f)) * 3600) : rng.range(1200, 3000), "sleep");
                break;
            }
            case Activity::Eat:
                ok = goToSeat(h, "nomination_table") || goToSeat(h, "island") || goToSeat(h, "yard_table");
                if (ok) setActivity(h, Activity::Eat, rng.range(900, 1800), "eat");
                break;
            case Activity::Cook:
                ok = goToSeat(h, "stove") || goToSeat(h, "counter") || (hr > 17 && goToSeat(h, "bbq"));
                if (ok) { setActivity(h, Activity::Cook, rng.range(900, 2400), "cook"); addEvent("cooking", h.first + " starts cooking.", {h.idx}, 0.12f); }
                break;
            case Activity::Shower:
                ok = isHoh ? goToSeat(h, "shower", true, "hohbath") || goToSeat(h, "shower") : goToSeat(h, "shower");
                if (ok) setActivity(h, Activity::Shower, rng.range(500, 900), "shower");
                break;
            case Activity::Exercise:
                ok = goToSeat(h, "gym");
                if (ok) { setActivity(h, Activity::Exercise, rng.range(1200, 2700), "workout"); addEvent("exercise", h.first + " is working out in the backyard.", {h.idx}, 0.1f); }
                break;
            case Activity::Swim: {
                const Room* pool = house.roomOfType("pool");
                if (pool) {
                    Vec3 p(rng.range(pool->x0 + 1, pool->x1 - 1), 0, rng.range(pool->z0 + 1, pool->z1 - 1));
                    ok = goTo(h, p);
                    if (ok) { setActivity(h, Activity::Swim, rng.range(900, 2400), "swim"); addEvent("swim", h.first + " goes for a swim.", {h.idx}, 0.15f); }
                }
                break;
            }
            case Activity::HotTub:
                ok = goToSeat(h, "hottub");
                if (ok) setActivity(h, Activity::HotTub, rng.range(1200, 2700), "hot tub");
                break;
            case Activity::Lounge:
                ok = (isHoh && rng.chance(0.5f) && goToSeat(h, "hoh_couch")) || goToSeat(h, "couch") || goToSeat(h, "yard_couch") || goToSeat(h, "lounger") || goToSeat(h, "eviction_couch");
                if (ok) setActivity(h, Activity::Lounge, rng.range(900, 2400), "lounge");
                break;
            case Activity::Talk:
                ok = convos->tryInitiate(h.idx);
                break;
            case Activity::Diary:
                ok = season && season->requestDiary(h.idx);
                break;
            case Activity::Chess:
                ok = goToSeat(h, "chess");
                if (ok) setActivity(h, Activity::Chess, rng.range(900, 1800), "chess");
                break;
            case Activity::Read:
                ok = goToSeat(h, "couch") || goToSeat(h, "strategy_seat");
                if (ok) setActivity(h, Activity::Read, rng.range(900, 1800), "reading");
                break;
            case Activity::Wander: {
                static const char* rooms[] = {"living", "kitchen", "yard", "lounge", "dining", "hallway"};
                ok = goToRoom(h, rooms[rng.next() % 6]);
                if (ok) setActivity(h, Activity::Wander, rng.range(60, 300));
                break;
            }
            default: break;
        }
        if (ok) return;
    }
    setActivity(h, Activity::Idle, 60);
}

void World::juryHouseTick(Houseguest& h) {
    const Room* jr = house.roomOfType("jury");
    if (!jr) return;
    float hr = hour();
    if (hr >= 23 || hr < 8) { if (goToSeat(h, "bed", false, jr->id) || true) setActivity(h, Activity::Jury, 3600, "sleep"); return; }
    if (rng.chance(0.35f) && convos->tryInitiate(h.idx)) return;
    if (!goToSeat(h, rng.chance(0.5f) ? "jury_couch" : "jury_table", true, jr->id)) {
        // Free-standing spot in the jury house
        goTo(h, nav.nearestWalkable(Vec3(rng.range(jr->x0 + 1, jr->x1 - 1), 0, rng.range(jr->z0 + 1, jr->z1 - 1))));
    }
    setActivity(h, Activity::Jury, rng.range(900, 2400), "jury");
}

void World::performActivityTick(Houseguest& h, double dt) {
    float k = float(dt) / 3600.f;
    bool atSeat = h.seatFurniture >= 0 && arrived(h);
    if (atSeat && !h.seated) {
        const Seat* s = seat(h.seatFurniture, h.seatIndex);
        if (s && (s->pos - h.pos).length() < 2.5f) {
            Vec3 sp = s->pos;
            float ly = house.levelY(house.room(house.furniture[h.seatFurniture].room)->level);
            if (s->pose == "sit" || s->pose == "lie" || s->pose == "soak") sp.y = ly + (s->pose == "lie" ? s->pos.y - ly : 0);
            h.pos = Vec3(sp.x, s->pose == "lie" ? sp.y : ly, sp.z);
            h.yaw = s->yaw; h.seated = true;
            PoseType p = poseFromName(s->pose);
            if (s->pose == "lie") { p = PoseType::Lie; h.pos.y = s->pos.y; }
            if (s->pose == "sit" && h.act == Activity::Eat) p = PoseType::Eat;
            if (s->pose == "eat") p = PoseType::Eat;
            if (s->pose == "sit" && h.act == Activity::Chess) p = PoseType::Puzzle;
            if (s->pose == "cook") p = PoseType::Cook;
            if (s->pose == "soak") { p = PoseType::Soak; h.pos.y = ly - 0.2f; }
            if (s->pose == "run") { p = PoseType::Run; h.pos.y = ly + 0.15f; }
            if (s->pose == "exercise") p = PoseType::Exercise;
            if (s->pose == "shower") p = PoseType::Stand;
            h.anim.pose = p;
        }
    }
    switch (h.act) {
        case Activity::Sleep: if (h.seated) { h.anim.expr = Expression::Sleep; } break;
        case Activity::Eat: if (h.seated) h.hunger = clampf(h.hunger + 1.6f * k, 0, 1); break;
        case Activity::Cook: if (h.seated) { h.fun = clampf(h.fun + 0.2f * k, 0, 1); } break;
        case Activity::Shower: if (h.seated) h.hygiene = clampf(h.hygiene + 3.0f * k, 0, 1); break;
        case Activity::Exercise: if (h.seated) { h.energy = clampf(h.energy - 0.1f * k, 0, 1); h.stress = clampf(h.stress - 0.3f * k, 0, 1); h.fun += 0.1f * k; } break;
        case Activity::Swim: if (arrived(h)) {
                h.anim.pose = PoseType::Swim;
                h.fun = clampf(h.fun + 0.5f * k, 0, 1);
                const Room* pool = house.roomOfType("pool");
                if (pool && rng.chance(float(dt) * 0.05f)) { Vec3 p(rng.range(pool->x0 + 1, pool->x1 - 1), 0, rng.range(pool->z0 + 1, pool->z1 - 1)); h.path = {h.pos, p}; h.pathIdx = 1; h.maxSpeed = 0.6f; }
            }
            break;
        case Activity::HotTub: case Activity::Lounge: case Activity::Chess: case Activity::Read: if (h.seated) { h.fun = clampf(h.fun + 0.25f * k, 0, 1); h.stress = clampf(h.stress - 0.1f * k, 0, 1); } break;
        default: break;
    }
    if (h.act != Activity::Sleep && h.anim.expr == Expression::Sleep) h.anim.expr = Expression::Neutral;
    // Finish timed activities
    if (h.act != Activity::Idle && h.act != Activity::Talk && h.act != Activity::Ceremony && h.act != Activity::Compete && h.act != Activity::Leave && time >= h.actUntil) {
        if (h.act == Activity::Diary && season) season->endDiary(h.idx);
        h.act = Activity::Idle; h.anim.pose = PoseType::Stand; releaseSeat(h);
        h.nextDecision = time + rng.range(1, 5);
        if (h.pos.y < -0.01f || h.pos.y > 0.01f) { Vec3 p = nav.nearestWalkable(Vec3(h.pos.x, house.levelY(house.levelAtY(h.pos.y + 0.5f)), h.pos.z)); h.pos = p; }
        if (roomType(h.currentRoom) == "pool") { const Room* pool = house.roomOfType("pool"); goTo(h, nav.nearestWalkable(Vec3(pool->x0 - 1.0f, 0, pool->z0 - 1.0f))); }
    }
}

void World::updateMovement(Houseguest& h, double dt) {
    if (h.seated || h.path.empty() || h.pathIdx >= h.path.size()) {
        h.speed = std::max(0.f, h.speed - float(dt) * 4.f);
        if (h.hasStandYaw && !h.seated) h.yaw += wrapAngle(h.standYaw - h.yaw) * std::min(1.f, float(dt) * 4.f);
        if (!h.path.empty() && h.pathIdx >= h.path.size()) h.path.clear();
        return;
    }
    if (h.pathIdx == 0) h.pathIdx = 1;
    if (h.pathIdx >= h.path.size()) { h.path.clear(); return; }
    Vec3 target = h.path[h.pathIdx];
    Vec3 d = target - h.pos; d.y = 0;
    float dist = d.length();
    float accel = 3.f;
    h.speed = std::min(h.maxSpeed, h.speed + accel * float(dt));
    float step = h.speed * float(dt);
    if (dist <= step || dist < 0.05f) {
        h.pos.x = target.x; h.pos.z = target.z;
        h.pathIdx++;
        if (h.pathIdx >= h.path.size()) { h.pos.y = target.y; h.path.clear(); }
    } else {
        Vec3 dir = d / dist;
        h.pos += dir * step;
        float desiredYaw = std::atan2(dir.x, dir.z);
        h.yaw += wrapAngle(desiredYaw - h.yaw) * std::min(1.f, float(dt) * 8.f);
        // Height: stairs ramp or current level.
        float sy;
        if (nav.stairHeight(h.pos.x, h.pos.z, sy) && std::fabs(target.y - h.path[h.pathIdx - 1].y) > 0.5f) h.pos.y = sy;
        else if (std::fabs(target.y - h.pos.y) > 0.5f && h.pathIdx > 0 && std::fabs(h.path[h.pathIdx - 1].y - target.y) > 0.5f) {
            // on stair link: interpolate by progress
            Vec3 a = h.path[h.pathIdx - 1];
            float tot = distXZ(a, target), done = distXZ(a, h.pos);
            h.pos.y = lerpf(a.y, target.y, tot > 0 ? done / tot : 1);
        } else h.pos.y = target.y;
    }
    // Simple separation from other walkers.
    for (auto& o : hgs) {
        if (o.idx == h.idx || o.seated || std::fabs(o.pos.y - h.pos.y) > 1) continue;
        Vec3 dd = h.pos - o.pos; dd.y = 0;
        float l = dd.length();
        if (l > 0.001f && l < 0.45f) {
            Vec3 push = dd / l * (0.45f - l) * 0.5f;
            Vec3 np = h.pos + push;
            if (nav.walkableAt(house.levelAtY(h.pos.y + 0.3f), np.x, np.z)) h.pos = np;
        }
    }
}

void World::updateAnimation(Houseguest& h, double dt) {
    h.anim.speed = h.seated ? 0 : h.speed;
    float open = 0, round = 0;
    bool talking = mixer.speaking(h.idx, time, &open, &round);
    if (!cfg.synthesizeSpeech) {
        // Lip motion from the transcript timing when audio is not synthesised (accelerated modes).
        for (auto it = transcript.rbegin(); it != transcript.rend() && it->end > time - 5; ++it)
            if (it->speaker == h.idx && time >= it->start && time <= it->end) { talking = true; open = 0.4f + 0.4f * std::fabs(std::sin(float(time) * 11.f)); }
    }
    h.anim.mouthOpen += (open - h.anim.mouthOpen) * std::min(1.f, float(dt) * 25.f);
    h.anim.mouthRound += (round - h.anim.mouthRound) * std::min(1.f, float(dt) * 20.f);
    h.anim.talkGesture += ((talking ? 0.4f + h.pers[T_SOCIABILITY] * 0.6f : 0.f) - h.anim.talkGesture) * std::min(1.f, float(dt) * 3.f);
    if (h.act != Activity::Sleep && h.act != Activity::Compete && h.act != Activity::Ceremony) {
        Expression e = Expression::Neutral;
        if (h.anger > 0.5f) e = Expression::Angry;
        else if (h.stress > 0.65f) e = Expression::Worried;
        else if (h.happiness > 0.75f) e = Expression::Happy;
        else if (h.happiness < 0.3f) e = Expression::Sad;
        if (h.anim.expr != Expression::Laugh && h.anim.expr != Expression::Surprised) h.anim.expr = e;
    }
    h.avatar.update(h.anim, float(dt));
}

// ---------------------------------------------------------------- Rendering
void World::lightingForTime(RenderScene& sc) const {
    float hr = hour();
    float sunAngle = (hr - 6.f) / 12.f * PI;                // 6:00 sunrise .. 18:00 sunset
    float elev = std::sin(sunAngle);
    sc.daylight = saturate(elev * 1.8f + 0.1f);
    sc.sunDir = Vec3(-std::cos(sunAngle) * 0.6f, -std::max(0.15f, elev), -0.35f).normalized();
    float warm = 1.f - saturate(elev * 2.f);
    sc.sunColor = Color(1.0f, lerpf(0.95f, 0.65f, warm), lerpf(0.85f, 0.45f, warm));
    sc.sky = lerpColor(Color(0.04f, 0.05f, 0.12f), Color(0.42f, 0.6f, 0.88f), sc.daylight);
    sc.fogColor = lerpColor(Color(0.05f, 0.06f, 0.12f), Color(0.65f, 0.75f, 0.88f), sc.daylight);
    sc.ambient = lerpColor(Color(0.12f, 0.13f, 0.2f), Color(0.32f, 0.33f, 0.38f), sc.daylight);
    sc.time = float(time);
}

void World::buildRenderScene(RenderScene& sc, const Vec3& camPos, int maxLayer, int lodBias, const std::string& micLive) const {
    sc.clear();
    lightingForTime(sc);
    for (auto& b : geometry.batches) if (!b.shadowOnly && b.level <= maxLayer) sc.add(&b.mesh, Mat4(), b.mat, true, b.level);
    // House lights dim at night "lights out" in bedrooms
    float hr = hour();
    bool lightsOut = hr >= 1.5f && hr < 7.f;
    for (auto& l : geometry.lights) {
        PointLight L = l;
        if (lightsOut) L.intensity *= 0.18f;
        sc.lights.push_back(L);
    }
    sc.roofs = geometry.roofs;
    for (size_t i = 0; i < geometry.doors.size(); i++) {
        const auto& dv = geometry.doors[i];
        if (dv.level > maxLayer) continue;
        float ang = dv.closedYaw + doorOpen[i] * 1.45f;
        sc.add(&dv.panel, Mat4::translate(dv.hinge) * Mat4::rotateY(ang), dv.mat, true, dv.level);
    }
    auto& self = const_cast<World&>(*this);
    for (auto& h : hgs) {
        if (!h.active && !h.juror && !h.inSecretRoom && h.act != Activity::Leave && h.act != Activity::Ceremony) continue;
        int level = house.levelAtY(h.pos.y + 0.3f);
        if (level > maxLayer) continue;
        float d = (h.pos - camPos).length();
        int lod = std::min(2, (d < 6 ? 0 : d < 15 ? 1 : 2) + lodBias);
        auto& bones = self.bones_[h.idx];
        h.avatar.pose(h.anim, h.pos, h.yaw, bones);
        size_t before = sc.items.size();
        h.avatar.draw(bones, h.anim, sc, lod, micLive == h.contestantId);
        for (size_t k = before; k < sc.items.size(); k++) sc.items[k].layer = level;
    }
    if (season) season->draw(sc);
}

// ---------------------------------------------------------------- Persistence
Json World::saveState() const {
    Json j = Json::object();
    j["time"] = time;
    j["rngA"] = strf("%llu", (unsigned long long)rng.stateA()); j["rngB"] = strf("%llu", (unsigned long long)rng.stateB());
    j["nextEventId"] = nextEventId; j["nextLineId"] = nextLineId; j["nextAllianceId"] = nextAllianceId;
    Json hs = Json::array();
    for (auto& h : hgs) {
        Json o = Json::object();
        o["idx"] = h.idx; o["pos"] = Json::array(); o["pos"].push(h.pos.x); o["pos"].push(h.pos.y); o["pos"].push(h.pos.z); o["yaw"] = h.yaw;
        o["active"] = h.active; o["evicted"] = h.evicted; o["juror"] = h.juror; o["secret"] = h.inSecretRoom; o["haveNot"] = h.haveNot;
        o["finalist"] = h.finalist; o["placement"] = h.placement;
        o["energy"] = h.energy; o["hunger"] = h.hunger; o["hygiene"] = h.hygiene; o["social"] = h.social; o["fun"] = h.fun; o["stress"] = h.stress;
        o["happiness"] = h.happiness; o["anger"] = h.anger; o["fear"] = h.fear;
        o["targetOut"] = h.targetOut; o["voteIntent"] = h.voteIntent; o["lastDiary"] = h.lastDiary; o["immunity"] = h.hasHiddenImmunity;
        o["compWins"] = h.compWins; o["hohWins"] = h.hohWins; o["vetoWins"] = h.vetoWins; o["nominations"] = h.nominations;
        o["votesAgainst"] = h.votesAgainst; o["diary"] = h.diarySessions; o["lines"] = h.linesSpoken;
        Json rs = Json::array(); for (auto& r : h.rel) rs.push(r.toJson()); o["rel"] = rs;
        Json ms = Json::array();
        for (auto& m : h.memories) { Json mm; mm["t"] = m.time; mm["text"] = m.text; mm["kind"] = m.kind; mm["imp"] = m.importance; mm["val"] = m.valence; mm["ev"] = m.eventId;
            Json inv = Json::array(); for (int x : m.involved) inv.push(x); mm["who"] = inv; ms.push(mm); }
        o["memories"] = ms;
        Json ks = Json::array();
        for (auto& f : h.knowledge) { Json ff; ff["type"] = int(f.type); ff["a"] = f.a; ff["b"] = f.b; ff["c"] = f.c; ff["t"] = f.time; ff["src"] = f.source; ff["conf"] = f.confidence; ff["shared"] = f.shared; ks.push(ff); }
        o["knowledge"] = ks;
        hs.push(o);
    }
    j["houseguests"] = hs;
    Json al = Json::array();
    for (auto& a : alliances) { Json o; o["id"] = a.id; o["name"] = a.name; o["founder"] = a.founder; o["formed"] = a.formed; o["active"] = a.active;
        Json m = Json::array(); for (int x : a.members) m.push(x); o["members"] = m; al.push(o); }
    j["alliances"] = al;
    Json ev = Json::array();
    for (auto& e : events) { Json o; o["id"] = e.id; o["t"] = e.time; o["type"] = e.type; o["text"] = e.text; o["room"] = e.room; o["cam"] = e.camera; o["imp"] = e.importance; o["sp"] = e.spoiler;
        Json w = Json::array(); for (int x : e.who) w.push(x); o["who"] = w; ev.push(o); }
    j["events"] = ev;
    Json tr = Json::array();
    for (auto& l : transcript) { Json o; o["id"] = l.id; o["s"] = l.start; o["e"] = l.end; o["spk"] = l.speaker; o["text"] = l.text; o["room"] = l.room; o["w"] = l.whisper; o["act"] = l.act; if (l.llm) o["llm"] = true; tr.push(o); }
    j["transcript"] = tr;
    if (season) j["season"] = season->save();
    return j;
}

bool World::loadState(const Json& j, std::string& err) {
    if (j.get("houseguests").size() != hgs.size()) { err = "houseguest count mismatch"; return false; }
    time = j.get("time").num();
    rng.setState(strtoull(j.get("rngA").str().c_str(), nullptr, 10), strtoull(j.get("rngB").str().c_str(), nullptr, 10));
    nextEventId = j.get("nextEventId").i(1); nextLineId = j.get("nextLineId").i(1); nextAllianceId = j.get("nextAllianceId").i(1);
    std::fill(seatTaken.begin(), seatTaken.end(), false);
    for (auto& o : j.get("houseguests").items()) {
        Houseguest& h = hgs[o.get("idx").i()];
        h.pos = {o.get("pos")[0].f(), o.get("pos")[1].f(), o.get("pos")[2].f()}; h.yaw = o.get("yaw").f();
        h.active = o.get("active").boolean(); h.evicted = o.get("evicted").boolean(); h.juror = o.get("juror").boolean();
        h.inSecretRoom = o.get("secret").boolean(); h.haveNot = o.get("haveNot").boolean(); h.finalist = o.get("finalist").boolean(); h.placement = o.get("placement").i();
        h.energy = o.get("energy").f(); h.hunger = o.get("hunger").f(); h.hygiene = o.get("hygiene").f(); h.social = o.get("social").f();
        h.fun = o.get("fun").f(); h.stress = o.get("stress").f(); h.happiness = o.get("happiness").f(); h.anger = o.get("anger").f(); h.fear = o.get("fear").f();
        h.targetOut = o.get("targetOut").i(-1); h.voteIntent = o.get("voteIntent").i(-1); h.lastDiary = o.get("lastDiary").num(); h.hasHiddenImmunity = o.get("immunity").boolean();
        h.compWins = o.get("compWins").i(); h.hohWins = o.get("hohWins").i(); h.vetoWins = o.get("vetoWins").i(); h.nominations = o.get("nominations").i();
        h.votesAgainst = o.get("votesAgainst").i(); h.diarySessions = o.get("diary").i(); h.linesSpoken = o.get("lines").i();
        for (size_t k = 0; k < h.rel.size() && k < o.get("rel").size(); k++) h.rel[k] = Relationship::fromJson(o.get("rel")[k]);
        h.memories.clear();
        for (auto& m : o.get("memories").items()) { Memory mm; mm.time = m.get("t").num(); mm.text = m.get("text").str(); mm.kind = m.get("kind").str(); mm.importance = m.get("imp").f();
            mm.valence = m.get("val").f(); mm.eventId = m.get("ev").i(-1); for (auto& x : m.get("who").items()) mm.involved.push_back(x.i()); h.memories.push_back(mm); }
        h.knowledge.clear();
        for (auto& f : o.get("knowledge").items()) { Fact ff; ff.type = FactType(f.get("type").i()); ff.a = f.get("a").i(-1); ff.b = f.get("b").i(-1); ff.c = f.get("c").i(-1);
            ff.time = f.get("t").num(); ff.source = f.get("src").i(-1); ff.confidence = f.get("conf").f(1); ff.shared = f.get("shared").boolean(); h.knowledge.push_back(ff); }
        h.act = Activity::Idle; h.convo = -1; h.path.clear(); h.seated = false; h.seatFurniture = h.seatIndex = -1; h.anim.pose = PoseType::Stand;
        h.nextDecision = time + rng.range(0, 5);
        h.pos = nav.nearestWalkable(h.pos);
        h.currentRoom = roomOf(h.pos);
    }
    alliances.clear();
    for (auto& o : j.get("alliances").items()) { Alliance a; a.id = o.get("id").i(); a.name = o.get("name").str(); a.founder = o.get("founder").i(); a.formed = o.get("formed").num();
        a.active = o.get("active").boolean(); for (auto& m : o.get("members").items()) a.members.push_back(m.i()); alliances.push_back(a); }
    events.clear();
    for (auto& o : j.get("events").items()) { GameEvent e; e.id = o.get("id").i(); e.time = o.get("t").num(); e.type = o.get("type").str(); e.text = o.get("text").str();
        e.room = o.get("room").str(); e.camera = o.get("cam").i(); e.importance = o.get("imp").f(); e.spoiler = o.get("sp").str(); for (auto& x : o.get("who").items()) e.who.push_back(x.i()); events.push_back(e); }
    transcript.clear();
    for (auto& o : j.get("transcript").items()) { DialogueLine l; l.id = o.get("id").i(); l.start = o.get("s").num(); l.end = o.get("e").num(); l.speaker = o.get("spk").i();
        l.text = o.get("text").str(); l.room = o.get("room").str(); l.whisper = o.get("w").boolean(); l.act = o.get("act").str(); l.llm = o.get("llm").boolean(); transcript.push_back(l); }
    mixer.clear();
    convos->reset();
    if (season && j.has("season")) season->load(j.get("season"));
    return true;
}

} // namespace zmf
