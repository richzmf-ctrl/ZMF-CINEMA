// WorldFamilyTree RTV - production control room UI (23 production apps).
#include "ProducerUI.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include <algorithm>
#include <cmath>

namespace zmf {

namespace {
const Color BG = Color::hex(0x0b0d14), PANEL = Color::hex(0x151927), LINE = Color::hex(0x252b40), FG = Color::hex(0xe9ecf5),
            DIM = Color::hex(0x8a93ad), ACC = Color::hex(0xf5b638), LIVE = Color::hex(0xe63946), OK = Color::hex(0x3ecf8e),
            BLUE = Color::hex(0x2f80ed), PURPLE = Color::hex(0x7b2ff7), BTN = Color::hex(0x232a40), BTNH = Color::hex(0x313a58);
const int TOP = 44, SIDE = 220;

const char* APPS[] = {
    "Program Monitor", "Multiview", "Camera Control", "Audio Mixing Desk", "Time Control", "Houseguests", "Relationships",
    "Alliances & Strategy", "Game Board", "Competition Live", "Live Transcript", "Diary Room", "Event Log", "Episodes",
    "Release Schedule", "RTV+ Devices", "Family Tree", "VoiceDNA", "Casting & Careers", "Network History", "Storage Manager",
    "Performance & Quality", "JARVIS & System"};
constexpr int NAPPS = sizeof(APPS) / sizeof(APPS[0]);

std::string fmtSim(double t) {
    int d = int(t / 86400) + 1; double s = std::fmod(t, 86400.0);
    return strf("Day %d %02d:%02d", d, int(s / 3600), int(std::fmod(s, 3600.0) / 60));
}
std::string clip(const std::string& s, int maxW) {
    if (Canvas::textWidth(s) <= maxW) return s;
    std::string t = s;
    while (!t.empty() && Canvas::textWidth(t + "...") > maxW) t.pop_back();
    return t + "...";
}
} // namespace

ProducerUI::ProducerUI(Runtime& rt) : rt_(rt) {}
int ProducerUI::appCount() { return NAPPS; }
const char* ProducerUI::appName(int i) { return i >= 0 && i < NAPPS ? APPS[i] : ""; }

void ProducerUI::say(const std::string& s) { toast_ = s; toastUntil_ = nowSeconds() + 5; }

bool ProducerUI::button(Canvas& c, int x, int y, int w, int h, const std::string& label, std::function<void()> fn, bool on, bool enabled) {
    bool hover = mx_ >= x && mx_ < x + w && my_ >= y && my_ < y + h;
    c.fillRect(x, y, w, h, on ? ACC : hover && enabled ? BTNH : BTN);
    c.rect(x, y, w, h, on ? ACC : LINE);
    int tw = Canvas::textWidth(label);
    c.text(x + std::max(4, (w - tw) / 2), y + (h - Canvas::lineHeight()) / 2, clip(label, w - 6), on ? Color::hex(0x111111) : enabled ? FG : DIM);
    if (enabled && fn) nextHits_.push_back({x, y, w, h, std::move(fn)});
    return hover;
}

void ProducerUI::panel(Canvas& c, int x, int y, int w, int h, const std::string& title) {
    c.fillRect(x, y, w, h, PANEL);
    c.rect(x, y, w, h, LINE);
    if (!title.empty()) c.text(x + 8, y + 6, title, ACC);
}

void ProducerUI::meter(Canvas& c, int x, int y, int w, int h, float v, const Color& col) {
    c.fillRect(x, y, w, h, Color::hex(0x0f121c));
    v = std::max(0.f, std::min(1.f, v));
    if (w >= h) c.fillRect(x, y, int(w * v), h, col);
    else c.fillRect(x, y + h - int(h * v), w, int(h * v), col);
}

void ProducerUI::mouseDown(int x, int y) {
    mx_ = x; my_ = y;
    for (auto it = hits_.rbegin(); it != hits_.rend(); ++it)
        if (x >= it->x && x < it->x + it->w && y >= it->y && y < it->y + it->h) { auto fn = it->fn; fn(); return; }
}

void ProducerUI::wheel(int delta) { scroll_ = std::max(0, std::min(lastMaxScroll_, scroll_ - delta / 2)); }

void ProducerUI::key(int code) {
    if (code == 38) selectApp((app_ + NAPPS - 1) % NAPPS);        // up
    else if (code == 40) selectApp((app_ + 1) % NAPPS);           // down
    else if (code >= '1' && code <= '9') rt_.setProgramCamera(code - '0');
    else if (code == ' ') rt_.setTimeMode(rt_.timeMode() == TimeMode::Pause ? TimeMode::Reality : TimeMode::Pause);
}

// ---------------------------------------------------------------- frame
void ProducerUI::render(Image& out) {
    nextHits_.clear();
    Canvas c(out);
    c.fillRect(0, 0, out.w, out.h, BG);
    if (fullscreenProgram) {
        double st;
        if (rt_.latestProgram(prog_, st)) {
            float s = std::min(out.w / float(prog_.w), out.h / float(prog_.h));
            int w = int(prog_.w * s), h = int(prog_.h * s);
            c.blit(prog_, (out.w - w) / 2, (out.h - h) / 2, w, h);
        }
        button(c, out.w - 150, 8, 140, 24, "Exit fullscreen (F11)", [this] { fullscreenProgram = false; });
        hits_.swap(nextHits_);
        return;
    }
    int x = SIDE + 10, y = TOP + 10, w = out.w - SIDE - 20, h = out.h - TOP - 34;
    c.setClip(x, y, x + w, y + h);
    switch (app_) {
        case 0: appProgram(c, x, y, w, h); break;
        case 1: appMultiview(c, x, y, w, h); break;
        case 2: appCameras(c, x, y, w, h); break;
        case 3: appMixer(c, x, y, w, h); break;
        case 4: appTime(c, x, y, w, h); break;
        case 5: appHouseguests(c, x, y, w, h); break;
        case 6: appRelationships(c, x, y, w, h); break;
        case 7: appAlliances(c, x, y, w, h); break;
        case 8: appBoard(c, x, y, w, h); break;
        case 9: appCompetition(c, x, y, w, h); break;
        case 10: appTranscript(c, x, y, w, h, false); break;
        case 11: appTranscript(c, x, y, w, h, true); break;
        case 12: appEvents(c, x, y, w, h); break;
        case 13: appEpisodes(c, x, y, w, h); break;
        case 14: appSchedule(c, x, y, w, h); break;
        case 15: appDevices(c, x, y, w, h); break;
        case 16: appFamily(c, x, y, w, h); break;
        case 17: appVoices(c, x, y, w, h); break;
        case 18: appCasting(c, x, y, w, h); break;
        case 19: appHistory(c, x, y, w, h); break;
        case 20: appStorage(c, x, y, w, h); break;
        case 21: appPerformance(c, x, y, w, h); break;
        case 22: appJarvis(c, x, y, w, h); break;
    }
    // Clicks outside the app's visible area must not trigger scrolled-away controls.
    nextHits_.erase(std::remove_if(nextHits_.begin(), nextHits_.end(), [&](const Hit& hh) { return hh.y + hh.h <= y || hh.y >= y + h; }), nextHits_.end());
    c.resetClip();
    drawTopBar(c, out.w);
    drawSidebar(c, out.h);
    // status bar
    c.fillRect(0, out.h - 22, out.w, 22, PANEL);
    std::string st = nowSeconds() < toastUntil_ ? toast_ : "Episodes: " + rt_.episodeStatus() + "   |   RTV+ " + rt_.lanUrl();
    c.text(SIDE + 10, out.h - 18, clip(st, out.w - SIDE - 20), nowSeconds() < toastUntil_ ? ACC : DIM);
    c.text(8, out.h - 18, "V0.1.0  ZMF Reality Engine", DIM);
    hits_.swap(nextHits_);
}

void ProducerUI::drawTopBar(Canvas& c, int W) {
    c.fillRect(0, 0, W, TOP, PANEL);
    c.fillRect(0, TOP - 1, W, 1, LINE);
    c.text(12, 8, "WORLDFAMILYTREE", FG);
    c.text(12, 25, "RTV COMPETITION NETWORK", ACC);
    std::string clock, phase; float scale = rt_.currentTimeScale();
    {
        std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
        clock = rt_.world.clockString();
        phase = rt_.season ? std::string(phaseName(rt_.season->phase())) : "";
    }
    std::string badge = scale == 0 ? "PAUSED" : scale > 1.01f ? strf("ACCELERATED x%.0f", scale) : "LIVE";
    Color bc = scale == 0 ? Color::hex(0x555555) : scale > 1.01f ? PURPLE : LIVE;
    int bx = SIDE + 10;
    c.fillRect(bx, 11, Canvas::textWidth(badge) + 16, 22, bc);
    c.text(bx + 8, 15, badge, FG);
    c.text(bx + Canvas::textWidth(badge) + 28, 15, clock + "   " + phase, FG);
    // quick time controls
    int x = W - 4 * 92 - 10;
    TimeMode m = rt_.timeMode();
    button(c, x, 10, 88, 24, "Reality 1x", [this] { rt_.setTimeMode(TimeMode::Reality); }, m == TimeMode::Reality);
    button(c, x + 92, 10, 88, 24, strf("Accel x%.0f", rt_.cfg.accelerated), [this] { rt_.setTimeMode(TimeMode::Accelerated); }, m == TimeMode::Accelerated);
    button(c, x + 184, 10, 88, 24, "Broadcast", [this] { rt_.setTimeMode(TimeMode::Broadcast); }, m == TimeMode::Broadcast);
    button(c, x + 276, 10, 88, 24, "Pause", [this] { rt_.setTimeMode(TimeMode::Pause); }, m == TimeMode::Pause);
}

void ProducerUI::drawSidebar(Canvas& c, int H) {
    c.fillRect(0, TOP, SIDE, H - TOP - 22, PANEL);
    c.fillRect(SIDE - 1, TOP, 1, H - TOP - 22, LINE);
    int y = TOP + 6;
    int rowH = std::max(18, std::min(24, (H - TOP - 34) / NAPPS));
    for (int i = 0; i < NAPPS; i++) {
        bool on = i == app_;
        bool hover = mx_ < SIDE && my_ >= y && my_ < y + rowH;
        if (on) c.fillRect(0, y, SIDE - 1, rowH, Color::hex(0x2a2410));
        else if (hover) c.fillRect(0, y, SIDE - 1, rowH, BTN);
        if (on) c.fillRect(0, y, 3, rowH, ACC);
        c.text(12, y + (rowH - Canvas::lineHeight()) / 2, strf("%2d  %s", i + 1, APPS[i]), on ? ACC : FG);
        nextHits_.push_back({0, y, SIDE - 1, rowH, [this, i] { selectApp(i); }});
        y += rowH;
    }
}

// ---------------------------------------------------------------- 1 Program
void ProducerUI::appProgram(Canvas& c, int x, int y, int w, int h) {
    double st = -1;
    int vh = std::min(h - 120, int((w) * 9 / 16));
    int vw = vh * 16 / 9;
    if (rt_.latestProgram(prog_, st)) c.blit(prog_, x, y, vw, vh);
    else { c.fillRect(x, y, vw, vh, Color::hex(0x000000)); c.text(x + 20, y + 20, "No program frame yet (feed starting).", DIM); }
    Json s = rt_.statusJson(false);
    int ty = y + vh + 8;
    c.text(x, ty, strf("PROGRAM: CAM %d   director pick CAM %d (%s)   feed %s @ %s quality", s.get("programCamera").i(), s.get("directorPick").i(),
                      s.get("directorReason").str().c_str(), s.get("feed").str().c_str(), s.get("quality").str().c_str()), FG);
    c.text(x, ty + 18, st >= 0 ? "Frame rendered at sim " + fmtSim(st) + " - this is the current simulation, not a recording." : "", DIM);
    int bx = x;
    button(c, bx, ty + 40, 150, 26, "Director (auto) CAM 16", [this] { rt_.setProgramCamera(16); say("Program follows the automated director."); }, s.get("programCamera").i() == 16);
    bx += 156;
    for (int cam = 1; cam <= 8; cam++) { button(c, bx, ty + 40, 44, 26, strf("%d", cam), [this, cam] { rt_.setProgramCamera(cam); }, s.get("programCamera").i() == cam); bx += 48; }
    button(c, bx + 10, ty + 40, 130, 26, "Fullscreen (F11)", [this] { fullscreenProgram = true; });
    int sx = x + vw + 12;
    if (sx < x + w - 200) {
        panel(c, sx, y, x + w - sx, vh, "Now");
        int yy = y + 26;
        c.textWrapped(sx + 8, yy, x + w - sx - 16, "Phase: " + s.get("phase").str(), FG); yy += 18;
        yy += c.textWrapped(sx + 8, yy, x + w - sx - 16, "Next: " + s.get("next").str(), DIM) + 6;
        c.text(sx + 8, yy, "Talking now:", ACC); yy += 18;
        for (auto& cv : s.get("conversations").items()) {
            std::string m; for (auto& n : cv.get("members").items()) m += (m.empty() ? "" : ", ") + n.str();
            yy += c.textWrapped(sx + 8, yy, x + w - sx - 16, m + " (" + cv.get("room").str() + (cv.get("whisper").boolean() ? ", whisper" : "") + ")", FG, FontSize::Small, 3) + 2;
            if (yy > y + vh - 20) break;
        }
    }
}

// ---------------------------------------------------------------- 2 Multiview
void ProducerUI::appMultiview(Canvas& c, int x, int y, int w, int h) {
    std::vector<std::pair<int, std::string>> cams; int program = 0;
    {
        std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
        for (auto& cam : rt_.broadcast->cams) cams.push_back({cam.number, cam.name});
        program = rt_.broadcast->effectiveCamera();
    }
    int cols = cams.size() > 16 ? 5 : 4, rows = (int(cams.size()) + cols - 1) / cols;
    int gh = h - 22;
    int cw = (w - (cols - 1) * 6) / cols, ch = cw * 9 / 16 + 18;
    if (rows * (ch + 6) > gh) { ch = (gh - (rows - 1) * 6) / rows; cw = (ch - 18) * 16 / 9; }
    for (size_t i = 0; i < cams.size(); i++) {
        int cx = x + int(i % cols) * (cw + 6), cy = y + int(i / cols) * (ch + 6);
        double st;
        bool have = rt_.previewFor(cams[i].first, prev_, st);
        if (cams[i].first == 16 || cams[i].first == program) { if (rt_.latestProgram(prev_, st)) have = true; }
        if (have) c.blit(prev_, cx, cy, cw, ch - 18); else c.fillRect(cx, cy, cw, ch - 18, Color::hex(0x000000));
        bool isProg = cams[i].first == program;
        c.rect(cx, cy, cw, ch, isProg ? LIVE : LINE, isProg ? 2 : 1);
        c.fillRect(cx, cy + ch - 18, cw, 18, PANEL);
        c.text(cx + 4, cy + ch - 16, clip(strf("CAM %d %s", cams[i].first, cams[i].second.c_str()), cw - 50), isProg ? LIVE : FG);
        if (have && st >= 0) c.text(cx + cw - 46, cy + ch - 16, strf("%3.0fs", std::max(0.0, rt_.world.time - st)), DIM);
        int n = cams[i].first;
        nextHits_.push_back({cx, cy, cw, ch, [this, n] { rt_.setProgramCamera(n); say(strf("CAM %d taken to program.", n)); }});
    }
    c.text(x, y + h - 16, "Click a camera to take it to program. Previews refresh in rotation; the number shows how many sim seconds old each preview is.", DIM);
}

// ---------------------------------------------------------------- 3 Cameras
void ProducerUI::appCameras(Canvas& c, int x, int y, int w, int h) {
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    auto& b = *rt_.broadcast;
    panel(c, x, y, w, h, "Live cameras (all rendered in real time from the house)");
    int yy = listTop(y + 30);
    c.text(x + 10, yy, "CAM   NAME                         ROOM               OCC   TRACKING      ZOOM", DIM); yy += 20;
    for (auto& cam : b.cams) {
        bool prog = cam.number == b.effectiveCamera();
        c.text(x + 10, yy + 4, strf("%-4d  %-28s %-18s %-4d  %-12s  %.1fx", cam.number, clip(cam.name, 200).c_str(), cam.room.c_str(), b.occupancy(cam.room),
                                    cam.follow >= 0 ? rt_.world.hgs[cam.follow].first.c_str() : cam.autoTrack ? "auto" : "fixed", cam.zoom), prog ? LIVE : FG);
        int bx = x + w - 360;
        int n = cam.number;
        button(c, bx, yy, 70, 20, "Take", [this, n] { rt_.setProgramCamera(n); }, prog);
        button(c, bx + 74, yy, 60, 20, "Zoom +", [this, n] { std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.broadcast->camera(n)) k->zoom = std::min(4.f, k->zoom * 1.25f); });
        button(c, bx + 138, yy, 60, 20, "Zoom -", [this, n] { std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.broadcast->camera(n)) k->zoom = std::max(1.f, k->zoom / 1.25f); });
        button(c, bx + 202, yy, 70, 20, cam.autoTrack ? "Auto: on" : "Auto: off", [this, n] { std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.broadcast->camera(n)) { k->autoTrack = !k->autoTrack; k->follow = -1; } }, cam.autoTrack);
        button(c, bx + 276, yy, 74, 20, "Follow HG", [this, n] {
            std::lock_guard<std::recursive_mutex> l(rt_.worldMutex);
            if (auto* k = rt_.broadcast->camera(n)) {
                int best = -1; float bd = 1e9f;
                for (auto& hg : rt_.world.hgs) if (hg.active && hg.currentRoom == k->room) { float d = (hg.pos - k->pos).length(); if (d < bd) { bd = d; best = hg.idx; } }
                k->follow = best;
                say(best >= 0 ? "CAM follows " + rt_.world.hgs[best].first : "Nobody in that room to follow.");
            }
        });
        yy += 24;
    }
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 4 Mixer
void ProducerUI::appMixer(Canvas& c, int x, int y, int w, int h) {
    ListenTarget lt = rt_.listen();
    panel(c, x, y, w, 64, "Monitor / program audio");
    button(c, x + 10, y + 28, 130, 26, "Program (auto)", [this] { ListenTarget t; t.mode = ListenMode::Auto; rt_.setListen(t); }, lt.mode == ListenMode::Auto);
    button(c, x + 146, y + 28, 130, 26, "Camera room", [this] { ListenTarget t; t.mode = ListenMode::Room; std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.broadcast->camera(rt_.broadcast->effectiveCamera())) t.room = k->room; rt_.setListen(t); }, lt.mode == ListenMode::Room);
    button(c, x + 282, y + 28, 90, 26, "Mute", [this] { ListenTarget t; t.mode = ListenMode::Mute; rt_.setListen(t); }, lt.mode == ListenMode::Mute);
    button(c, x + 378, y + 28, 150, 26, rt_.monitorAudio ? "Speakers: on" : "Speakers: off", [this] { rt_.monitorAudio = !rt_.monitorAudio; }, rt_.monitorAudio);
    c.text(x + 540, y + 34, "Speech audio is synthesized only at 1x (Reality/Broadcast or slowed for events).", DIM);
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    int n = (int)rt_.world.hgs.size();
    int sw = std::max(56, std::min(90, (w - 10) / std::max(1, n)));
    int sy = y + 74, sh = h - 74;
    for (int i = 0; i < n; i++) {
        auto& hg = rt_.world.hgs[i];
        auto* ch = rt_.world.mixer.channel(i);
        int sx = x + i * sw;
        if (sx + sw > x + w) break;
        c.fillRect(sx + 2, sy, sw - 4, sh, PANEL); c.rect(sx + 2, sy, sw - 4, sh, LINE);
        c.text(sx + 6, sy + 4, clip(strf("MIC %d", i + 1), sw - 10), ACC);
        c.text(sx + 6, sy + 20, clip(hg.first, sw - 10), hg.active ? FG : DIM);
        float level = ch ? ch->level : 0, vol = ch ? ch->volume : 1;
        int mh = sh - 175;
        meter(c, sx + 8, sy + 40, 14, mh, std::sqrt(level) * 1.6f, ch && ch->speaking ? OK : Color::hex(0x3a6e5a));
        meter(c, sx + 28, sy + 40, 8, mh, vol / 2.f, BLUE);
        c.text(sx + 40, sy + 40, strf("%.0f%%", vol * 100), DIM);
        int by = sy + 40 + mh + 6;
        button(c, sx + 6, by, sw - 12, 20, "Vol +", [this, i] { std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.world.mixer.channel(i)) k->volume = std::min(2.f, k->volume + 0.1f); });
        button(c, sx + 6, by + 22, sw - 12, 20, "Vol -", [this, i] { std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.world.mixer.channel(i)) k->volume = std::max(0.f, k->volume - 0.1f); });
        button(c, sx + 6, by + 44, sw - 12, 20, ch && ch->mute ? "MUTED" : "Mute", [this, i] { std::lock_guard<std::recursive_mutex> l(rt_.worldMutex); if (auto* k = rt_.world.mixer.channel(i)) k->mute = !k->mute; }, ch && ch->mute);
        button(c, sx + 6, by + 66, sw - 12, 20, "Solo", [this, i] { ListenTarget t; t.mode = ListenMode::Mic; t.speaker = i; rt_.setListen(t); }, lt.mode == ListenMode::Mic && lt.speaker == i);
        c.text(sx + 6, by + 90, clip(hg.currentRoom, sw - 10), DIM);
    }
}

// ---------------------------------------------------------------- 5 Time
void ProducerUI::appTime(Canvas& c, int x, int y, int w, int h) {
    TimeMode m = rt_.timeMode();
    panel(c, x, y, w, 150, "Time mode");
    const char* desc[] = {"Reality: the house runs at real time (1 sim second = 1 second).",
                          "Accelerated: faster than real time. Automatically slows to 1x for ceremonies and competitions.",
                          "Broadcast: 1x with the automated director on program (CAM 16).",
                          "Pause: the house is frozen; the live feed shows a PAUSED badge."};
    TimeMode modes[] = {TimeMode::Reality, TimeMode::Accelerated, TimeMode::Broadcast, TimeMode::Pause};
    for (int i = 0; i < 4; i++) {
        TimeMode mm = modes[i];
        button(c, x + 10, y + 28 + i * 28, 130, 24, timeModeName(mm), [this, mm] { rt_.setTimeMode(mm); }, m == mm);
        c.text(x + 150, y + 33 + i * 28, desc[i], DIM);
    }
    panel(c, x, y + 160, w, 90, "Acceleration");
    int bx = x + 10;
    for (float f : {5.f, 10.f, 30.f, 60.f, 120.f, 300.f}) { button(c, bx, y + 190, 70, 24, strf("x%.0f", f), [this, f] { rt_.setAcceleration(f); }, std::fabs(rt_.cfg.accelerated - f) < 0.5f); bx += 76; }
    button(c, bx + 10, y + 190, 230, 24, rt_.cfg.autoSlowForEvents ? "Slow down for events: ON" : "Slow down for events: OFF", [this] { rt_.cfg.autoSlowForEvents = !rt_.cfg.autoSlowForEvents; }, rt_.cfg.autoSlowForEvents);
    PerfStats p = rt_.perf();
    c.text(x + 10, y + 224, strf("Measured simulation speed: %.1fx real time   current scale x%.1f", p.simSpeed, rt_.currentTimeScale()), FG);
    panel(c, x, y + 260, w, 70, "Checkpoints");
    button(c, x + 10, y + 290, 170, 26, "Save checkpoint now", [this] { std::string e; say(rt_.checkpointNow(e) ? "Checkpoint saved." : "Checkpoint failed: " + e); });
    c.text(x + 190, y + 296, "Automatic checkpoints every 30 s and at every phase change; the last 12 are kept for crash recovery.", DIM);
}

// ---------------------------------------------------------------- 6 Houseguests
void ProducerUI::appHouseguests(Canvas& c, int x, int y, int w, int h) {
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    auto& W = rt_.world;
    int lw = std::min(520, w / 2);
    panel(c, x, y, lw, h, "Cast");
    int yy = y + 28;
    for (auto& hg : W.hgs) {
        bool sel = hg.idx == selHg_;
        if (sel) c.fillRect(x + 2, yy - 2, lw - 4, 20, Color::hex(0x2a2410));
        Color col = hg.active ? FG : DIM;
        c.text(x + 8, yy, clip(hg.name, 150), sel ? ACC : col);
        std::string st = hg.active ? std::string(activityName(hg.act)) + " - " + hg.currentRoom : hg.juror ? "Juror" : hg.evicted ? strf("Evicted (#%d)", hg.placement) : "-";
        c.text(x + 165, yy, clip(st, lw - 260), col);
        meter(c, x + lw - 90, yy + 3, 80, 8, hg.happiness, OK);
        int id = hg.idx;
        nextHits_.push_back({x + 2, yy - 2, lw - 4, 20, [this, id] { selHg_ = id; }});
        yy += 21;
    }
    if (selHg_ >= (int)W.hgs.size()) selHg_ = 0;
    auto& hg = W.hgs[selHg_];
    int dx = x + lw + 10, dw = w - lw - 10;
    panel(c, dx, y, dw, h, hg.name);
    yy = y + 28;
    c.text(dx + 8, yy, clip(hg.occupation + ", " + hg.hometown, dw - 16), FG); yy += 18;
    yy += c.textWrapped(dx + 8, yy, dw - 16, hg.sourceLabel, DIM, FontSize::Small, 3) + 6;
    c.text(dx + 8, yy, "Archetype: " + hg.pers.archetype, ACC); yy += 20;
    int col2 = dx + dw / 2;
    for (int t = 0; t < T_COUNT; t++) {
        int tx = t < 10 ? dx + 8 : col2, ty = yy + (t % 10) * 18;
        c.text(tx, ty, clip(traitName(t), 120), DIM);
        meter(c, tx + 125, ty + 4, std::max(40, dw / 2 - 150), 8, hg.pers[t], BLUE);
    }
    yy += 10 * 18 + 8;
    c.text(dx + 8, yy, strf("Energy %.0f%%  Social %.0f%%  Stress %.0f%%  Anger %.0f%%", hg.energy * 100, hg.social * 100, hg.stress * 100, hg.anger * 100), FG); yy += 18;
    c.text(dx + 8, yy, strf("HOH wins %d  Veto wins %d  Comp wins %d  Nominated %d  Lines %d  Diary %d", hg.hohWins, hg.vetoWins, hg.compWins, hg.nominations, hg.linesSpoken, hg.diarySessions), FG); yy += 22;
    c.text(dx + 8, yy, "Recent memories (only what this houseguest witnessed or was told):", ACC); yy += 18;
    int n = 0;
    for (auto it = hg.memories.rbegin(); it != hg.memories.rend() && n < 12 && yy < y + h - 18; ++it, n++)
        yy += c.textWrapped(dx + 8, yy, dw - 16, fmtSim(it->time) + "  " + it->text, FG, FontSize::Small, 2) + 1;
}

// ---------------------------------------------------------------- 7 Relationships
void ProducerUI::appRelationships(Canvas& c, int x, int y, int w, int h) {
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    auto& H = rt_.world.hgs;
    int n = (int)H.size();
    int cell = std::max(16, std::min(34, (std::min(w, h) - 110) / std::max(1, n)));
    int ox = x + 100, oy = y + 90;
    c.text(x, y, "Opinion of ROW toward COLUMN (green = positive, red = negative). Hover a cell for details.", DIM);
    for (int j = 0; j < n; j++) { c.text(ox + j * cell + 2, oy - 18 - (j % 2) * 14, clip(H[j].first, cell * 2), H[j].active ? FG : DIM); }
    std::string hoverInfo;
    for (int i = 0; i < n; i++) {
        c.text(x, oy + i * cell + (cell - 12) / 2, clip(H[i].first, 95), H[i].active ? FG : DIM);
        for (int j = 0; j < n; j++) {
            int cx = ox + j * cell, cy = oy + i * cell;
            if (i == j) { c.fillRect(cx, cy, cell - 1, cell - 1, Color::hex(0x1b2030)); continue; }
            auto& r = H[i].rel[j];
            float o = std::max(-1.f, std::min(1.f, r.opinion() * 2.5f));
            Color col = o >= 0 ? lerpColor(PANEL, OK, o) : lerpColor(PANEL, LIVE, -o);
            c.fillRect(cx, cy, cell - 1, cell - 1, col);
            if (mx_ >= cx && mx_ < cx + cell && my_ >= cy && my_ < cy + cell)
                hoverInfo = strf("%s -> %s: friendship %.2f, trust %.2f, loyalty %.2f, resentment %.2f, suspicion %.2f, rivalry %.2f, talks %d",
                                 H[i].first.c_str(), H[j].first.c_str(), r.friendship, r.trust, r.loyalty, r.resentment, r.suspicion, r.rivalry, r.conversations);
        }
    }
    if (!hoverInfo.empty()) c.textWrapped(x, oy + n * cell + 12, w, hoverInfo, ACC);
}

// ---------------------------------------------------------------- 8 Alliances
void ProducerUI::appAlliances(Canvas& c, int x, int y, int w, int h) {
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    auto& W = rt_.world;
    int hw = w / 2 - 5;
    panel(c, x, y, hw, h, "Alliances (formed by the houseguests themselves)");
    int yy = y + 28;
    for (auto& a : W.alliances) {
        std::string m; for (int k : a.members) m += (m.empty() ? "" : ", ") + W.hgs[k].first;
        c.text(x + 8, yy, clip(a.name, hw - 16), a.active ? ACC : DIM); yy += 16;
        yy += c.textWrapped(x + 16, yy, hw - 24, m + strf("  (formed %s%s)", fmtSim(a.formed).c_str(), a.active ? "" : ", dissolved"), a.active ? FG : DIM, FontSize::Small, 3) + 6;
        if (yy > y + h - 20) break;
    }
    if (W.alliances.empty()) c.text(x + 8, yy, "No alliances have formed yet.", DIM);
    panel(c, x + hw + 10, y, hw, h, "Strategy: targets and vote intentions");
    yy = y + 28;
    for (auto& hg : W.hgs) {
        if (!hg.active) continue;
        std::string t = hg.targetOut >= 0 ? W.hgs[hg.targetOut].first : "-";
        std::string v = hg.voteIntent >= 0 ? W.hgs[hg.voteIntent].first : "-";
        c.text(x + hw + 18, yy, clip(strf("%-12s target: %-12s vote: %s", hg.first.c_str(), t.c_str(), v.c_str()), hw - 20), FG);
        yy += 18;
    }
    yy += 10;
    c.text(x + hw + 18, yy, "Private conversations now:", ACC); yy += 18;
    for (auto& cv : W.convos->list()) {
        if (!cv.active || !(cv.strategic || cv.whisper)) continue;
        std::string m; for (int k : cv.members) m += (m.empty() ? "" : ", ") + W.hgs[k].first;
        yy += c.textWrapped(x + hw + 18, yy, hw - 24, m + " in " + cv.room, FG, FontSize::Small, 2) + 2;
    }
}

// ---------------------------------------------------------------- 9 Board
void ProducerUI::appBoard(Canvas& c, int x, int y, int w, int h) {
    Json s = rt_.statusJson(false);
    auto names = [](const Json& a) { std::string r; for (auto& n : a.items()) r += (r.empty() ? "" : ", ") + n.str(); return r.empty() ? std::string("-") : r; };
    int bw = (w - 30) / 4;
    const char* labels[] = {"HEAD OF HOUSEHOLD", "POWER OF VETO", "NOMINEES", "JURY"};
    std::string vals[] = {s.get("hoh").str("-"), s.get("veto").str("-"), names(s.get("nominees")), names(s.get("jury"))};
    Color cols[] = {ACC, BLUE, LIVE, PURPLE};
    for (int i = 0; i < 4; i++) {
        panel(c, x + i * (bw + 10), y, bw, 80, "");
        c.fillRect(x + i * (bw + 10), y, bw, 4, cols[i]);
        c.text(x + i * (bw + 10) + 8, y + 12, labels[i], DIM);
        c.textWrapped(x + i * (bw + 10) + 8, y + 32, bw - 16, vals[i], FG, FontSize::Small, 3);
    }
    c.text(x, y + 92, strf("Week %d  |  Day %d  |  %d remaining  |  Phase: %s  |  %s", s.get("week").i(), s.get("day").i(), s.get("remaining").i(),
                          s.get("phase").str().c_str(), s.get("next").str().c_str()), FG);
    if (!s.get("winner").str().empty())
        c.text(x, y + 112, "WINNER: " + s.get("winner").str() + "   Runner-up: " + s.get("runnerUp").str() + "   Fan favourite (real viewer votes): " + s.get("fanFavorite").str("not enough votes"), ACC);
    panel(c, x, y + 134, w, h - 134, "Season history");
    int yy = listTop(y + 160);
    c.text(x + 8, yy, "WK  HOH            VETO           NOMINEES (FINAL)                  EVICTED        VOTE", DIM); yy += 18;
    for (auto& wk : s.get("history").items()) {
        c.text(x + 8, yy, clip(strf("%-3d %-14s %-14s %-33s %-14s %s%s", wk.get("week").i(), wk.get("hoh").str("-").c_str(), wk.get("veto").str("-").c_str(),
                                    names(wk.get("finalNominees")).c_str(), wk.get("evicted").str("-").c_str(), wk.get("voteCount").str().c_str(),
                                    wk.get("double").boolean() ? "  (double)" : ""), w - 16), FG);
        yy += 18;
    }
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 10 Competition
void ProducerUI::appCompetition(Canvas& c, int x, int y, int w, int h) {
    Json s = rt_.statusJson(false);
    const Json& comp = s.get("competition");
    if (!comp.isObject()) {
        panel(c, x, y, w, 80, "No competition in progress");
        c.text(x + 10, y + 32, "Next: " + s.get("next").str(), FG);
        c.text(x + 10, y + 52, "Results are computed from houseguest attributes, fatigue and chance - never chosen by JARVIS.", DIM);
        return;
    }
    panel(c, x, y, w, 100, comp.get("title").str());
    c.text(x + 10, y + 28, comp.get("type").str() + " - " + comp.get("purpose").str() + strf("   elapsed %.0fs", comp.get("elapsed").num()), ACC);
    c.textWrapped(x + 10, y + 46, w - 20, comp.get("description").str(), FG, FontSize::Small, 2);
    c.textWrapped(x + 10, y + 78, w - 20, comp.get("commentary").str(), DIM, FontSize::Small, 1);
    int yy = y + 112, rank = 1;
    for (auto& p : comp.get("participants").items()) {
        c.text(x, yy, strf("%2d. %s", rank++, p.get("name").str().c_str()), p.get("out").boolean() ? DIM : FG);
        meter(c, x + 140, yy + 3, w - 380, 10, p.get("progress").f(), p.get("out").boolean() ? Color::hex(0x444444) : ACC);
        c.text(x + w - 230, yy, clip(strf("%.1f  %s", p.get("score").num(), p.get("out").boolean() ? "OUT" : p.get("status").str().c_str()), 230), DIM);
        yy += 22;
    }
}

// ---------------------------------------------------------------- 11/12 Transcript & Diary
void ProducerUI::appTranscript(Canvas& c, int x, int y, int w, int h, bool diaryOnly) {
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    auto& W = rt_.world;
    c.text(x, y, diaryOnly ? "Diary Room sessions - private confessionals (never heard by other houseguests)."
                           : "Every line is generated live by the houseguest's AI from its own knowledge; whispers are marked.", DIM);
    std::vector<const DialogueLine*> lines;
    for (auto it = W.transcript.rbegin(); it != W.transcript.rend() && lines.size() < 400; ++it) {
        if (it->start > W.time) continue;
        if (diaryOnly) { auto* r = W.house.room(it->room); std::string nm = r ? r->name : it->room; if (it->room.find("diary") == std::string::npos && nm.find("Diary") == std::string::npos) continue; }
        lines.push_back(&*it);
    }
    int yy = y + 22 - scroll_;
    for (auto* l : lines) {
        std::string who = l->speaker == W.hostSpeakerId() ? "HOST" : l->speaker >= 0 && l->speaker < (int)W.hgs.size() ? W.hgs[l->speaker].first : "?";
        std::string head = fmtSim(l->start) + "  " + who + (l->whisper ? " (whisper)" : "") + (l->llm ? " [local LLM]" : "");
        if (yy > y - 40 && yy < y + h) {
            c.text(x, yy, head, l->whisper ? DIM : ACC);
            c.text(x + w - 150, yy, clip(l->room, 150), DIM);
        }
        yy += 16;
        if (yy > y - 40 && yy < y + h) yy += c.textWrapped(x + 16, yy, w - 20, l->text, FG, FontSize::Small, 4) + 6;
        else yy += 22;
        if (yy > y + h + 400) break;
    }
    if (lines.empty()) c.text(x, y + 30, diaryOnly ? "No diary sessions yet." : "Nobody has spoken yet.", DIM);
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 13 Events
void ProducerUI::appEvents(Canvas& c, int x, int y, int w, int h) {
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    auto& W = rt_.world;
    int yy = y - scroll_;
    int n = 0;
    for (auto it = W.events.rbegin(); it != W.events.rend() && n < 500; ++it, n++) {
        if (yy > y - 20 && yy < y + h) {
            c.text(x, yy, fmtSim(it->time), DIM);
            c.text(x + 110, yy, clip(it->type, 120), it->importance >= 0.7f ? ACC : BLUE);
            c.text(x + 235, yy, clip(it->text + (it->spoiler.empty() ? "" : "  [" + it->spoiler + "]"), w - 240), FG);
        }
        yy += 18;
    }
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 14 Episodes
void ProducerUI::appEpisodes(Canvas& c, int x, int y, int w, int h) {
    button(c, x, y, 200, 26, "Produce episode now", [this] { std::string m; rt_.produceEpisodeNow("highlights", m); say(m); });
    c.text(x + 214, y + 6, "Status: " + rt_.episodeStatus() + (rt_.ffmpeg.exe.empty() ? "   (FFmpeg missing - install it to export MP4)" : ""), FG);
    Json eps = rt_.episodesJson();
    int yy = y + 40 - scroll_;
    for (int i = (int)eps.size() - 1; i >= 0; i--) {
        const Json& e = eps[i];
        panel(c, x, yy, w, 64, "");
        c.text(x + 10, yy + 6, e.get("id").str() + "  " + e.get("title").str(), ACC);
        c.text(x + 10, yy + 24, strf("%s  |  %.1f min  |  %d live-footage scenes, %d reconstructed summaries  |  %s", e.get("status").str().c_str(), e.get("duration").num() / 60,
                                     e.get("footageScenes").i(), e.get("reconstructedScenes").i(), e.get("published").boolean() ? "published to RTV+" : "not published"), FG);
        c.text(x + 10, yy + 42, clip(e.get("file").str(), w - 200), DIM);
        std::string id = e.get("id").str();
        if (!e.get("published").boolean() && e.get("status").str() != "failed")
            button(c, x + w - 170, yy + 18, 160, 26, "Approve & publish", [this, id] { say(rt_.approveEpisode(id) ? id + " published to RTV+." : "Could not publish " + id); });
        yy += 70;
    }
    if (eps.size() == 0) c.text(x, yy, "No episodes yet. Episodes are produced automatically at each HOH, veto and eviction boundary.", DIM);
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 15 Schedule
void ProducerUI::appSchedule(Canvas& c, int x, int y, int w, int h) {
    Json s = rt_.statusJson(false);
    panel(c, x, y, w, 150, "Release schedule");
    int yy = y + 28;
    c.text(x + 10, yy, "Episodes are cut automatically at each broadcast boundary of the week:", FG); yy += 20;
    c.text(x + 20, yy, "Episode A - after Nominations (HOH competition + nominations)", FG); yy += 18;
    c.text(x + 20, yy, "Episode B - after the Veto Meeting (veto competition + meeting)", FG); yy += 18;
    c.text(x + 20, yy, "Episode C - after the Live Eviction", FG); yy += 18;
    c.text(x + 20, yy, "Finale - after the Reunion", FG); yy += 22;
    c.text(x + 10, yy, "Next boundary: " + s.get("next").str(), ACC);
    panel(c, x, y + 160, w, 110, "Publishing");
    button(c, x + 10, y + 190, 280, 26, rt_.cfg.autoEpisodes ? "Automatic episodes: ON" : "Automatic episodes: OFF", [this] { rt_.cfg.autoEpisodes = !rt_.cfg.autoEpisodes; }, rt_.cfg.autoEpisodes);
    button(c, x + 300, y + 190, 300, 26, rt_.cfg.requireEpisodeApproval ? "Require my approval: ON" : "Require my approval: OFF", [this] { rt_.cfg.requireEpisodeApproval = !rt_.cfg.requireEpisodeApproval; }, rt_.cfg.requireEpisodeApproval);
    c.text(x + 10, y + 224, "Target length:", FG);
    int bx = x + 120;
    for (int m : {5, 10, 20, 30, 42}) { button(c, bx, y + 220, 60, 24, strf("%d min", m), [this, m] { rt_.cfg.episodeMinutes = m; }, rt_.cfg.episodeMinutes == m); bx += 66; }
    c.text(x + 10, y + 284, "Footage comes only from the recorded program feed (DVR). Moments that were not recorded appear as labelled summary cards.", DIM);
}

// ---------------------------------------------------------------- 16 Devices
void ProducerUI::appDevices(Canvas& c, int x, int y, int w, int h) {
    panel(c, x, y, w, 120, "Pair an iPhone (RTV+)");
    c.text(x + 10, y + 30, "1. Connect the phone to the same Wi-Fi (or your VPN).  2. Open Safari at:", FG);
    c.text(x + 30, y + 50, rt_.lanUrl(), ACC, FontSize::Large);
    std::string code = rt_.pairingCode();
    c.text(x + 10, y + 82, "3. Enter pairing code:", FG);
    c.text(x + 180, y + 76, code, ACC, FontSize::Large, 1.4f);
    c.text(x + 330, y + 82, "(valid 10 minutes, single use; 5 wrong tries lock pairing for 60 s)", DIM);
    panel(c, x, y + 130, w, h - 130, "Paired devices");
    int yy = y + 158;
    auto devs = rt_.db.devices();
    for (auto& d : devs) {
        c.text(x + 10, yy + 4, clip(strf("%-14s %-30s paired %s   last seen %s", d.id.c_str(), d.name.c_str(), isoTimestampOf(d.paired).c_str(), isoTimestampOf(d.lastSeen).c_str()), w - 140),
               d.revoked ? DIM : FG);
        std::string id = d.id;
        if (!d.revoked) button(c, x + w - 120, yy, 110, 22, "Revoke", [this, id] { rt_.db.revokeDevice(id); say("Device " + id + " can no longer connect."); });
        else c.text(x + w - 110, yy + 4, "revoked", DIM);
        yy += 26;
    }
    if (devs.empty()) c.text(x + 10, yy, "No devices paired yet.", DIM);
    yy += 16;
    c.text(x + 10, yy, "Fan favourite votes are real votes from paired devices (one per device per season). No simulated audience numbers are shown.", DIM);
    yy += 18;
    auto votes = rt_.db.fanVotes(rt_.seasonId);
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    for (auto& v : votes) if (v.first >= 0 && v.first < (int)rt_.world.hgs.size()) { c.text(x + 20, yy, strf("%-16s %d vote(s)", rt_.world.hgs[v.first].first.c_str(), v.second), FG); yy += 18; }
}

// ---------------------------------------------------------------- 17 Family tree
void ProducerUI::appFamily(Canvas& c, int x, int y, int w, int h) {
    button(c, x, y, 200, 26, "Export GEDCOM", [this] { std::string p, e; say(rt_.exportGedcom(p, e) ? "Exported " + p : "Export failed: " + e); });
    c.text(x + 214, y + 6, clip(rt_.gedcomReport, w - 220), DIM);
    c.text(x, y + 34, "Genealogy is kept separate from the show: simulated events are never written into these records.", DIM);
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    int yy = y + 58 - scroll_;
    c.text(x, yy, "ID            NAME                          BORN    DIED    BRANCH        CONFIDENCE    STATUS", DIM); yy += 18;
    for (auto& kv : rt_.tree.people()) {
        auto& p = kv.second;
        if (yy > y + 50 && yy < y + h) {
            bool living = p.living(2026);
            c.text(x, yy, clip(strf("%-13s %-29s %-7s %-7s %-13s %-13s %s", p.id.c_str(), p.fullName().c_str(), p.birthYear ? std::to_string(p.birthYear).c_str() : "?",
                                    p.deathYear ? std::to_string(p.deathYear).c_str() : (living ? "living" : "?"), branchName(p.branch), confidenceName(p.confidence),
                                    living ? (p.castApproved ? "living - cast approved" : "living - not cast without approval") : ""), w), living ? ACC : FG);
        }
        yy += 18;
    }
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 18 VoiceDNA
void ProducerUI::appVoices(Canvas& c, int x, int y, int w, int h) {
    c.text(x, y, "VoiceDNA: inherited voices (100/80/60/40/20% by generation from recorded anchors). All voices are synthesized locally; no voice cloning of living people without consent.", DIM);
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    int yy = y + 24 - scroll_;
    for (auto& hg : rt_.world.hgs) {
        Contestant* ct = rt_.registry.get(hg.contestantId);
        const VoiceProfile* vp = ct && !ct->personId.empty() ? rt_.voices.profile(ct->personId) : nullptr;
        if (yy > y && yy < y + h - 30) {
            panel(c, x, yy, w, 44, "");
            c.text(x + 10, yy + 6, hg.name, ACC);
            std::string info = vp ? strf("%s, generation distance %d, %d anchor influence(s), v%d%s", voiceKindName(vp->kind), vp->generationDistance, (int)vp->influences.size(), vp->version, vp->locked ? ", locked" : "")
                                  : "original fictional voice (no family-tree record)";
            c.text(x + 10, yy + 24, clip(info + strf("   pitch %.0f Hz, formant x%.2f, rate x%.2f", hg.voice.pitchHz, hg.voice.formantScale, hg.voice.rate), w - 160), FG);
            int id = hg.idx;
            button(c, x + w - 140, yy + 9, 130, 26, "Play sample", [this, id] { std::string e; if (rt_.previewVoice(id, e)) { rt_.monitorAudio = true; say("Playing VoiceDNA sample on the local speakers."); } else say(e); });
        }
        yy += 50;
    }
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 19 Casting
void ProducerUI::appCasting(Canvas& c, int x, int y, int w, int h) {
    c.textWrapped(x, y, w, "Casting report: " + rt_.castingReport, FG, FontSize::Small, 2);
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    int yy = y + 40 - scroll_;
    c.text(x, yy, "ID        NAME                      SOURCE                                   SEASONS  WINS  HOH  VETO  COMPS  NOMS", DIM); yy += 18;
    for (auto& kv : rt_.registry.all) {
        auto& ct = kv.second;
        if (yy > y + 30 && yy < y + h)
            c.text(x, yy, clip(strf("%-9s %-25s %-40s %-8d %-5d %-4d %-5d %-6d %d", ct.id.c_str(), clip(ct.name, 180).c_str(), clip(ct.sourceLabel, 300).c_str(), (int)ct.career.seasons.size(),
                                    ct.career.wins, ct.career.hohWins, ct.career.vetoWins, ct.career.compWins, ct.career.nominations), w), FG);
        yy += 18;
    }
    lastMaxScroll_ = std::max(0, yy + scroll_ - (y + h));
}

// ---------------------------------------------------------------- 20 History / Hall of Fame
void ProducerUI::appHistory(Canvas& c, int x, int y, int w, int h) {
    Json seasons = rt_.db.seasons();
    panel(c, x, y, w, 30 + 20 * std::max<int>(1, (int)seasons.size()), "Seasons");
    int yy = y + 28;
    for (auto& s : seasons.items()) {
        const Json& r = s.get("results");
        std::string res = s.get("finished").num() > 0 ? "Winner: " + r.get("winner").str("?") + "   Runner-up: " + r.get("runnerUp").str("?") : "in production";
        c.text(x + 10, yy, clip(strf("Season %d  %s  -  %s", s.get("id").i(), s.get("title").str().c_str(), res.c_str()), w - 20), FG);
        yy += 20;
    }
    yy += 16;
    panel(c, x, yy, w, y + h - yy, "Hall of Fame (career leaders across all seasons)");
    yy += 28;
    std::lock_guard<std::recursive_mutex> lk(rt_.worldMutex);
    std::vector<const Contestant*> all;
    for (auto& kv : rt_.registry.all) all.push_back(&kv.second);
    auto leader = [&](const char* label, auto key) {
        const Contestant* best = nullptr; int bv = 0;
        for (auto* ct : all) { int v = key(*ct); if (v > bv) { bv = v; best = ct; } }
        c.text(x + 10, yy, strf("%-22s %s", label, best ? strf("%s (%d)", best->name.c_str(), bv).c_str() : "- (no completed seasons yet)"), best ? FG : DIM);
        yy += 20;
    };
    leader("Most wins", [](const Contestant& c) { return c.career.wins; });
    leader("Most HOH wins", [](const Contestant& c) { return c.career.hohWins; });
    leader("Most veto wins", [](const Contestant& c) { return c.career.vetoWins; });
    leader("Most competition wins", [](const Contestant& c) { return c.career.compWins; });
    leader("Most seasons", [](const Contestant& c) { return (int)c.career.seasons.size(); });
    leader("Most jury votes", [](const Contestant& c) { return c.career.juryVotes; });
}

// ---------------------------------------------------------------- 21 Storage
void ProducerUI::appStorage(Canvas& c, int x, int y, int w, int h) {
    Json s = rt_.storageJson();
    panel(c, x, y, w, 170, "Storage");
    int yy = y + 30;
    c.text(x + 10, yy, "Runtime folder: " + s.get("runtimeDir").str(), FG); yy += 20;
    c.text(x + 10, yy, strf("DVR recordings: %.0f MB of %d MB rolling limit (%d sessions)", s.get("dvrMB").num(), s.get("dvrLimitMB").i(), s.get("dvrSessions").i()), FG);
    meter(c, x + 520, yy + 3, w - 540, 10, float(s.get("dvrMB").num() / std::max(1, s.get("dvrLimitMB").i())), ACC); yy += 20;
    c.text(x + 10, yy, strf("Episodes: %.0f MB    Network database: %.1f MB", s.get("episodesMB").num(), s.get("databaseMB").num()), FG); yy += 20;
    c.text(x + 10, yy, strf("Disk free: %.1f GB of %.1f GB", s.get("diskFreeGB").num(), s.get("diskTotalGB").num()), FG); yy += 28;
    button(c, x + 10, yy, 240, 26, "Delete old DVR sessions", [this] { say(strf("Removed %d files.", rt_.purgeOldDvr())); });
    c.text(x + 270, yy + 6, "DVR limit:", FG);
    int bx = x + 350;
    for (int mb : {1024, 2048, 4096, 8192, 16384}) { button(c, bx, yy, 74, 26, strf("%d GB", mb / 1024), [this, mb] { rt_.cfg.dvrLimitMB = mb; }, rt_.cfg.dvrLimitMB == mb); bx += 80; }
    c.text(x, y + 184, "When the limit is reached the oldest DVR segments are deleted first. Produced episodes, checkpoints and the network history are kept.", DIM);
}

// ---------------------------------------------------------------- 22 Performance
void ProducerUI::appPerformance(Canvas& c, int x, int y, int w, int h) {
    PerfStats p = rt_.perf();
    panel(c, x, y, w, 210, "Performance (measured)");
    int yy = y + 30;
    c.text(x + 10, yy, strf("Render %.1f ms/frame   Feed %.1f fps (target %d)   Frames encoded %lld", p.renderMs, p.feedFps, rt_.feedFps(), (long long)p.framesEncoded), FG); yy += 20;
    c.text(x + 10, yy, strf("Simulation %.1fx real time   sim step %.1f ms", p.simSpeed, p.simStepMs), FG); yy += 20;
    c.text(x + 10, yy, strf("CPU %.0f%% (%d cores)   Process RAM %.0f MB   System RAM %.0f / %.0f MB", p.sys.cpuPercent, p.sys.cpuCores, p.sys.procRamMB, p.sys.ramUsedMB, p.sys.ramTotalMB), FG); yy += 20;
    c.text(x + 10, yy, clip("CPU: " + p.sys.cpuName + "   GPU: " + p.sys.gpuName, w - 20), DIM); yy += 20;
    c.text(x + 10, yy, strf("Startup benchmark: %.1f ms per 640x360 frame", p.benchmarkMs), FG); yy += 20;
    meter(c, x + 10, yy, w - 20, 10, float(p.feedFps / std::max(1, rt_.feedFps())), p.feedFps >= rt_.feedFps() * 0.9 ? OK : LIVE); yy += 24;
    c.text(x + 10, yy, "Rendering runs on the CPU (multi-threaded software rasterizer); the window uses Direct3D 11 for presentation when available.", DIM);
    panel(c, x, y + 220, w, 120, "Quality mode");
    Quality q = rt_.cfg.quality;
    const char* d[] = {"Eco: 640x360 @ 12 fps, reduced detail (GT 1030 / laptops)", "Standard: 854x480 @ 15 fps", "Ultra: 1280x720 @ 20 fps"};
    Quality qs[] = {Quality::Eco, Quality::Standard, Quality::Ultra};
    for (int i = 0; i < 3; i++) {
        Quality qq = qs[i];
        button(c, x + 10, y + 248 + i * 28, 110, 24, qualityName(qq), [this, qq] { rt_.setQuality(qq); say(std::string("Quality set to ") + qualityName(qq) + "; the live encoder restarts."); }, q == qq);
        c.text(x + 130, y + 253 + i * 28, d[i], DIM);
    }
    button(c, x + w - 220, y + 248, 210, 26, "Re-run benchmark", [this] {
        double ms = rt_.benchmark(8);
        Quality nq = ms < 35 ? Quality::Ultra : ms < 70 ? Quality::Standard : Quality::Eco;
        rt_.setQuality(nq);
        say(strf("Benchmark %.1f ms/frame -> %s", ms, qualityName(nq)));
    });
}

// ---------------------------------------------------------------- 23 JARVIS & System
void ProducerUI::appJarvis(Canvas& c, int x, int y, int w, int h) {
    Json s = rt_.statusJson(false);
    panel(c, x, y, w, 150, "J.A.R.V.I.S. departments");
    int yy = y + 28;
    c.text(x + 10, yy, "Dialogue: " + s.get("llm").str() + (rt_.llm ? "" : "   (start with a local llama-server GGUF model to enable)"), FG); yy += 18;
    c.text(x + 10, yy, "Speech: ZMF VoiceDNA formant synthesizer (local)   Music: procedural score (local)", FG); yy += 18;
    c.text(x + 10, yy, "Editor: automatic episode cutting from DVR footage   Director: rule-based multi-camera switching", FG); yy += 18;
    c.text(x + 10, yy, "Competitions are resolved by physics/attribute simulation. JARVIS never chooses winners or votes.", DIM); yy += 24;
    button(c, x + 10, yy, 230, 26, rt_.cfg.synthesizeSpeech ? "Speech synthesis: ON" : "Speech synthesis: OFF", [this] { rt_.cfg.synthesizeSpeech = !rt_.cfg.synthesizeSpeech; }, rt_.cfg.synthesizeSpeech);
    button(c, x + 250, yy, 200, 26, "Save checkpoint", [this] { std::string e; say(rt_.checkpointNow(e) ? "Checkpoint saved." : e); });
    panel(c, x, y + 160, w, 74, "Security");
    c.text(x + 10, y + 188, "RTV+ answers only private-network (LAN/VPN) addresses; every API, live and episode request needs a paired-device token.", FG);
    c.text(x + 10, y + 206, "No recordings are uploaded anywhere. Executable updates are never installed automatically.", FG);
    panel(c, x, y + 244, w, h - 244, "System log");
    auto lg = rt_.log();
    int ly = y + 270;
    int maxLines = (h - 280) / 16;
    for (int i = std::max(0, (int)lg.size() - maxLines); i < (int)lg.size(); i++) { c.text(x + 10, ly, clip(lg[i], w - 20), DIM); ly += 16; }
}

} // namespace zmf
