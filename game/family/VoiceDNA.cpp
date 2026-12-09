#include "VoiceDNA.h"
#include "core/Rng.h"
#include "core/Math.h"
#include <set>
#include "core/Log.h"
#include <queue>
#include <cmath>
#include <algorithm>
#include <cctype>

namespace zmf {

const char* voiceKindName(VoiceKind k) {
    switch (k) {
        case VoiceKind::RecordingAnchor: return "recording_anchor"; case VoiceKind::DesignedAnchor: return "designed_anchor";
        case VoiceKind::IndependentAnchor: return "independent_anchor"; case VoiceKind::Inherited: return "inherited";
        default: return "fictional";
    }
}
static VoiceKind kindFrom(const std::string& s) {
    if (s == "recording_anchor") return VoiceKind::RecordingAnchor;
    if (s == "designed_anchor") return VoiceKind::DesignedAnchor;
    if (s == "independent_anchor") return VoiceKind::IndependentAnchor;
    if (s == "fictional") return VoiceKind::Fictional;
    return VoiceKind::Inherited;
}
static bool isAnchor(VoiceKind k) { return k == VoiceKind::RecordingAnchor || k == VoiceKind::DesignedAnchor || k == VoiceKind::IndependentAnchor; }
static int anchorPriority(VoiceKind k) { return k == VoiceKind::RecordingAnchor ? 3 : k == VoiceKind::DesignedAnchor ? 2 : k == VoiceKind::IndependentAnchor ? 1 : 0; }

Json VoiceProfile::toJson() const {
    Json j = Json::object();
    j["personId"] = personId; j["version"] = version; j["kind"] = voiceKindName(kind); j["anchorCode"] = anchorCode;
    Json inf = Json::array();
    for (auto& i : influences) { Json o; o["anchor"] = i.first; o["weight"] = i.second; inf.push(o); }
    j["influences"] = inf; j["generationDistance"] = generationDistance; j["locked"] = locked;
    j["params"] = params.toJson(); j["note"] = note;
    return j;
}
VoiceProfile VoiceProfile::fromJson(const Json& j) {
    VoiceProfile v;
    v.personId = j.get("personId").str(); v.version = j.get("version").i(1); v.kind = kindFrom(j.get("kind").str());
    v.anchorCode = j.get("anchorCode").str();
    for (auto& i : j.get("influences").items()) v.influences.push_back({i.get("anchor").str(), i.get("weight").f()});
    v.generationDistance = j.get("generationDistance").i(); v.locked = j.get("locked").boolean();
    v.params = VoiceParams::fromJson(j.get("params")); v.note = j.get("note").str();
    return v;
}

Json RecordingAnalysis::toJson() const {
    Json j = Json::object();
    j["durationSec"] = durationSec; j["speechSec"] = speechSec; j["snrDb"] = snrDb; j["pitchMedian"] = pitchMedian;
    j["pitchP10"] = pitchP10; j["pitchP90"] = pitchP90; j["syllableRate"] = syllableRate; j["spectralCentroid"] = spectralCentroid;
    j["breathiness"] = breathiness; j["quality"] = quality; j["segments"] = segments;
    Json is = Json::array(); for (auto& s : issues) is.push(s); j["issues"] = is;
    return j;
}

static float sexPitch(const std::string& sex) { return sex == "M" ? 115.f : sex == "F" ? 205.f : 160.f; }
static float sexFormant(const std::string& sex) { return sex == "M" ? 1.0f : sex == "F" ? 1.16f : 1.08f; }

VoiceParams VoiceDNA::toNormalized(const VoiceParams& v, const std::string& sex) {
    VoiceParams n = v; n.pitchHz = v.pitchHz / sexPitch(sex); n.formantScale = v.formantScale / sexFormant(sex); return n;
}
VoiceParams VoiceDNA::fromNormalized(const VoiceParams& v, const std::string& sex) {
    VoiceParams n = v; n.pitchHz = v.pitchHz * sexPitch(sex); n.formantScale = v.formantScale * sexFormant(sex); return n;
}

// Blend in normalized space so timbre traits transfer across sexes.
static VoiceParams blend(const VoiceParams& a, const VoiceParams& b, float w) {
    auto L = [&](float x, float y) { return x * w + y * (1 - w); };
    VoiceParams r;
    r.pitchHz = L(a.pitchHz, b.pitchHz); r.pitchRange = L(a.pitchRange, b.pitchRange); r.formantScale = L(a.formantScale, b.formantScale);
    r.brightness = L(a.brightness, b.brightness); r.breathiness = L(a.breathiness, b.breathiness); r.rate = L(a.rate, b.rate);
    r.jitter = L(a.jitter, b.jitter); r.shimmer = L(a.shimmer, b.shimmer); r.nasality = L(a.nasality, b.nasality);
    r.vibrato = L(a.vibrato, b.vibrato); r.creak = L(a.creak, b.creak); r.f1Shift = L(a.f1Shift, b.f1Shift); r.f2Shift = L(a.f2Shift, b.f2Shift);
    r.pauseScale = L(a.pauseScale, b.pauseScale); r.emphasis = L(a.emphasis, b.emphasis);
    r.seed = b.seed;
    return r;
}

VoiceParams VoiceDNA::fictionalVoice(uint64_t seed, const std::string& sex) {
    Rng r(seed);
    VoiceParams n;
    n.pitchHz = r.normal(1.f, 0.09f); n.formantScale = r.normal(1.f, 0.04f); n.pitchRange = clampf(r.normal(1.f, 0.18f), 0.5f, 1.6f);
    n.brightness = r.range(0.25f, 0.75f); n.breathiness = r.range(0.04f, 0.35f); n.rate = clampf(r.normal(1.f, 0.08f), 0.8f, 1.25f);
    n.jitter = r.range(0.004f, 0.02f); n.shimmer = r.range(0.02f, 0.07f); n.nasality = r.range(0.03f, 0.3f);
    n.vibrato = r.chance(0.2f) ? r.range(0.1f, 0.5f) : 0.f; n.creak = r.range(0.f, 0.35f);
    n.f1Shift = r.normal(0, 25); n.f2Shift = r.normal(0, 60); n.pauseScale = clampf(r.normal(1.f, 0.12f), 0.7f, 1.4f);
    n.emphasis = r.range(0.3f, 0.85f); n.seed = r.next();
    return fromNormalized(n, sex);
}

VoiceParams VoiceDNA::personalSeed(const FamilyTree& tree, const Person& p) const {
    VoiceParams v = toNormalized(fictionalVoice(hashString(p.id, config.seed), p.sex), p.sex);
    // Regional accent and historical speaking-style variation (stylistic, labelled synthetic).
    std::string place = p.birthPlace;
    for (auto& c : place) c = (char)tolower((unsigned char)c);
    struct Acc { const char* key; float f1, f2, rate, range; };
    static const Acc accents[] = {
        {"england", 15, 90, 1.0f, 1.15f}, {"london", 15, 90, 1.03f, 1.15f}, {"scotland", 30, -40, 1.0f, 1.2f}, {"ireland", 20, 40, 1.05f, 1.25f},
        {"texas", -10, -70, 0.92f, 1.1f}, {"georgia", -10, -60, 0.9f, 1.1f}, {"alabama", -10, -70, 0.9f, 1.1f}, {"louisiana", -5, -50, 0.92f, 1.15f},
        {"new york", 25, 60, 1.1f, 1.1f}, {"boston", 30, 20, 1.08f, 1.0f}, {"germany", 0, 80, 0.97f, 0.85f}, {"france", -15, 120, 1.02f, 1.2f},
        {"italy", 10, 60, 1.08f, 1.35f}, {"sweden", 0, 100, 0.98f, 1.3f}, {"norway", 0, 100, 0.98f, 1.3f}, {"mexico", -5, 60, 1.08f, 1.2f},
        {"canada", 5, 10, 1.0f, 1.0f}, {"california", 0, 30, 1.05f, 1.05f}, {"australia", 30, 120, 1.02f, 1.2f}};
    for (auto& a : accents) if (place.find(a.key) != std::string::npos) { v.f1Shift += a.f1; v.f2Shift += a.f2; v.rate *= a.rate; v.pitchRange *= a.range; break; }
    if (p.birthYear && p.birthYear < 1900) { v.pauseScale *= 1.15f; v.rate *= 0.95f; v.emphasis *= 1.1f; }
    else if (p.birthYear && p.birthYear < 1950) { v.pauseScale *= 1.07f; }
    (void)tree;
    return v;
}

int VoiceDNA::nextAnchorNumber() const {
    int n = 0;
    for (auto& kv : profiles) { int k = 0; if (sscanf(kv.second.anchorCode.c_str(), "VoiceDNA Anchor %d", &k) == 1) n = std::max(n, k); }
    return n + 1;
}

const VoiceProfile* VoiceDNA::profile(const std::string& id) const { auto it = profiles.find(id); return it == profiles.end() ? nullptr : &it->second; }

float VoiceDNA::distance(const VoiceParams& a, const VoiceParams& b) {
    float d = 0;
    auto sq = [&](float x, float w) { d += x * x * w; };
    sq(std::log(a.pitchHz / b.pitchHz), 8.f); sq(a.formantScale - b.formantScale, 20.f); sq(a.brightness - b.brightness, 1.f);
    sq(a.breathiness - b.breathiness, 2.f); sq(a.rate - b.rate, 3.f); sq((a.f2Shift - b.f2Shift) / 100.f, 1.f); sq(a.pitchRange - b.pitchRange, 0.5f);
    return std::sqrt(d);
}

void VoiceDNA::setAnchor(const FamilyTree& tree, const std::string& id, const VoiceParams& p, VoiceKind kind, const std::string& note) {
    const Person* person = tree.person(id);
    VoiceProfile vp;
    auto it = profiles.find(id);
    if (it != profiles.end()) { history.push_back(it->second); vp.version = it->second.version + 1; vp.anchorCode = it->second.anchorCode; }
    vp.personId = id; vp.kind = kind; vp.locked = true; vp.params = p; vp.note = note;
    vp.influences = {{id, 1.f}};
    if (vp.anchorCode.empty()) {
        char b[48]; snprintf(b, sizeof b, "VoiceDNA Anchor %03d", id == tree.rootPerson ? 1 : std::max(2, nextAnchorNumber()));
        vp.anchorCode = b;
    }
    (void)person;
    profiles[id] = vp;
}

std::vector<std::string> VoiceDNA::affectedBy(const FamilyTree& tree, const std::string& anchorId) const {
    std::vector<std::string> out;
    std::map<std::string, int> dist; std::queue<std::string> q; q.push(anchorId); dist[anchorId] = 0;
    while (!q.empty()) {
        auto c = q.front(); q.pop();
        if (dist[c] >= 4) continue;
        for (auto& n : tree.biologicalNeighbors(c)) if (!dist.count(n)) { dist[n] = dist[c] + 1; q.push(n); }
    }
    for (auto& kv : dist) {
        if (kv.first == anchorId) continue;
        auto* p = profile(kv.first);
        if (!p || !p->locked) out.push_back(kv.first);
    }
    return out;
}

int VoiceDNA::regenerate(const FamilyTree& tree) {
    int changed = 0;
    // 1. Root person becomes Anchor 001 (designed) if no anchor exists for them yet.
    if (!tree.rootPerson.empty() && tree.person(tree.rootPerson)) {
        auto it = profiles.find(tree.rootPerson);
        if (it == profiles.end() || !isAnchor(it->second.kind)) {
            const Person* rp = tree.person(tree.rootPerson);
            setAnchor(tree, tree.rootPerson, fromNormalized(personalSeed(tree, *rp), rp->sex), VoiceKind::DesignedAnchor,
                      "Founder anchor (designed). Replace with a recording-based anchor from authorised recordings in the VoiceDNA Laboratory.");
            changed++;
        }
    }
    // 2. Collect anchors (any locked anchor profile).
    std::map<std::string, int> dist;            // person -> distance to nearest anchor
    std::map<std::string, std::vector<std::pair<std::string, int>>> near;  // person -> (anchor, distance) up to 4
    auto anchors = [&] { std::vector<std::string> a; for (auto& kv : profiles) if (isAnchor(kv.second.kind) && tree.person(kv.first)) a.push_back(kv.first); return a; }();
    // Local BFS from an anchor up to radius 4, recording reachability.
    auto spread = [&](const std::string& anchor) {
        std::map<std::string, int> d; std::queue<std::string> q; q.push(anchor); d[anchor] = 0;
        while (!q.empty()) {
            auto c = q.front(); q.pop();
            int dc = d[c];
            auto& lst = near[c];
            bool dup = false;
            for (auto& e : lst) if (e.first == anchor) dup = true;
            if (!dup) lst.push_back({anchor, dc});
            if (!dist.count(c) || dist[c] > dc) dist[c] = dc;
            if (dc >= 4) continue;
            for (auto& n : tree.biologicalNeighbors(c)) if (!d.count(n)) { d[n] = dc + 1; q.push(n); }  // visited set prevents loops
        }
    };
    for (auto& a : anchors) spread(a);
    // 3. Promote independent anchors: anyone beyond 4 generations of every anchor (generation 5 rule),
    //    processed in a deterministic order that walks outward from existing anchors.
    std::vector<std::string> order;
    {
        std::set<std::string> seen;
        std::queue<std::string> q;
        for (auto& a : anchors) { q.push(a); seen.insert(a); }
        while (!q.empty()) {
            auto c = q.front(); q.pop(); order.push_back(c);
            for (auto& n : tree.biologicalNeighbors(c)) if (!seen.count(n)) { seen.insert(n); q.push(n); }
        }
        for (auto& kv : tree.people()) if (!seen.count(kv.first)) order.push_back(kv.first);  // disconnected branches
    }
    for (auto& id : order) {
        if (dist.count(id) && dist[id] <= 4) continue;
        const Person* p = tree.person(id);
        auto it = profiles.find(id);
        if (it != profiles.end() && it->second.locked) { spread(id); continue; }
        VoiceProfile vp;
        if (it != profiles.end()) { if (it->second.kind != VoiceKind::IndependentAnchor) history.push_back(it->second); vp = it->second; }
        bool fresh = it == profiles.end() || it->second.kind != VoiceKind::IndependentAnchor;
        vp.personId = id; vp.kind = VoiceKind::IndependentAnchor; vp.locked = false;
        vp.params = fromNormalized(personalSeed(tree, *p), p->sex);
        vp.influences = {{id, 1.f}}; vp.generationDistance = 0;
        if (vp.anchorCode.empty()) { char b[48]; snprintf(b, sizeof b, "VoiceDNA Anchor %03d", std::max(2, nextAnchorNumber())); vp.anchorCode = b; }
        if (fresh) { vp.version = it == profiles.end() ? 1 : it->second.version + 1; changed++; }
        vp.note = "Independent synthetic anchor (generation-5 rule). Synthetic design, not a reconstruction.";
        profiles[id] = vp;
        spread(id);
    }
    // 4. Inherited voices for everyone else.
    for (auto& kv : tree.people()) {
        const std::string& id = kv.first;
        const Person& p = kv.second;
        auto it = profiles.find(id);
        if (it != profiles.end() && (it->second.locked || isAnchor(it->second.kind))) continue;
        auto lst = near[id];
        // Conflict resolution: higher priority anchors first, then nearest, then lowest id.
        std::sort(lst.begin(), lst.end(), [&](auto& a, auto& b) {
            int pa = anchorPriority(profiles[a.first].kind), pb = anchorPriority(profiles[b.first].kind);
            if (a.second != b.second) return a.second < b.second;
            if (pa != pb) return pa > pb;
            return a.first < b.first;
        });
        // Automatic independent anchors only cover people beyond the reach of owner-defined
        // (recorded/designed) anchors; they never override them.
        bool haveOwnerAnchor = false;
        for (auto& e : lst) if (profiles[e.first].kind != VoiceKind::IndependentAnchor) haveOwnerAnchor = true;
        if (haveOwnerAnchor) lst.erase(std::remove_if(lst.begin(), lst.end(), [&](auto& e) { return profiles[e.first].kind == VoiceKind::IndependentAnchor; }), lst.end());
        if (lst.empty()) continue;
        size_t use = config.bothParentalBranches ? std::min<size_t>(2, lst.size()) : 1;
        VoiceParams anchorMix; float total = 0; std::vector<std::pair<std::string, float>> infl;
        int dmin = lst[0].second;
        for (size_t k = 0; k < use; k++) {
            const auto& a = lst[k];
            float inf = config.influence[std::min(5, a.second)];
            if (inf <= 0) continue;
            const Person* ap = tree.person(a.first);
            VoiceParams an = toNormalized(profiles[a.first].params, ap ? ap->sex : "U");
            anchorMix = total == 0 ? an : blend(an, anchorMix, inf / (total + inf));
            total += inf;
            infl.push_back({a.first, inf});
        }
        float strength = config.influence[std::min(5, dmin)];
        VoiceParams personal = personalSeed(tree, p);
        VoiceParams finalN = total > 0 ? blend(anchorMix, personal, strength) : personal;
        VoiceParams finalV = fromNormalized(finalN, p.sex);
        finalV.seed = hashString(id, config.seed);
        VoiceProfile vp;
        if (it != profiles.end()) vp = it->second;
        bool differs = it == profiles.end() || distance(vp.params, finalV) > 1e-4f;
        if (differs && it != profiles.end()) { history.push_back(vp); vp.version++; }
        vp.personId = id; vp.kind = VoiceKind::Inherited; vp.params = finalV; vp.influences = infl; vp.generationDistance = dmin;
        vp.note = strf("Inherited synthetic design: %.0f%% artistic anchor influence at %d generation(s).", strength * 100, dmin);
        profiles[id] = vp;
        if (differs) changed++;
    }
    // 5. Sibling distinctness: nudge near-identical sibling voices apart deterministically.
    for (auto& kv : tree.people()) {
        auto& a = profiles[kv.first];
        if (a.locked) continue;
        for (auto& s : tree.siblings(kv.first)) {
            if (s <= kv.first) continue;
            auto& b = profiles[s];
            if (b.locked) continue;
            if (distance(a.params, b.params) < config.minSiblingDistance) {
                Rng r(hashString(s, 99));
                b.params.pitchHz *= 1.f + (r.chance(0.5f) ? 0.09f : -0.09f);
                b.params.rate *= 1.f + r.range(-0.06f, 0.06f);
                b.params.brightness = clampf(b.params.brightness + r.range(-0.15f, 0.15f), 0.1f, 0.9f);
            }
        }
    }
    ZLOG_I("VoiceDNA: %zu profiles (%d changed), %zu archived versions", profiles.size(), changed, history.size());
    return changed;
}

Json VoiceDNA::toJson() const {
    Json j = Json::object();
    Json p = Json::array(); for (auto& kv : profiles) p.push(kv.second.toJson()); j["profiles"] = p;
    Json h = Json::array(); for (auto& v : history) h.push(v.toJson()); j["history"] = h;
    return j;
}
void VoiceDNA::fromJson(const Json& j) {
    profiles.clear(); history.clear();
    for (auto& p : j.get("profiles").items()) { auto v = VoiceProfile::fromJson(p); profiles[v.personId] = v; }
    for (auto& p : j.get("history").items()) history.push_back(VoiceProfile::fromJson(p));
}

// ---------------------------------------------------------------- Recording analysis
RecordingAnalysis VoiceDNA::analyze(const std::vector<float>& x) {
    RecordingAnalysis a;
    const int SR = AUDIO_RATE, FR = SR / 50; // 20 ms frames
    a.durationSec = x.size() / float(SR);
    if (x.size() < (size_t)SR) { a.issues.push_back("recording shorter than 1 second"); return a; }
    std::vector<float> energy;
    for (size_t i = 0; i + FR <= x.size(); i += FR) {
        double s = 0; for (int k = 0; k < FR; k++) s += x[i + k] * x[i + k];
        energy.push_back((float)std::sqrt(s / FR));
    }
    std::vector<float> sorted = energy; std::sort(sorted.begin(), sorted.end());
    float noise = std::max(1e-5f, sorted[sorted.size() / 10]), loud = std::max(1e-5f, sorted[sorted.size() * 95 / 100]);
    a.snrDb = 20 * std::log10(loud / noise);
    float gate = noise * 3.f + (loud - noise) * 0.08f;
    // Silence removal + reference segmentation
    std::vector<bool> speech(energy.size());
    for (size_t i = 0; i < energy.size(); i++) speech[i] = energy[i] > gate;
    int speechFrames = 0, segs = 0; bool in = false;
    for (bool s : speech) { if (s) { speechFrames++; if (!in) segs++; } in = s; }
    a.speechSec = speechFrames * 0.02f; a.segments = segs;
    // Pitch by autocorrelation on voiced frames
    std::vector<float> pitches; double centroidSum = 0; int centroidN = 0; double hnrSum = 0;
    int W = SR / 25;
    for (size_t f = 0; f < speech.size(); f++) {
        if (!speech[f]) continue;
        size_t s0 = f * FR;
        if (s0 + W + SR / 60 >= x.size()) break;
        int minLag = SR / 400, maxLag = SR / 60;
        double e0 = 0; for (int k = 0; k < W; k++) e0 += x[s0 + k] * x[s0 + k];
        if (e0 < 1e-8) continue;
        double best = 0; int bestLag = 0;
        for (int lag = minLag; lag <= maxLag; lag++) {
            double c = 0, e1 = 0;
            for (int k = 0; k < W; k++) { c += x[s0 + k] * x[s0 + k + lag]; e1 += x[s0 + k + lag] * x[s0 + k + lag]; }
            double r = c / std::sqrt(e0 * e1 + 1e-12);
            if (r > best) { best = r; bestLag = lag; }
        }
        if (best > 0.55 && bestLag) pitches.push_back(float(SR) / bestLag);
        hnrSum += best;
        int zc = 0; for (int k = 1; k < W; k++) if ((x[s0 + k] >= 0) != (x[s0 + k - 1] >= 0)) zc++;
        centroidSum += zc * SR / (2.0 * W); centroidN++;
    }
    if (pitches.size() > 5) {
        std::sort(pitches.begin(), pitches.end());
        a.pitchMedian = pitches[pitches.size() / 2]; a.pitchP10 = pitches[pitches.size() / 10]; a.pitchP90 = pitches[pitches.size() * 9 / 10];
    } else a.issues.push_back("not enough voiced speech to estimate pitch");
    a.spectralCentroid = centroidN ? float(centroidSum / centroidN) : 0;
    a.breathiness = centroidN ? clampf(1.f - float(hnrSum / centroidN), 0, 1) : 0;
    // Syllable rate: peaks in smoothed energy envelope during speech
    int peaks = 0;
    for (size_t i = 2; i + 2 < energy.size(); i++)
        if (speech[i] && energy[i] > energy[i - 1] && energy[i] >= energy[i + 1] && energy[i] > energy[i - 2] && energy[i] > gate * 1.5f) peaks++;
    a.syllableRate = a.speechSec > 0 ? peaks / a.speechSec : 0;
    if (a.snrDb < 15) a.issues.push_back("high background noise");
    if (a.speechSec < 10) a.issues.push_back("less than 10 s of speech: add more recordings for a stabler profile");
    float clipFrac = 0; for (float v : x) if (std::fabs(v) > 0.98f) clipFrac += 1; clipFrac /= x.size();
    if (clipFrac > 0.001f) a.issues.push_back("clipping detected");
    a.quality = saturate((a.snrDb - 10) / 30.f) * 0.5f + saturate(a.speechSec / 60.f) * 0.4f + (pitches.size() > 20 ? 0.1f : 0.f);
    if (clipFrac > 0.001f) a.quality *= 0.7f;
    return a;
}

VoiceParams VoiceDNA::deriveFromRecording(const RecordingAnalysis& a, const std::string& sex) {
    VoiceParams v = fictionalVoice(hashString(strf("%f", a.pitchMedian)), sex);
    if (a.pitchMedian > 50) {
        v.pitchHz = a.pitchMedian;
        float spread = (a.pitchP90 - a.pitchP10) / std::max(1.f, a.pitchMedian);
        v.pitchRange = clampf(spread / 0.35f, 0.5f, 1.8f);
    }
    if (a.syllableRate > 1) v.rate = clampf(a.syllableRate / 4.5f, 0.75f, 1.35f);
    if (a.spectralCentroid > 0) v.brightness = clampf((a.spectralCentroid - 800.f) / 2400.f, 0.1f, 0.9f);
    v.breathiness = clampf(a.breathiness * 0.8f, 0.03f, 0.5f);
    return v;
}

} // namespace zmf
