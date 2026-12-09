#include "Casting.h"
#include "core/Log.h"
#include <algorithm>
#include <set>
#include <cctype>

namespace zmf {

Json Career::toJson() const {
    Json j = Json::object();
    Json s = Json::array(); for (auto& x : seasons) s.push(x); j["seasons"] = s;
    Json p = Json::array(); for (int x : placements) p.push(x); j["placements"] = p;
    j["wins"] = wins; j["hohWins"] = hohWins; j["vetoWins"] = vetoWins; j["compWins"] = compWins; j["nominations"] = nominations;
    j["votesAgainst"] = votesAgainst; j["juryVotes"] = juryVotes; j["fanFavoriteVotes"] = fanFavoriteVotes; j["finalist"] = finalist;
    Json m = Json::array(); for (auto& x : memorableMoments) m.push(x); j["memorableMoments"] = m;
    Json f = Json::object(); for (auto& kv : pastFriendship) f[kv.first] = kv.second; j["pastFriendship"] = f;
    Json b = Json::object(); for (auto& kv : betrayedBy) b[kv.first] = kv.second; j["betrayedBy"] = b;
    return j;
}
Career Career::fromJson(const Json& j) {
    Career c;
    for (auto& x : j.get("seasons").items()) c.seasons.push_back(x.str());
    for (auto& x : j.get("placements").items()) c.placements.push_back(x.i());
    c.wins = j.get("wins").i(); c.hohWins = j.get("hohWins").i(); c.vetoWins = j.get("vetoWins").i(); c.compWins = j.get("compWins").i();
    c.nominations = j.get("nominations").i(); c.votesAgainst = j.get("votesAgainst").i(); c.juryVotes = j.get("juryVotes").i();
    c.fanFavoriteVotes = j.get("fanFavoriteVotes").i(); c.finalist = j.get("finalist").i();
    for (auto& x : j.get("memorableMoments").items()) c.memorableMoments.push_back(x.str());
    for (auto& kv : j.get("pastFriendship").fields()) c.pastFriendship[kv.first] = kv.second.f();
    for (auto& kv : j.get("betrayedBy").fields()) c.betrayedBy[kv.first] = kv.second.i();
    return c;
}

Json Contestant::toJson() const {
    Json j = Json::object();
    j["id"] = id; j["personId"] = personId; j["name"] = name; j["sex"] = sex; j["hometown"] = hometown; j["occupation"] = occupation;
    j["tagline"] = tagline; j["showAge"] = showAge; j["fictional"] = fictional; j["sourceLabel"] = sourceLabel;
    j["appearance"] = appearance.toJson(); j["personality"] = personality.toJson(); j["voice"] = voice.toJson();
    j["voiceVersion"] = voiceVersion; j["career"] = career.toJson();
    return j;
}
Contestant Contestant::fromJson(const Json& j) {
    Contestant c;
    c.id = j.get("id").str(); c.personId = j.get("personId").str(); c.name = j.get("name").str(); c.sex = j.get("sex").str();
    c.hometown = j.get("hometown").str(); c.occupation = j.get("occupation").str(); c.tagline = j.get("tagline").str();
    c.showAge = j.get("showAge").i(30); c.fictional = j.get("fictional").boolean(true); c.sourceLabel = j.get("sourceLabel").str();
    c.appearance = Appearance::fromJson(j.get("appearance")); c.personality = Personality::fromJson(j.get("personality"));
    c.voice = VoiceParams::fromJson(j.get("voice")); c.voiceVersion = j.get("voiceVersion").i(1); c.career = Career::fromJson(j.get("career"));
    return c;
}

Contestant& ContestantRegistry::create(Contestant c) {
    if (c.id.empty()) { char b[32]; snprintf(b, sizeof b, "HG-%04d", next_++); c.id = b; }
    else { int n = 0; if (sscanf(c.id.c_str(), "HG-%d", &n) == 1) next_ = std::max(next_, n + 1); }
    std::string id = c.id;
    all[id] = std::move(c);
    return all[id];
}
Contestant* ContestantRegistry::get(const std::string& id) { auto it = all.find(id); return it == all.end() ? nullptr : &it->second; }
Contestant* ContestantRegistry::byPerson(const std::string& pid) { for (auto& kv : all) if (kv.second.personId == pid && !pid.empty()) return &kv.second; return nullptr; }
Json ContestantRegistry::toJson() const { Json a = Json::array(); for (auto& kv : all) a.push(kv.second.toJson()); return a; }
void ContestantRegistry::fromJson(const Json& j) { all.clear(); for (auto& c : j.items()) create(Contestant::fromJson(c)); }

static const char* MALE_NAMES[] = {"Marcus", "Theo", "Jamal", "Ethan", "Diego", "Owen", "Felix", "Andre", "Caleb", "Rory", "Nico", "Desmond", "Wyatt", "Kai", "Elliot", "Brandon", "Hugo", "Malik", "Silas", "Victor"};
static const char* FEMALE_NAMES[] = {"Dana", "Priya", "Sienna", "Maya", "Tessa", "Jordan", "Lena", "Camille", "Rosa", "Harper", "Nadia", "Brooke", "Imani", "Willow", "Gemma", "Talia", "Vivian", "Kendra", "Ivy", "Mara"};
static const char* SURNAMES[] = {"Calloway", "Reyes", "Okafor", "Lindqvist", "Brennan", "Castellano", "Whitfield", "Nakamura", "Delgado", "Ashby", "Mercer", "Haddad", "Fontaine", "Kowalski", "Sterling", "Abernathy", "Quill", "Vance", "Rosario", "Achebe"};
static const char* TOWNS[] = {"Austin, TX", "Portland, OR", "Savannah, GA", "Denver, CO", "Chicago, IL", "Phoenix, AZ", "Boise, ID", "Tampa, FL", "Brooklyn, NY", "Nashville, TN", "Sacramento, CA", "Omaha, NE", "Providence, RI", "Madison, WI"};
static const char* JOBS[] = {"personal trainer", "nurse", "software tester", "bartender", "history teacher", "real estate agent", "firefighter", "pastry chef", "law student", "wedding planner", "lifeguard", "sales manager", "graphic designer", "veterinary tech", "barber", "pilot in training"};

Appearance CastingDirector::randomAppearance(Rng& r, const std::string& sex) {
    Appearance a;
    bool f = sex == "F";
    a.femininity = f ? r.range(0.65f, 1.f) : (sex == "M" ? r.range(0.f, 0.3f) : r.range(0.3f, 0.7f));
    a.height = f ? r.normal(1.66f, 0.06f) : r.normal(1.79f, 0.07f);
    a.build = clampf(r.normal(1.f, 0.08f), 0.85f, 1.25f);
    static const uint32_t skins[] = {0xf1d3be, 0xe6b89c, 0xd19a7a, 0xb27555, 0x8d5a3b, 0x6b4129, 0x4a2c1c, 0xf5dccb, 0xc68a62};
    static const uint32_t hairs[] = {0x1b120c, 0x3b2414, 0x5a3a22, 0x8a5a2b, 0xc99a5a, 0xe3c28a, 0x2a2a2a, 0x7a2e1a, 0x9a9a9a};
    static const uint32_t eyes[] = {0x3b2a1a, 0x5a3c20, 0x2f5a8a, 0x3f6f3f, 0x6a5a3a, 0x222222};
    static const uint32_t shirts[] = {0xd64545, 0x2f7ee0, 0x2fae6a, 0xe0a52f, 0x8e44ad, 0xe67e22, 0x16a085, 0xf1f1f1, 0x222831, 0xff6fa8, 0x3d5a80, 0xc0392b, 0x00a6d6, 0xf4d03f};
    static const uint32_t pants[] = {0x1f2a44, 0x2c2c2c, 0x5d4a3a, 0x3c5a7a, 0x8a8a7a, 0x4a3a5a, 0xe8e2d0};
    a.skin = Color::hex(skins[r.next() % 9]);
    a.hair = Color::hex(hairs[r.next() % 9]);
    a.eyes = Color::hex(eyes[r.next() % 6]);
    a.shirt = Color::hex(shirts[r.next() % 14]);
    a.pants = Color::hex(pants[r.next() % 7]);
    a.shoes = Color::hex(r.chance(0.5f) ? 0xf2f2f2 : 0x1a1a1a);
    int fStyles[] = {1, 1, 2, 4, 5, 0}, mStyles[] = {0, 0, 6, 4, 3, 1};
    a.hairStyle = f ? fStyles[r.next() % 6] : mStyles[r.next() % 6];
    a.facialHair = (!f && r.chance(0.4f)) ? (r.chance(0.5f) ? 1 : 2) : 0;
    a.glasses = r.chance(0.18f);
    a.longSleeves = r.chance(0.3f);
    return a;
}

Contestant CastingDirector::originalFictional(Rng& r, const std::string& archetype) {
    Contestant c;
    c.sex = r.chance(0.5f) ? "F" : "M";
    c.name = std::string(c.sex == "F" ? FEMALE_NAMES[r.next() % 20] : MALE_NAMES[r.next() % 20]) + " " + SURNAMES[r.next() % 20];
    c.hometown = TOWNS[r.next() % 14];
    c.occupation = JOBS[r.next() % 16];
    c.showAge = r.irange(22, 58);
    c.fictional = true;
    c.sourceLabel = "Original fictional contestant (not a real person)";
    c.appearance = randomAppearance(r, c.sex);
    c.personality = Personality::random(r, archetype.empty() ? archetypes()[r.next() % archetypes().size()] : archetype);
    c.voice = VoiceDNA::fictionalVoice(r.next(), c.sex);
    c.tagline = "A " + c.personality.archetype + " " + c.occupation + " from " + c.hometown + ".";
    return c;
}

Contestant CastingDirector::characterFromPerson(const Person& p, const FamilyTree& tree, const VoiceDNA& vdna, int year) {
    Rng r(hashString(p.id, 0xCA57));
    Contestant c;
    c.personId = p.id;
    c.name = p.fullName();
    c.sex = p.sex.empty() ? "U" : p.sex;
    c.hometown = p.birthPlace.empty() ? "Unknown" : p.birthPlace;
    c.occupation = p.occupation.empty() ? (p.title.empty() ? "family member" : p.title) : p.occupation;
    c.showAge = p.birthYear && p.living(year) ? std::max(21, std::min(70, year - p.birthYear)) : r.irange(25, 45);
    c.fictional = false;
    bool living = p.living(year);
    c.sourceLabel = living ? "SIMULATED CHARACTER inspired by a family-tree record (owner-approved). Behaviour is fictional."
                           : "SIMULATED CHARACTER: fictional interpretation of a historical family-tree record. Not a depiction of real events.";
    c.appearance = randomAppearance(r, c.sex);  // stylised; never presented as a genetic reconstruction
    // Personality hints from occupation/title keywords (artistic; labelled synthetic).
    std::string hint = p.occupation + " " + p.title + " " + p.notes;
    for (auto& ch : hint) ch = (char)tolower((unsigned char)ch);
    std::string arch;
    if (hint.find("soldier") != std::string::npos || hint.find("farmer") != std::string::npos || hint.find("athlete") != std::string::npos) arch = "competition beast";
    else if (hint.find("lawyer") != std::string::npos || hint.find("merchant") != std::string::npos || hint.find("banker") != std::string::npos) arch = "strategic mastermind";
    else if (hint.find("teacher") != std::string::npos || hint.find("nurse") != std::string::npos || hint.find("minister") != std::string::npos) arch = "loyal heart";
    else if (p.royal || hint.find("captain") != std::string::npos || hint.find("mayor") != std::string::npos) arch = "leader";
    else arch = archetypes()[r.next() % archetypes().size()];
    c.personality = Personality::random(r, arch);
    if (auto* vp = vdna.profile(p.id)) { c.voice = vp->params; c.voiceVersion = vp->version; }
    else c.voice = VoiceDNA::fictionalVoice(r.next(), c.sex);
    int era = p.birthYear;
    c.tagline = era ? strf("A %s from the %d0s branch of the family tree.", arch.c_str(), era / 10) : strf("A %s from the family tree.", arch.c_str());
    (void)tree;
    return c;
}

std::vector<CastingChoice> CastingDirector::cast(const CastingRequest& req, FamilyTree& tree, VoiceDNA& vdna, ContestantRegistry& reg, int year, std::string& report) {
    std::vector<CastingChoice> out;
    std::set<std::string> chosen;
    std::set<std::string> excluded(req.excluded.begin(), req.excluded.end());
    Rng r(req.seed);
    int skippedLiving = 0;
    // 1. Owner-locked contestants first.
    for (auto& id : req.locked) {
        if ((int)out.size() >= req.slots) break;
        Contestant* c = reg.get(id);
        if (!c && tree.person(id)) {
            c = reg.byPerson(id);
            if (!c) c = &reg.create(characterFromPerson(*tree.person(id), tree, vdna, year));
        }
        if (c && !chosen.count(c->id)) { chosen.insert(c->id); out.push_back({c->id, "owner-locked", "Locked into the season by the network owner."}); }
    }
    // 2. Family tree candidates.
    struct Cand { std::string personId; float score; std::string category, reason; };
    std::vector<Cand> cands;
    if (req.includeFamily) {
        std::set<std::string> allowedBranches(req.branches.begin(), req.branches.end());
        if (allowedBranches.empty()) { allowedBranches.insert("documented"); allowedBranches.insert("unverified"); }
        for (auto& kv : tree.people()) {
            const Person& p = kv.second;
            if (excluded.count(p.id)) continue;
            if (!allowedBranches.count(branchName(p.branch))) continue;
            if (p.birthYear && (p.birthYear < req.minBirthYear || p.birthYear > req.maxBirthYear)) continue;
            bool living = p.living(year);
            if (living) {
                // Living relatives: only with explicit owner approval; must be adults.
                if (req.requireOwnerApprovalForLiving && !p.castApproved) { skippedLiving++; continue; }
                if (p.birthYear && year - p.birthYear < 21) continue;
            } else if (!req.includeHistorical) continue;
            if (Contestant* existing = reg.byPerson(p.id)) if (existing->career.seasons.size() && !req.includeReturning) continue;
            Cand c{p.id, r.range(0, 1), living ? "family member" : "historical ancestor", ""};
            if (p.royal) { c.score += 0.4f; c.category = "royal ancestor"; }
            if (p.famous) c.score += 0.3f;
            if (p.branch == Branch::Unverified) c.category = "extended family branch";
            if (living) c.score += 0.5f;
            c.reason = strf("%s (%s, %s record, confidence %s).", p.fullName().c_str(), p.birthYear ? std::to_string(p.birthYear).c_str() : "unknown era",
                            branchName(p.branch), confidenceName(p.confidence));
            cands.push_back(c);
        }
        std::sort(cands.begin(), cands.end(), [](const Cand& a, const Cand& b) { return a.score > b.score; });
    }
    auto firstOf = [](const std::string& n) { auto sp = n.find(' '); return sp == std::string::npos ? n : n.substr(0, sp); };
    auto firstTaken = [&](const std::string& n) {
        for (auto& o : out) if (auto* oc = reg.get(o.contestantId)) if (firstOf(oc->name) == firstOf(n)) return true;
        return false;
    };
    // Aim for a mixed cast: at most ~60% family when fictional contestants are allowed.
    int familyQuota = req.includeFictional ? std::max(0, int(req.slots * 0.6f)) : req.slots;
    int famCount = 0;
    std::set<std::string> eraUsed;
    for (auto& c : cands) {
        if ((int)out.size() >= req.slots || famCount >= familyQuota) break;
        const Person* p = tree.person(c.personId);
        std::string era = p->birthYear ? std::to_string(p->birthYear / 25) : "?";
        if (eraUsed.count(era) && cands.size() > (size_t)req.slots * 2 && r.chance(0.5f)) continue; // spread across eras
        Contestant* ct = reg.byPerson(c.personId);
        if (!ct) ct = &reg.create(characterFromPerson(*p, tree, vdna, year));
        if (chosen.count(ct->id)) continue;
        if (firstTaken(ct->name)) continue;   // viewers must be able to tell houseguests apart by first name
        chosen.insert(ct->id); eraUsed.insert(era); famCount++;
        out.push_back({ct->id, c.category, c.reason});
    }
    // 3. Returning players (All-Stars / redemption) from the registry.
    if (req.includeReturning) {
        std::vector<Contestant*> vets;
        for (auto& kv : reg.all) if (!kv.second.career.seasons.empty() && !chosen.count(kv.first)) vets.push_back(&kv.second);
        std::sort(vets.begin(), vets.end(), [](Contestant* a, Contestant* b) {
            auto sc = [](Contestant* c) { return c->career.wins * 5 + c->career.finalist * 2 + c->career.hohWins + c->career.vetoWins + c->career.fanFavoriteVotes * 0.1f; };
            return sc(a) > sc(b);
        });
        int maxVets = req.seasonType == "allstars" ? req.slots : req.slots / 4;
        for (auto* v : vets) {
            if ((int)out.size() >= req.slots || maxVets-- <= 0) break;
            if (excluded.count(v->id) || firstTaken(v->name)) continue;
            std::string cat = v->career.wins ? "previous winner" : v->career.finalist ? "former finalist" : v->career.fanFavoriteVotes ? "fan favorite" : v->career.compWins >= 3 ? "competition beast" : "redemption contestant";
            chosen.insert(v->id);
            out.push_back({v->id, cat, "Returning player with memories of " + std::to_string(v->career.seasons.size()) + " previous simulated season(s)."});
        }
    }
    // 4. Fill remaining slots with original fictional contestants covering missing archetypes.
    std::set<std::string> haveArch;
    for (auto& c : out) if (auto* ct = reg.get(c.contestantId)) haveArch.insert(ct->personality.archetype);
    int guard = 0;
    while ((int)out.size() < req.slots && guard++ < 200) {
        std::string arch;
        for (auto& a : archetypes()) if (!haveArch.count(a)) { arch = a; break; }
        Contestant c = originalFictional(r, arch);
        // Keep names unique within the cast
        bool dup = false;
        auto surname = [](const std::string& n) { auto sp = n.rfind(' '); return sp == std::string::npos ? n : n.substr(sp + 1); };
        for (auto& o : out) { auto& on = reg.get(o.contestantId)->name; if (on == c.name || (guard < 150 && surname(on) == surname(c.name))) dup = true; }
        if (firstTaken(c.name)) dup = true;
        if (dup) continue;
        Contestant& ct = reg.create(c);
        haveArch.insert(ct.personality.archetype);
        chosen.insert(ct.id);
        out.push_back({ct.id, "original fictional contestant", "Fills the '" + ct.personality.archetype + "' role for cast balance."});
    }
    report = strf("Cast %zu houseguests: %d family-tree characters, %zu total. %d living relatives skipped (no owner approval).",
                  out.size(), famCount, out.size(), skippedLiving);
    ZLOG_I("Casting: %s", report.c_str());
    return out;
}

} // namespace zmf
