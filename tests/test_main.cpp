// WorldFamilyTree RTV - automated tests (no external framework).
// Usage: zmf_tests <repo root> [--quick]   (quick skips the full-season run)
#include "core/Json.h"
#include "core/Log.h"
#include "core/Rng.h"
#include "platform/Platform.h"
#include "audio/SpeechSynth.h"
#include "audio/Music.h"
#include "house/House.h"
#include "family/FamilyTree.h"
#include "family/VoiceDNA.h"
#include "cast/Casting.h"
#include "sim/World.h"
#include "sim/Season.h"
#include "net/Database.h"
#include <cmath>
#include <cstdio>
#include <functional>
#include <set>
#include <string>
#include <vector>

using namespace zmf;

static int g_fail = 0, g_pass = 0;
static std::string g_root;
#define CHECK(cond) do { if (!(cond)) { printf("    FAIL %s:%d  %s\n", __FILE__, __LINE__, #cond); g_fail++; return; } } while (0)
#define CHECK_MSG(cond, msg) do { if (!(cond)) { printf("    FAIL %s:%d  %s (%s)\n", __FILE__, __LINE__, #cond, std::string(msg).c_str()); g_fail++; return; } } while (0)

struct Test { const char* name; std::function<void()> fn; bool slow; };
static std::vector<Test>& tests() { static std::vector<Test> t; return t; }
struct Reg { Reg(const char* n, std::function<void()> f, bool slow = false) { tests().push_back({n, f, slow}); } };
#define TEST(name) static void name(); static Reg reg_##name(#name, name); static void name()
#define SLOW_TEST(name) static void name(); static Reg reg_##name(#name, name, true); static void name()

static std::string tmpDir(const std::string& n) {
    std::string d = joinPath(joinPath(g_root, "build/test-tmp"), n);
    makeDirs(d);
    for (auto& f : listDir(d)) removeFile(joinPath(d, f));
    return d;
}

static bool loadDemo(FamilyTree& tree) {
    std::string g, rep;
    return readFile(joinPath(g_root, "data/sample/demo_family.ged"), g) && tree.importGedcom(g, rep);
}
static bool loadHouse(HouseDef& hd) {
    std::string hj, err;
    return readFile(joinPath(g_root, "data/houses/generations_house.json"), hj) && HouseDef::fromJson(Json::parse(hj), hd, err);
}

// ---------------------------------------------------------------- core
TEST(json_roundtrip) {
    Json j = Json::parse(R"({"a":1.5,"b":[1,2,"x"],"c":{"d":true,"e":null},"s":"quote \" and é"})");
    CHECK(j.get("a").num() == 1.5);
    CHECK(j.get("b").size() == 3);
    CHECK(j.get("c").get("d").boolean());
    Json k = Json::parse(j.dump());
    CHECK(k.dump() == j.dump());
    CHECK(k.get("s").str() == "quote \" and \xc3\xa9");
}

TEST(rng_deterministic) {
    Rng a(42), b(42);
    for (int i = 0; i < 100; i++) CHECK(a.next() == b.next());
}

TEST(sha256_vectors) {
    CHECK(sha256Hex("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(sha256Hex("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(randomToken(24).size() == 48);
    CHECK(randomToken(24) != randomToken(24));
}

// ---------------------------------------------------------------- genealogy
TEST(gedcom_import_labels) {
    FamilyTree t;
    CHECK(loadDemo(t));
    CHECK(t.people().size() == 32);
    int living = 0, fictional = 0, unverified = 0;
    for (auto& kv : t.people()) {
        if (kv.second.living(2026)) living++;
        if (kv.second.branch == Branch::Fictional) fictional++;
        if (kv.second.confidence == Confidence::Unverified) unverified++;
        CHECK(kv.first.rfind("WFT-", 0) == 0);   // permanent character id
    }
    CHECK(living == 8);
    CHECK(fictional == 3);
    CHECK(unverified >= 2);
}

TEST(gedcom_roundtrip_keeps_ids_and_people) {
    FamilyTree t; CHECK(loadDemo(t));
    std::string out = t.exportGedcom(), rep;
    CHECK(out.find("0 HEAD") == 0);
    CHECK(out.find("0 TRLR") != std::string::npos);
    FamilyTree u; CHECK(u.importGedcom(out, rep));
    CHECK(u.people().size() == t.people().size());
    for (auto& kv : t.people()) { const Person* p = u.person(kv.first); CHECK_MSG(p && p->fullName() == kv.second.fullName(), kv.first); }
}

TEST(gedcom_export_has_no_simulated_events) {
    FamilyTree t; CHECK(loadDemo(t));
    std::string out = t.exportGedcom();
    for (const char* w : {"HOH", "evict", "Head of Household", "veto", "houseguest", "Big Brother"}) CHECK_MSG(out.find(w) == std::string::npos, w);
}

TEST(voicedna_generation_influence) {
    // Six-generation direct line: anchor at the top; influence must be 100/80/60/40/20/0 %.
    std::string g = "0 HEAD\n1 CHAR UTF-8\n";
    for (int i = 0; i < 7; i++) g += strf("0 @I%d@ INDI\n1 NAME Gen%d /Line/\n1 SEX %s\n1 BIRT\n2 DATE %d\n1 DEAT\n2 DATE %d\n", i, i, i % 2 ? "F" : "M", 1700 + i * 25, 1760 + i * 25);
    for (int i = 0; i < 6; i++) g += strf("0 @F%d@ FAM\n1 %s @I%d@\n1 CHIL @I%d@\n", i, i % 2 ? "WIFE" : "HUSB", i, i + 1);
    g += "0 TRLR\n";
    FamilyTree t; std::string rep;
    CHECK(t.importGedcom(g, rep));
    std::vector<std::string> ids;
    for (int i = 0; i < 7; i++) { for (auto& kv : t.people()) if (kv.second.given == strf("Gen%d", i)) ids.push_back(kv.first); }
    CHECK(ids.size() == 7);
    VoiceDNA v;
    v.config.bothParentalBranches = false;
    v.regenerate(t);
    VoiceParams anchor; anchor.pitchHz = 110; anchor.formantScale = 1.0f;
    v.setAnchor(t, ids[0], anchor, VoiceKind::DesignedAnchor, "test anchor");
    v.regenerate(t);
    const float expect[] = {1.0f, 0.8f, 0.6f, 0.4f, 0.2f, 0.0f};
    for (int d = 1; d <= 4; d++) {
        const VoiceProfile* p = v.profile(ids[d]);
        CHECK(p);
        CHECK_MSG(p->generationDistance == d, strf("gen %d distance %d", d, p->generationDistance));
        float w = p->influences.empty() ? 0.f : p->influences[0].second;
        CHECK_MSG(std::fabs(w - expect[d]) < 1e-4f, strf("gen %d weight %.2f", d, w));
    }
    // Generation 5 is independent (0% influence): it becomes its own anchor, which in turn
    // passes 80% influence to its child (recursive anchors).
    const VoiceProfile* g5 = v.profile(ids[5]);
    CHECK(g5 && g5->kind == VoiceKind::IndependentAnchor);
    const VoiceProfile* g6 = v.profile(ids[6]);
    CHECK(g6 && g6->generationDistance == 1 && !g6->influences.empty() && g6->influences[0].first == ids[5]);
    CHECK(std::fabs(g6->influences[0].second - 0.8f) < 1e-4f);
}

TEST(voicedna_anchor_change_versions_descendants) {
    FamilyTree t; CHECK(loadDemo(t));
    VoiceDNA v; v.regenerate(t);
    std::string anchor;
    for (auto& kv : t.people()) if (kv.second.given == "Edmund") anchor = kv.first;
    CHECK(!anchor.empty());
    auto affected = v.affectedBy(t, anchor);
    CHECK(!affected.empty());
    VoiceParams vp; vp.pitchHz = 95;
    v.setAnchor(t, anchor, vp, VoiceKind::DesignedAnchor, "deeper");
    int changed = v.regenerate(t);
    CHECK(changed > 0);
    const VoiceProfile* p = v.profile(affected[0]);
    CHECK(p && p->version >= 2);   // old version archived, new version recorded
}

// ---------------------------------------------------------------- casting
TEST(casting_skips_living_without_approval) {
    FamilyTree t; CHECK(loadDemo(t));
    VoiceDNA v; v.regenerate(t);
    ContestantRegistry reg; std::string rep;
    CastingRequest rq; rq.slots = 16; rq.seed = 3;
    auto out = CastingDirector().cast(rq, t, v, reg, 2026, rep);
    CHECK(out.size() == 16);
    std::set<std::string> firsts;
    for (auto& c : out) {
        Contestant* ct = reg.get(c.contestantId);
        CHECK(ct);
        CHECK(!ct->sourceLabel.empty());       // every houseguest carries a transparency label
        if (!ct->personId.empty()) { const Person* p = t.person(ct->personId); CHECK(p); CHECK_MSG(!p->living(2026) || p->castApproved, p->fullName()); }
        std::string first = ct->name.substr(0, ct->name.find(' '));
        CHECK_MSG(firsts.insert(first).second, "duplicate first name " + first);
    }
}

TEST(casting_living_with_approval_allowed) {
    FamilyTree t; CHECK(loadDemo(t));
    std::string pid;
    for (auto& kv : t.people()) if (kv.second.living(2026)) { pid = kv.first; kv.second.castApproved = true; break; }
    CHECK(!pid.empty());
    VoiceDNA v; v.regenerate(t);
    ContestantRegistry reg; std::string rep;
    CastingRequest rq; rq.slots = 12; rq.seed = 9; rq.locked = {pid};
    auto out = CastingDirector().cast(rq, t, v, reg, 2026, rep);
    bool found = false;
    for (auto& c : out) if (auto* ct = reg.get(c.contestantId)) if (ct->personId == pid) found = true;
    CHECK(found);
}

// ---------------------------------------------------------------- house & navigation
TEST(house_validates_and_rooms_reachable) {
    HouseDef hd; CHECK(loadHouse(hd));
    NavGrid nav; nav.build(hd);
    HouseValidation v = validateHouse(hd, nav);
    std::string errs; for (auto& e : v.errors) errs += e + "; ";
    CHECK_MSG(v.ok, errs);
    CHECK(hd.rooms.size() >= 15);
}

// ---------------------------------------------------------------- audio
TEST(speech_synth_produces_audio_and_visemes) {
    FormantSynth s;
    SpeechRequest rq; rq.text = "Welcome to the house, everyone.";
    auto clip = s.synthesize(rq);
    CHECK(clip && clip->samples.size() > AUDIO_RATE / 2);
    CHECK(!clip->visemes.empty());
    float rms = clip->rms(0, clip->samples.size());
    CHECK(rms > 0.01f && rms < 0.9f);
}

TEST(music_generator_is_original_and_bounded) {
    auto m = generateMusic(MusicMood::Theme, 4.0, 11);
    CHECK(m.size() == size_t(4.0 * AUDIO_RATE));
    float peak = 0; for (float x : m) peak = std::max(peak, std::fabs(x));
    CHECK(peak > 0.05f && peak <= 1.0f);
    auto m2 = generateMusic(MusicMood::Theme, 4.0, 11);
    CHECK(m == m2);   // deterministic from the seed
}

// ---------------------------------------------------------------- database
TEST(database_checkpoints_devices_votes) {
    std::string d = tmpDir("db");
    Database db; std::string err;
    CHECK(db.open(joinPath(d, "t.db"), err));
    int sid = db.createSeason("Test", Json::object(), Json::object(), Json::array());
    CHECK(sid > 0);
    for (int i = 0; i < 20; i++) CHECK(db.saveCheckpoint(sid, i * 10.0, strf("{\"n\":%d}", i), 12));
    int s2; double st; std::string state;
    CHECK(db.latestCheckpoint(s2, st, state));
    CHECK(s2 == sid && st == 190.0 && Json::parse(state).get("n").i() == 19);
    DeviceRecord dev; dev.id = "DEV-1"; dev.name = "phone"; dev.tokenHash = sha256Hex("secret-token-123456"); dev.paired = dev.lastSeen = unixTime();
    CHECK(db.addDevice(dev));
    DeviceRecord out;
    CHECK(db.touchDevice(sha256Hex("secret-token-123456"), &out));
    CHECK(!db.touchDevice(sha256Hex("wrong"), &out));
    // One fan vote per device per season: a second vote replaces the first.
    CHECK(db.castFanVote(sid, "DEV-1", 3));
    CHECK(db.castFanVote(sid, "DEV-1", 5));
    auto votes = db.fanVotes(sid);
    int total = 0; for (auto& v : votes) total += v.second;
    CHECK(total == 1);
    CHECK(db.revokeDevice("DEV-1"));
    CHECK(!db.touchDevice(sha256Hex("secret-token-123456"), &out));
}

// ---------------------------------------------------------------- simulation
struct Sim {
    FamilyTree tree; VoiceDNA voices; ContestantRegistry reg; HouseDef house;
    World w; std::unique_ptr<Season> season;
    bool init(int slots, uint64_t seed) {
        if (!loadDemo(tree) || !loadHouse(house)) return false;
        voices.regenerate(tree);
        std::string rep, err;
        CastingRequest rq; rq.slots = slots; rq.seed = seed;
        std::vector<Contestant> cast;
        for (auto& c : CastingDirector().cast(rq, tree, voices, reg, 2026, rep)) cast.push_back(*reg.get(c.contestantId));
        WorldConfig cfg; cfg.synthesizeSpeech = false; cfg.seed = seed;
        if (!w.init(house, Theme::defaultTheme(), cast, cfg, err)) return false;
        SeasonConfig sc; sc.seed = seed;
        season = std::make_unique<Season>(w, sc);
        w.season = season.get();
        season->start();
        return true;
    }
    void run(double maxDays) { while (season->phase() != Phase::Complete && w.time < maxDays * 86400) w.update(0.25); }
};

TEST(first_day_conversations_are_generated) {
    Sim s; CHECK(s.init(10, 21));
    s.run(1.2);
    CHECK(s.w.transcript.size() > 50);
    std::set<std::string> distinct;
    for (auto& l : s.w.transcript) distinct.insert(l.text);
    CHECK(distinct.size() > s.w.transcript.size() / 4);   // not a loop of canned lines
    CHECK(s.season->week >= 1);
    CHECK(s.season->hoh >= 0);                            // an HOH was crowned by competition
}

TEST(no_omniscience_private_knowledge) {
    Sim s; CHECK(s.init(10, 33));
    s.run(4);
    // Knowledge differs between houseguests: nobody automatically knows everything.
    std::set<size_t> sizes;
    for (auto& h : s.w.hgs) sizes.insert(h.knowledge.size());
    CHECK(sizes.size() > 1);
    // For every alliance, at least one active non-member does not know it exists.
    for (auto& a : s.w.alliances) {
        bool someoneUnaware = false;
        for (auto& h : s.w.hgs) {
            if (!h.active || a.has(h.idx)) continue;
            Fact f; f.type = FactType::AllianceExists; f.a = a.members.empty() ? -1 : a.members[0]; f.c = a.id;
            bool knows = false;
            for (auto& k : h.knowledge) if (k.type == FactType::AllianceExists && k.c == a.id) knows = true;
            if (!knows) someoneUnaware = true;
        }
        CHECK_MSG(someoneUnaware, a.name);
    }
}

TEST(simulation_is_deterministic_for_seed) {
    Sim a, b; CHECK(a.init(8, 77)); CHECK(b.init(8, 77));
    a.run(1.0); b.run(1.0);
    CHECK(a.w.events.size() == b.w.events.size());
    CHECK(a.season->hoh == b.season->hoh);
}

TEST(checkpoint_save_load_restores_state) {
    Sim a; CHECK(a.init(10, 55));
    a.run(2.5);
    Json st = a.w.saveState();
    Sim b; CHECK(b.init(10, 55));
    std::string err;
    CHECK_MSG(b.w.loadState(Json::parse(st.dump()), err), err);
    CHECK(std::fabs(b.w.time - a.w.time) < 1e-6);
    CHECK(b.season->phase() == a.season->phase() || b.season->phase() != Phase::MoveIn);
    CHECK(b.season->hoh == a.season->hoh);
    CHECK(b.w.events.size() == a.w.events.size());
    CHECK(b.w.hgs[0].memories.size() == a.w.hgs[0].memories.size());
    b.run(3.0);   // keeps running after restore
    CHECK(b.w.time > a.w.time);
}

static uint64_t seasonSeed() { const char* e = getenv("ZMF_TEST_SEED"); return e ? strtoull(e, nullptr, 10) : 5; }
SLOW_TEST(full_season_rules) {
    Sim s; CHECK(s.init(12, seasonSeed()));
    s.run(120);
    auto& S = *s.season;
    CHECK_MSG(S.phase() == Phase::Complete || S.phase() == Phase::Reunion, phaseName(S.phase()));
    CHECK(S.winner >= 0 && S.runnerUp >= 0 && S.winner != S.runnerUp);
    CHECK((int)S.juryVotes.size() == (int)S.jury.size());
    int votesForWinner = 0; for (auto& v : S.juryVotes) if (v.second == S.winner) votesForWinner++;
    CHECK(votesForWinner * 2 > (int)S.juryVotes.size());     // majority of the jury
    std::set<int> evicted;
    for (auto& wk : S.history) {
        CHECK(wk.hoh >= 0);
        if (wk.evicted >= 0) {
            // A houseguest can only be evicted twice if the secret-room twist brought them back.
            bool again = !evicted.insert(wk.evicted).second;
            CHECK_MSG(!again || S.twistLog.find("secret") != std::string::npos || S.twistLog.find("Secret") != std::string::npos,
                      s.w.hgs[wk.evicted].first + " evicted twice; twists: " + S.twistLog);
            CHECK(wk.evicted != wk.hoh);
        }
        for (size_t k = 0; k < wk.votes.size(); k++) {
            auto& v = wk.votes[k];
            // The HOH only votes to break a tie (or as the sole final-three vote): always the last vote.
            if (v.first == wk.hoh) CHECK(k + 1 == wk.votes.size());
            CHECK(v.second != v.first);
        }
    }
    // Every houseguest except the winner has a placement.
    std::set<int> places;
    std::string pl; for (auto& h : s.w.hgs) pl += strf("%s=%d ", h.first.c_str(), h.placement);
    for (auto& h : s.w.hgs) { if (h.idx == S.winner) continue; CHECK_MSG(h.placement >= 2, pl); CHECK_MSG(places.insert(h.placement).second, pl + " | " + S.twistLog); }
    // Without real viewer votes there is no fan favourite (audience results are never invented).
    CHECK(S.americasFavorite == -1);
}

int main(int argc, char** argv) {
    g_root = argc > 1 ? argv[1] : ".";
    bool quick = false;
    for (int i = 2; i < argc; i++) if (std::string(argv[i]) == "--quick") quick = true;
    logSetLevel(LogLevel::Warn);
    double t0 = nowSeconds();
    for (auto& t : tests()) {
        if (quick && t.slow) { printf("SKIP %s (slow)\n", t.name); continue; }
        int before = g_fail;
        double s = nowSeconds();
        t.fn();
        if (g_fail == before) { g_pass++; printf("PASS %-45s %6.2fs\n", t.name, nowSeconds() - s); }
        else printf("FAIL %s\n", t.name);
    }
    printf("\n%d passed, %d failed (%.1fs)\n", g_pass, g_fail, nowSeconds() - t0);
    return g_fail ? 1 : 0;
}
