#include "Episodes.h"
#include "audio/Music.h"
#include "audio/SpeechSynth.h"
#include "core/Log.h"
#include "render/Image.h"
#include <algorithm>
#include <cmath>
#include <set>
#include <sstream>

namespace zmf {

Json EpisodeRecord::toJson() const {
    Json j = Json::object();
    j["id"] = id; j["title"] = title; j["summary"] = summary; j["kind"] = kind; j["file"] = file; j["thumbnail"] = thumbnail; j["subtitles"] = subtitles;
    j["status"] = status; j["season"] = season; j["number"] = number; j["duration"] = duration; j["created"] = created;
    j["simStart"] = simStart; j["simEnd"] = simEnd; j["footageScenes"] = scenesWithFootage; j["reconstructedScenes"] = reconstructedScenes; j["published"] = published;
    Json h = Json::array(); for (auto& s : highlights) h.push(s); j["highlights"] = h;
    return j;
}
EpisodeRecord EpisodeRecord::fromJson(const Json& j) {
    EpisodeRecord r;
    r.id = j.get("id").str(); r.title = j.get("title").str(); r.summary = j.get("summary").str(); r.kind = j.get("kind").str(); r.file = j.get("file").str();
    r.thumbnail = j.get("thumbnail").str(); r.subtitles = j.get("subtitles").str(); r.status = j.get("status").str(); r.season = j.get("season").i(1); r.number = j.get("number").i(1);
    r.duration = j.get("duration").num(); r.created = j.get("created").num(); r.simStart = j.get("simStart").num(); r.simEnd = j.get("simEnd").num();
    r.scenesWithFootage = j.get("footageScenes").i(); r.reconstructedScenes = j.get("reconstructedScenes").i(); r.published = j.get("published").boolean();
    for (auto& h : j.get("highlights").items()) r.highlights.push_back(h.str());
    return r;
}

// ---------------------------------------------------------------- DVR index
std::vector<DvrSession> DvrSession::scan(const std::string& root) {
    std::vector<DvrSession> out;
    for (auto& name : listDir(root)) {
        std::string dir = joinPath(root, name);
        std::string idx, tl;
        if (!readFile(joinPath(dir, "index.csv"), idx) || !readFile(joinPath(dir, "timeline.csv"), tl)) continue;
        DvrSession s; s.dir = dir;
        std::istringstream a(idx); std::string line;
        while (std::getline(a, line)) {
            std::vector<std::string> f; std::stringstream ls(line); std::string x;
            while (std::getline(ls, x, ',')) f.push_back(x);
            if (f.size() < 3) continue;
            std::string file = f[0]; size_t sl = file.find_last_of("/\\"); if (sl != std::string::npos) file = file.substr(sl + 1);
            s.segments.push_back({joinPath(dir, file), atof(f[1].c_str()), atof(f[2].c_str())});
        }
        std::istringstream b(tl);
        while (std::getline(b, line)) {
            DvrSample d; if (sscanf(line.c_str(), "%lf,%lf,%f,%d", &d.streamT, &d.simT, &d.scale, &d.camera) == 4) s.timeline.push_back(d);
        }
        if (!s.segments.empty() && !s.timeline.empty()) out.push_back(s);
    }
    return out;
}

double DvrSession::streamTimeFor(double simT) const {
    if (timeline.empty() || segments.empty()) return -1;
    double recordedEnd = segments.back().end;
    for (size_t i = 1; i < timeline.size(); i++) {
        const DvrSample &a = timeline[i - 1], &b = timeline[i];
        if (simT >= a.simT && simT <= b.simT && b.streamT - a.streamT < 5) {
            double k = b.simT > a.simT ? (simT - a.simT) / (b.simT - a.simT) : 0;
            double st = a.streamT + k * (b.streamT - a.streamT);
            return st <= recordedEnd ? st : -1;
        }
    }
    return -1;
}

// ---------------------------------------------------------------- outline
static void sceneWindow(const GameEvent& e, double& pre, double& post) {
    pre = 40; post = 8;
    if (e.type == "nomination") { pre = 150; post = 10; }
    else if (e.type == "eviction") { pre = 200; post = 25; }
    else if (e.type == "veto_used" || e.type == "veto_not_used") { pre = 90; post = 10; }
    else if (e.type == "renomination") { pre = 20; post = 10; }
    else if (e.type == "hoh_win" || e.type == "veto_win") { pre = 90; post = 20; }
    else if (e.type == "competition_start" || e.type == "finale_start") { pre = 5; post = 60; }
    else if (e.type == "diary") { pre = 2; post = 35; }
    else if (e.type == "winner") { pre = 120; post = 30; }
    else if (e.type == "move_in") { pre = 60; post = 20; }
    else if (e.type == "argument" || e.type == "alliance" || e.type == "betrayal_discovered" || e.type == "reconcile") { pre = 45; post = 10; }
}

std::vector<EpisodeScene> EpisodeProducer::outline(const EpisodeInput& in, const std::vector<DvrSession>& dvr, std::string& title, std::string& summary) const {
    static const std::set<std::string> skip = {"cooking", "exercise", "swim", "veto_players", "vote", "overheard", "strategy", "introduction", "joke_minor"};
    std::vector<const GameEvent*> cands;
    for (auto& e : in.events) {
        if (e.time < in.simStart || e.time > in.simEnd || skip.count(e.type)) continue;
        if (e.importance < 0.45f) continue;
        cands.push_back(&e);
    }
    // Rank by importance, then keep chronological order within the time budget.
    std::vector<EpisodeScene> scenes;
    for (auto* e : cands) {
        double pre, post; sceneWindow(*e, pre, post);
        EpisodeScene s; s.simStart = e->time - pre; s.simEnd = e->time + post; s.title = e->text; s.room = e->room; s.type = e->type;
        s.eventIds.push_back(e->id); s.importance = e->importance;
        if (e->type == "diary") s.importance = std::max(s.importance, 0.55f);
        scenes.push_back(s);
    }
    // merge overlaps
    std::sort(scenes.begin(), scenes.end(), [](const EpisodeScene& a, const EpisodeScene& b) { return a.simStart < b.simStart; });
    std::vector<EpisodeScene> merged;
    for (auto& s : scenes) {
        if (!merged.empty() && s.simStart <= merged.back().simEnd + 5 && s.simEnd - merged.back().simStart < 420) {
            EpisodeScene& m = merged.back();
            m.simEnd = std::max(m.simEnd, s.simEnd);
            m.eventIds.insert(m.eventIds.end(), s.eventIds.begin(), s.eventIds.end());
            if (s.importance > m.importance) { m.importance = s.importance; m.title = s.title; m.type = s.type; m.room = s.room; }
        } else merged.push_back(s);
    }
    // Locate footage.
    for (auto& s : merged) {
        for (size_t k = 0; k < dvr.size(); k++) {
            double a = dvr[k].streamTimeFor(s.simStart), b = dvr[k].streamTimeFor(s.simEnd);
            // allow partially recorded scenes
            if (a < 0 && b >= 0) { for (double t = s.simStart; t < s.simEnd; t += 2) { a = dvr[k].streamTimeFor(t); if (a >= 0) break; } }
            if (a >= 0 && b < 0) { for (double t = s.simEnd; t > s.simStart; t -= 2) { b = dvr[k].streamTimeFor(t); if (b >= 0) break; } }
            if (a >= 0 && b > a + 1.5) {
                s.footage = true; s.session = (int)k; s.streamStart = a; s.streamEnd = b;
                for (auto& smp : dvr[k].timeline) if (smp.streamT >= a && smp.streamT <= b && smp.scale > 1.01f) s.accelerated = true;
                break;
            }
        }
    }
    // Budget: cards take ~25 s; reconstructed scenes ~7 s each.
    double budget = in.targetSeconds - 25;
    std::vector<size_t> order(merged.size()); for (size_t i = 0; i < order.size(); i++) order[i] = i;
    std::sort(order.begin(), order.end(), [&](size_t a, size_t b) { return merged[a].importance > merged[b].importance; });
    std::vector<bool> keep(merged.size(), false);
    double used = 0;
    for (size_t i : order) {
        double len = merged[i].footage ? (merged[i].streamEnd - merged[i].streamStart) : 7.0;
        if (len > budget - used) { if (merged[i].footage && budget - used > 20) { merged[i].streamStart = merged[i].streamEnd - (budget - used); len = budget - used; } else continue; }
        keep[i] = true; used += len;
    }
    std::vector<EpisodeScene> out;
    for (size_t i = 0; i < merged.size(); i++) if (keep[i]) out.push_back(merged[i]);
    // Title & summary from the biggest real moments.
    const EpisodeScene* top = nullptr;
    for (auto& s : out) if (!top || s.importance > top->importance) top = &s;
    std::string dayRange = strf("Days %d-%d", int(in.simStart / 86400) + 1, int(in.simEnd / 86400) + 1);
    if (in.kind == "premiere") title = "Premiere: Generations Move In";
    else if (top) {
        std::string t = top->title;
        if (t.size() > 60) t = t.substr(0, 57) + "...";
        title = t;
    } else title = "Life in the House";
    summary = dayRange + ". ";
    int n = 0;
    for (auto& s : out) if (s.importance >= 0.8f && n < 4) { summary += s.title + " "; n++; }
    if (n == 0) summary += "Everyday life, conversations and strategy inside the house.";
    return out;
}

// ---------------------------------------------------------------- cards
static void drawCard(Image& img, const std::string& headline, const std::vector<std::string>& lines, const std::string& tag, const std::string& footer) {
    Canvas c(img);
    int W = img.w, H = img.h;
    c.gradientRect(0, 0, W, H, Color::hex(0x07122b), Color::hex(0x01030a));
    Color blue = Color::hex(0x2f7ee0);
    for (int i = 0; i < 6; i++) c.line(0, H - 40 - i * 3, W, H - 120 - i * 9, Color(0.18f, 0.49f, 0.88f, 0.15f));
    c.fillRect(W / 12, H / 6 - 8, W / 6, 4, blue);
    float sc = W / 1280.f * 1.4f;
    int y = H / 6 + 4;
    if (!tag.empty()) { c.text(W / 12, y, tag, blue, FontSize::Large, sc * 0.6f); y += Canvas::lineHeight(FontSize::Large, sc * 0.6f) + 6; }
    y += c.textWrapped(W / 12, y, W * 10 / 12, headline, Color(1, 1, 1), FontSize::Large, 3) + 12;
    for (auto& l : lines) {
        if (y > H - 70) break;
        y += c.textWrapped(W / 12, y, W * 10 / 12, l, Color(0.82f, 0.88f, 1.f), FontSize::Small, 3) + 6;
    }
    c.text(W / 12, H - 32, footer, Color(1, 1, 1, 0.55f));
}

bool EpisodeProducer::card(const std::string& name, const std::vector<std::string>& lines, const std::string& headline, const std::string& tag,
                           const std::vector<float>& audio, double seconds, const EpisodeInput& in, std::string& piece, std::string& log) {
    Image img(in.width, in.height);
    drawCard(img, headline, lines, tag, in.seasonTitle + "  |  WORLDFAMILYTREE RTV+");
    std::string bmp = joinPath(work_, name + ".bmp"), wav = joinPath(work_, name + ".wav");
    img.saveBMP(bmp);
    std::vector<float> a = audio;
    a.resize(size_t(seconds * AUDIO_RATE), 0.f);
    writeWav(wav, a);
    piece = joinPath(work_, name + ".mp4");
    std::string err;
    if (!encodeStill(ff_, bmp, wav, seconds, in.width, in.height, in.fps, piece, err)) { log += "card " + name + " failed: " + err + "\n"; return false; }
    return true;
}

EpisodeProducer::EpisodeProducer(const FfmpegInfo& ff, const std::string& outDir, const std::string& dvrRoot, const std::string& workDir)
    : ff_(ff), out_(outDir), dvr_(dvrRoot), work_(workDir) {}

static std::string srtTime(double t) {
    if (t < 0) t = 0;
    int ms = int(std::fmod(t, 1.0) * 1000), s = int(t);
    return strf("%02d:%02d:%02d,%03d", s / 3600, (s / 60) % 60, s % 60, ms);
}

bool EpisodeProducer::produce(const EpisodeInput& in, EpisodeRecord& rec, std::string& log, std::function<void(float, const std::string&)> progress) {
    if (ff_.exe.empty()) { log = "FFmpeg is not installed; episodes cannot be encoded."; return false; }
    auto prog = [&](float f, const std::string& s) { if (progress) progress(f, s); };
    makeDirs(out_); makeDirs(work_);
    auto dvr = DvrSession::scan(dvr_);
    std::string title, summary;
    auto scenes = outline(in, dvr, title, summary);
    rec.season = in.season; rec.number = in.number; rec.kind = in.kind;
    rec.id = strf("S%02dE%02d", in.season, in.number);
    rec.title = title; rec.summary = summary; rec.simStart = in.simStart; rec.simEnd = in.simEnd; rec.created = unixTime();
    rec.status = "encoding";
    if (scenes.empty()) { log += "skipped: no qualifying events happened in this window yet\n"; rec.status = "skipped"; return false; }
    FormantSynth host;
    auto narrate = [&](const std::string& text) { SpeechRequest r; r.text = text; r.voice = in.hostVoice; r.style = SpeechStyle::Calm; return host.synthesize(r)->samples; };
    std::vector<std::string> pieces;
    struct Sub { double a, b; std::string text; };
    std::vector<Sub> subs;
    double cursor = 0;
    auto addPiece = [&](const std::string& p) { double d = probeDuration(ff_, p); if (d <= 0) return false; pieces.push_back(p); cursor += d; return true; };
    // 1) Opening titles with original theme music + host narration.
    prog(0.05f, "titles");
    {
        std::string line = in.kind == "premiere" ? "Tonight, the houseguests of " + in.seasonTitle + " move in." : "This is " + in.seasonTitle + ".";
        auto music = generateMusic(MusicMood::Theme, 7.0, in.seed);
        auto voice = narrate(line);
        mixInto(music, voice, 1.0f, AUDIO_RATE / 2);
        std::string p;
        if (card("00_title", {strf("Episode %d", in.number), title}, in.seasonTitle, "WORLDFAMILYTREE RTV+ PRESENTS", music, std::max(7.0, voice.size() / double(AUDIO_RATE) + 1.2), in, p, log) && addPiece(p))
            subs.push_back({0.5, 0.5 + voice.size() / double(AUDIO_RATE), line});
    }
    // 2) Previously on / cast introductions.
    if (!in.previously.empty()) {
        std::string line = "Previously on " + in.seasonTitle + ".";
        auto v = narrate(line);
        auto music = generateMusic(MusicMood::Tension, std::max(6.0, v.size() / double(AUDIO_RATE) + 2), in.seed + 1);
        mixInto(music, v, 1.0f, AUDIO_RATE / 4);
        std::string p; double t0 = cursor;
        if (card("01_previously", in.previously, "Previously on...", "RECAP (from recorded events)", music, music.size() / double(AUDIO_RATE), in, p, log) && addPiece(p))
            subs.push_back({t0 + 0.25, t0 + 0.25 + v.size() / double(AUDIO_RATE), line});
    }
    if (in.kind == "premiere") {
        std::vector<std::string> cast;
        for (size_t i = 0; i < in.names.size(); i++) cast.push_back(in.names[i] + "  -  " + (i < in.labels.size() ? in.labels[i] : ""));
        auto music = generateMusic(MusicMood::Light, 8.0, in.seed + 2);
        std::string p;
        if (card("02_cast", cast, "Meet the houseguests", "SIMULATED CHARACTERS - see labels", music, 8.0, in, p, log)) addPiece(p);
    }
    // 3) Scenes.
    int idx = 0;
    for (auto& s : scenes) {
        prog(0.1f + 0.75f * idx / std::max<size_t>(1, scenes.size()), "scene " + std::to_string(idx + 1));
        std::string name = strf("10_scene_%03d", idx++);
        double t0 = cursor;
        if (s.footage) {
            const DvrSession& d = dvr[s.session];
            std::vector<SegmentRef> refs;
            for (auto& seg : d.segments) {
                if (seg.end <= s.streamStart || seg.start >= s.streamEnd) continue;
                SegmentRef r; r.file = seg.file;
                r.inpoint = s.streamStart > seg.start ? s.streamStart - seg.start : -1;
                r.outpoint = s.streamEnd < seg.end ? s.streamEnd - seg.start : -1;
                refs.push_back(r);
            }
            std::string piece = joinPath(work_, name + ".mp4"), err;
            if (!refs.empty() && encodeClip(ff_, refs, in.width, in.height, in.fps, piece, err) && addPiece(piece)) {
                rec.scenesWithFootage++;
                // Subtitles from the dialogue that actually aired in this window. Accelerated
                // footage compresses many lines into a few seconds: keep subtitles readable
                // (min 1.2 s, no overlaps) and rely on the burned-in captions for the rest.
                double lastEnd = -1;
                for (auto& l : in.lines) {
                    double a = d.streamTimeFor(l.start), b = d.streamTimeFor(l.end);
                    if (a < 0 || a < s.streamStart || a > s.streamEnd) continue;
                    if (b < 0) b = a + std::max(1.0, l.end - l.start);
                    std::string who = l.speaker >= 0 && l.speaker < (int)in.firstNames.size() ? in.firstNames[l.speaker] : "HOST";
                    double sa = t0 + a - s.streamStart, sb = t0 + std::min(b, s.streamEnd) - s.streamStart;
                    if (sa < lastEnd) continue;
                    sb = std::max(sb, std::min(sa + 1.2, t0 + s.streamEnd - s.streamStart));
                    if (sb - sa < 0.5) continue;
                    subs.push_back({sa, sb, who + ": " + l.text});
                    lastEnd = sb;
                }
                continue;
            }
            log += "clip failed for scene '" + s.title + "': " + err + "; using reconstructed card\n";
        }
        // Reconstructed summary card (clearly labelled).
        std::string text = s.title;
        auto v = narrate(text);
        auto music = generateMusic(s.type == "argument" || s.type == "eviction" || s.type == "betrayal_discovered" ? MusicMood::Tension : MusicMood::Light, 1, in.seed + idx);
        double secs = std::max(5.0, v.size() / double(AUDIO_RATE) + 1.5);
        std::vector<float> bed = generateMusic(MusicMood::Tension, secs, in.seed + idx);
        for (auto& x : bed) x *= 0.35f;
        mixInto(bed, v, 1.0f, AUDIO_RATE / 2);
        int day = int(s.simEnd / 86400) + 1;
        float hr = float(std::fmod(s.simEnd, 86400.0) / 3600.0);
        std::string p;
        if (card(name, {strf("Day %d, %02d:%02d - %s", day, int(hr), int((hr - int(hr)) * 60), s.room.c_str()), "This moment was not on the recorded program feed. This card summarises the simulation's event log."},
                 text, "RECONSTRUCTED SUMMARY - NOT FOOTAGE", bed, secs, in, p, log) && addPiece(p)) {
            rec.reconstructedScenes++;
            subs.push_back({t0 + 0.5, t0 + 0.5 + v.size() / double(AUDIO_RATE), text});
        }
    }
    // 4) Next time + credits.
    prog(0.88f, "credits");
    if (!in.nextTime.empty()) {
        auto v = narrate("Next time. " + in.nextTime);
        auto music = generateMusic(MusicMood::Tension, std::max(5.0, v.size() / double(AUDIO_RATE) + 1.5), in.seed + 77);
        mixInto(music, v, 1.0f, AUDIO_RATE / 3);
        std::string p; double t0 = cursor;
        if (card("90_next", {in.nextTime}, "Next time...", "COMING UP", music, music.size() / double(AUDIO_RATE), in, p, log) && addPiece(p))
            subs.push_back({t0 + 0.33, t0 + 0.33 + v.size() / double(AUDIO_RATE), "Next time. " + in.nextTime});
    }
    {
        std::vector<std::string> credits = {"Produced autonomously by the J.A.R.V.I.S. Episode Editor from recorded simulation events.",
            "Houseguests: simulated characters. Family-tree characters are fictional portrayals and do not depict real behaviour.",
            "Voices: ZMF VoiceDNA local speech synthesis. Music: original procedural score.",
            "Engine: ZMF Reality Engine. Network: WorldFamilyTree RTV+.", "Cast: "};
        std::string castLine; for (auto& n : in.names) castLine += (castLine.empty() ? "" : ", ") + n;
        credits.back() += castLine;
        auto music = generateMusic(MusicMood::Credits, 9.0, in.seed + 99);
        std::string p;
        if (card("99_credits", credits, "Credits", "WORLDFAMILYTREE RTV+", music, 9.0, in, p, log)) addPiece(p);
    }
    if (pieces.empty()) { log += "no pieces were produced\n"; rec.status = "failed"; return false; }
    // 5) Subtitles + final concat.
    prog(0.93f, "assembling");
    std::string srt;
    std::sort(subs.begin(), subs.end(), [](const Sub& a, const Sub& b) { return a.a < b.a; });
    for (size_t i = 0; i < subs.size(); i++) srt += strf("%zu\n%s --> %s\n%s\n\n", i + 1, srtTime(subs[i].a).c_str(), srtTime(subs[i].b).c_str(), subs[i].text.c_str());
    std::string base = strf("WFT_S%02dE%02d", in.season, in.number);
    std::string srtFile = joinPath(out_, base + ".srt");
    writeFile(srtFile, srt);
    std::string mp4 = joinPath(out_, base + ".mp4"), err;
    if (!concatPieces(ff_, pieces, srtFile, mp4, err)) {
        log += "subtitle mux failed (" + err + "), retrying without subtitle track\n";
        if (!concatPieces(ff_, pieces, "", mp4, err)) { log += "concat failed: " + err; rec.status = "failed"; return false; }
    }
    rec.file = mp4; rec.subtitles = srtFile;
    rec.duration = probeDuration(ff_, mp4);
    std::string thumb = joinPath(out_, base + ".jpg");
    double thumbAt = pieces.size() > 2 ? std::min(rec.duration * 0.4, rec.duration - 1) : 2;
    if (extractThumbnail(ff_, mp4, thumbAt, thumb)) rec.thumbnail = thumb;
    for (auto& s : scenes) rec.highlights.push_back((s.footage ? "" : "[reconstructed] ") + s.title);
    // Playback validation: decodable with a sane duration.
    rec.status = rec.duration > 5 ? "ready" : "failed";
    for (auto& p : pieces) removeFile(p);
    for (auto& f : listDir(work_)) { if (f.find(".bmp") != std::string::npos || f.find(".wav") != std::string::npos) removeFile(joinPath(work_, f)); }
    writeFile(joinPath(out_, base + ".json"), rec.toJson().dump(true));
    prog(1.f, rec.status);
    log += strf("Episode %s '%s': %.1fs, %d scenes with footage, %d reconstructed cards\n", rec.id.c_str(), rec.title.c_str(), rec.duration, rec.scenesWithFootage, rec.reconstructedScenes);
    return rec.status == "ready";
}

} // namespace zmf
