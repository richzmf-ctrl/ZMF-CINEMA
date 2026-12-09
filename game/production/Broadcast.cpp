#include "Broadcast.h"
#include "sim/Season.h"
#include "sim/Conversation.h"
#include "core/Log.h"
#include <algorithm>
#include <cmath>

namespace zmf {

Broadcast::Broadcast(World& w) : w_(w) {}

void Broadcast::initCameras() {
    cams.clear();
    for (auto& c : w_.house.cameras) {
        LiveCamera L; L.number = c.number; L.name = c.name; L.room = c.room; L.pos = c.pos; L.target = c.target; L.fov = c.fov; L.ptz = c.ptz;
        cams.push_back(L);
    }
    std::sort(cams.begin(), cams.end(), [](const LiveCamera& a, const LiveCamera& b) { return a.number < b.number; });
}

LiveCamera* Broadcast::camera(int n) { for (auto& c : cams) if (c.number == n) return &c; return nullptr; }

std::string Broadcast::roomForCamera(int n) const {
    for (auto& c : cams) if (c.number == n) return c.room;
    return "";
}

int Broadcast::occupancy(const std::string& room) const {
    int k = 0;
    for (auto& h : w_.hgs) if ((h.active || h.juror || h.inSecretRoom || h.act == Activity::Ceremony) && h.currentRoom == room) k++;
    return k;
}

// Score what is worth watching right now and pick a camera (the "director select" feed).
void Broadcast::updateDirector() {
    double now = w_.time;
    int best = director.directorPick; float bestScore = -1; int focus = -1; std::string why;
    auto camFor = [&](const std::string& room) -> int {
        int c = w_.cameraForRoom(room);
        // Prefer the close living camera for ceremonies.
        return c;
    };
    // 1) Competitions and ceremonies.
    if (w_.season) {
        if (w_.season->competition()) { best = 14; bestScore = 10; why = "competition"; }
        else if (w_.season->inCeremony()) {
            // Follow whoever is talking in the ceremony.
            for (auto it = w_.transcript.rbegin(); it != w_.transcript.rend(); ++it) {
                if (it->start > now + 0.5 || now - it->end > 4) continue;
                if (it->speaker >= 0 && it->speaker < (int)w_.hgs.size()) { focus = it->speaker; best = camFor(w_.hgs[it->speaker].currentRoom); }
                else best = 2;
                break;
            }
            if (focus < 0) best = 1;
            bestScore = 9; why = "ceremony";
        }
    }
    // 2) Active conversations (strategic/arguments rank higher), weighted by recency of speech.
    if (bestScore < 9) {
        for (auto& c : w_.convos->list()) {
            if (!c.active || c.members.empty()) continue;
            float s = 1.f + c.members.size() * 0.3f;
            if (c.strategic) s += spoilerFree ? 0.4f : 1.5f;
            if (c.lastAct == Act::Argue || c.lastAct == Act::Defend) s += 3;
            if (c.lastAct == Act::ProposeAlliance || c.lastAct == Act::AcceptAlliance || c.lastAct == Act::Reveal) s += 2;
            const Houseguest& h0 = w_.hgs[c.members[0]];
            if (h0.currentRoom == "diary") continue;
            if (s > bestScore) { bestScore = s; best = camFor(h0.currentRoom); focus = c.lastSpeaker >= 0 ? c.lastSpeaker : c.members[0]; why = c.strategic ? "strategy talk" : "conversation"; }
        }
        // Diary room sessions.
        if (w_.season && w_.season->diaryOccupant() >= 0) {
            int d = w_.season->diaryOccupant();
            if (w_.speakingUntil(d) > now && 4.f > bestScore) { bestScore = 4; best = camFor("diary"); focus = d; why = "diary room"; }
        }
        // Recent important events (hints).
        for (auto it = w_.hints.rbegin(); it != w_.hints.rend(); ++it) {
            if (now - it->time > 90) break;
            float s = it->importance * 6;
            if (s > bestScore) { bestScore = s; best = it->camera; focus = it->focus.empty() ? -1 : it->focus[0]; why = it->label; }
        }
        // Otherwise: the busiest room.
        if (bestScore < 0) {
            std::map<std::string, int> occ;
            for (auto& h : w_.hgs) if (h.active && h.act != Activity::Sleep) occ[h.currentRoom]++;
            int most = 0;
            for (auto& kv : occ) if (kv.second > most && kv.first != "diary") { most = kv.second; best = camFor(kv.first); why = "busiest room"; }
            if (most == 0) { best = 5; why = "house asleep"; }
        }
    }
    // Avoid jittery cutting: hold a shot at least 6 seconds unless something major happens.
    if (best != director.directorPick && (now - director.lastSwitch > 6 || bestScore >= 9)) {
        director.directorPick = best; director.lastSwitch = now; director.reason = why;
    }
    director.focus = focus;
    if (director.directorPick == 16) director.directorPick = 1;
}

int Broadcast::maxLayerFor(const CameraView& v) const {
    // Cutaway: a camera on the ground floor hides the floors above so the shot is not blocked by the ceiling.
    return w_.house.levelAtY(v.eye.y - 0.3f);
}

CameraView Broadcast::viewFor(int number) {
    CameraView v;
    if (number == 16) number = director.directorPick;
    LiveCamera* c = camera(number);
    if (!c) { v.eye = {18, 6, 30}; v.target = {18, 0, 10}; return v; }
    v.eye = c->pos; v.fovDeg = c->fov / std::max(0.4f, c->zoom);
    Vec3 tgt = c->target;
    // Automated tracking: aim at the followed person, or at the occupants' centroid.
    if (c->autoTrack) {
        int f = c->follow;
        if (f < 0 && director.focus >= 0 && w_.hgs[director.focus].currentRoom == c->room) f = director.focus;
        if (f >= 0 && f < (int)w_.hgs.size() && w_.hgs[f].currentRoom == c->room) {
            const Houseguest& h = w_.hgs[f];
            Vec3 head = h.pos + Vec3(0, h.seated ? 1.0f : 1.45f, 0);
            tgt = lerp(c->target, head, 0.75f);
        } else {
            Vec3 cen; int n = 0;
            for (auto& h : w_.hgs) if ((h.active || h.act == Activity::Ceremony || h.juror) && h.currentRoom == c->room) { cen += h.pos + Vec3(0, 1.1f, 0); n++; }
            if (n > 0) tgt = lerp(c->target, cen / float(n), 0.5f);
        }
    }
    // PTZ offsets.
    Vec3 d = tgt - v.eye;
    float yaw = std::atan2(d.x, d.z) + c->pan;
    float dist = d.length();
    float pitch = std::asin(clampf(d.y / std::max(0.01f, dist), -1, 1)) + c->tilt;
    v.target = v.eye + Vec3(std::sin(yaw) * std::cos(pitch), std::sin(pitch), std::cos(yaw) * std::cos(pitch)) * dist;
    v.zNear = 0.08f; v.zFar = 120;
    return v;
}

CameraView Broadcast::programView() {
    CameraView v;
    if (viewMode == ViewMode::Free) {
        v.eye = freePos; v.target = freePos + Vec3(std::sin(freeYaw) * std::cos(freePitch), std::sin(freePitch), std::cos(freeYaw) * std::cos(freePitch));
        v.fovDeg = 70; v.zNear = 0.05f; v.zFar = 150;
        return v;
    }
    if (viewMode == ViewMode::FirstPerson && firstPersonOf >= 0 && firstPersonOf < (int)w_.hgs.size()) {
        const Houseguest& h = w_.hgs[firstPersonOf];
        float eye = h.seated ? 1.15f : h.avatar.eyeHeight();
        Vec3 fwd(std::sin(h.yaw), 0, std::cos(h.yaw));
        v.eye = h.pos + Vec3(0, eye, 0) + fwd * 0.18f;
        v.target = v.eye + fwd + Vec3(0, -0.08f, 0);
        v.fovDeg = 75; v.zNear = 0.05f; v.zFar = 120;
        return v;
    }
    return viewFor(director.programCamera);
}

ListenTarget Broadcast::programListen(const ListenTarget& op) {
    ListenTarget t = op;
    if (op.mode == ListenMode::Auto) {
        t.mode = ListenMode::Room;
        if (viewMode == ViewMode::FirstPerson && firstPersonOf >= 0) { t.mode = ListenMode::Mic; t.speaker = firstPersonOf; return t; }
        CameraView v = programView();
        t.listener = v.eye;
        t.room = viewMode == ViewMode::Camera ? roomForCamera(effectiveCamera()) : w_.roomOf(Vec3(v.eye.x, w_.house.levelY(w_.house.levelAtY(v.eye.y - 0.5f)), v.eye.z));
    }
    return t;
}

void Broadcast::buildSnapshot(Snapshot& s, int cam, int lodBias, bool withMicLive) {
    bool prog = cam == 0;
    s.view = prog ? programView() : viewFor(cam);
    s.camera = prog ? (viewMode == ViewMode::Camera ? director.programCamera : 0) : cam;
    int eff = s.camera == 16 ? director.directorPick : s.camera;
    LiveCamera* c = camera(eff);
    if (prog && viewMode == ViewMode::Free) { s.camName = "FREE CAMERA (spectator)"; s.roomName = w_.roomOf(Vec3(s.view.eye.x, 0, s.view.eye.z)); }
    else if (prog && viewMode == ViewMode::FirstPerson && firstPersonOf >= 0) { s.camName = "FIRST PERSON: " + w_.hgs[firstPersonOf].first; s.roomName = w_.hgs[firstPersonOf].currentRoom; }
    else {
        s.camName = c ? strf("CAM %02d  %s", c->number, c->name.c_str()) : "CAM";
        if (s.camera == 16) s.camName = "CAM 16  DIRECTOR > " + s.camName;
        s.roomName = c ? c->room : "";
    }
    s.maxLayer = maxLayerFor(s.view);
    std::string micLive;
    if (withMicLive) { /* mic LEDs glow for whoever is speaking */ }
    w_.buildRenderScene(s.scene, s.view.eye, s.maxLayer, lodBias, micLive);
    s.clock = w_.clockString();
    s.timeScale = timeScale; s.paused = paused;
    s.phase = w_.season ? std::string(phaseName(w_.season->phase())) : "";
    s.status = w_.season ? w_.season->statusLine() : "";
    s.captionLines.clear();
    if (captions) {
        const Room* r = w_.house.room(s.roomName);
        for (auto it = w_.transcript.rbegin(); it != w_.transcript.rend() && s.captionLines.size() < 2; ++it) {
            if (it->start > w_.time || w_.time - it->end > 2.5) continue;
            bool hostLine = it->speaker == w_.hostSpeakerId();
            bool inView = hostLine || it->room == s.roomName || (r && it->room.empty());
            if (!inView) continue;
            std::string who = hostLine ? "HOST" : w_.hgs[it->speaker].first;
            s.captionLines.insert(s.captionLines.begin(), (it->whisper ? "(whispering) " : "") + who + ": " + it->text);
        }
    }
    s.board.clear();
    if (w_.season) {
        if (w_.season->hoh >= 0) s.board.push_back("HOH " + w_.hgs[w_.season->hoh].first);
        for (int n : w_.season->nominees) s.board.push_back("NOM " + w_.hgs[n].first);
        if (w_.season->vetoHolder >= 0) s.board.push_back("POV " + w_.hgs[w_.season->vetoHolder].first);
        s.comp = w_.season->competition() ? w_.season->competition()->liveState() : Json();
    }
    s.live = !paused;
    s.viewLabel = prog ? "PROGRAM" : "PREVIEW";
}

void Broadcast::renderFrame(SoftwareRenderer& r, const Snapshot& s, Image& out, bool graphics) {
    RenderSettings rs; rs.maxLayer = s.maxLayer;
    r.render(s.scene, s.view, out, rs);
    if (graphics) { Canvas c(out); drawGraphics(c, s); }
}

void Broadcast::drawGraphics(Canvas& c, const Snapshot& s) {
    int W = c.image().w, H = c.image().h;
    float k = W / 1280.f;
    FontSize fs = W >= 900 ? FontSize::Large : FontSize::Small;
    float sc = W >= 900 ? std::max(0.5f, k * 0.75f) : 1.f;
    Color blue = Color::hex(0x2f7ee0), dark(0, 0, 0, 0.55f), white(1, 1, 1);
    int pad = std::max(4, int(10 * k));
    // Top-left: camera label.
    int lh = Canvas::lineHeight(fs, sc);
    int tw = Canvas::textWidth(s.camName, fs, sc);
    c.fillRect(pad, pad, tw + pad * 2, lh + pad, dark);
    c.fillRect(pad, pad, std::max(2, int(4 * k)), lh + pad, blue);
    c.text(pad * 2, pad + pad / 2, s.camName, white, fs, sc);
    // Top-right: LIVE badge + sim timestamp (+ speed).
    std::string live = s.paused ? "PAUSED" : (s.timeScale > 1.01f ? strf("ACCELERATED x%.0f", s.timeScale) : "LIVE");
    std::string clock = s.clock;
    int lw = Canvas::textWidth(live, fs, sc), cw = Canvas::textWidth(clock, fs, sc);
    int x = W - pad - (lw + cw + pad * 4);
    c.fillRect(x, pad, lw + pad * 2, lh + pad, s.paused ? Color(0.4f, 0.4f, 0.4f) : (s.timeScale > 1.01f ? Color(0.85f, 0.55f, 0.1f) : Color(0.85f, 0.1f, 0.12f)));
    c.text(x + pad, pad + pad / 2, live, white, fs, sc);
    c.fillRect(x + lw + pad * 2, pad, cw + pad * 2, lh + pad, dark);
    c.text(x + lw + pad * 3, pad + pad / 2, clock, white, fs, sc);
    // Under the clock: season status line (small).
    if (!s.board.empty()) {
        int y = pad * 2 + lh + pad / 2;
        for (auto& b : s.board) {
            int bw = Canvas::textWidth(b, FontSize::Small, 1);
            c.fillRect(W - pad - bw - pad * 2, y, bw + pad * 2, Canvas::lineHeight() + 4, dark);
            c.text(W - pad - bw - pad, y + 2, b, b.rfind("HOH", 0) == 0 ? Color::hex(0x7fb8ff) : b.rfind("POV", 0) == 0 ? Color::hex(0xffd166) : Color::hex(0xff8080));
            y += Canvas::lineHeight() + 6;
        }
    }
    // Competition HUD.
    if (s.comp.isObject()) {
        int bw = std::min(W / 3, 420), y = pad * 3 + lh * 2;
        int rows = std::min<int>(8, (int)s.comp.get("participants").size());
        int bh = (rows + 3) * (Canvas::lineHeight() + 2) + 8;
        c.fillRect(pad, y, bw, bh, Color(0.02f, 0.05f, 0.12f, 0.75f));
        c.fillRect(pad, y, bw, 3, blue);
        double el = s.comp.get("elapsed").num();
        c.text(pad + 6, y + 6, s.comp.get("title").str() + strf("  %d:%02d", int(el) / 60, int(el) % 60), white);
        c.text(pad + 6, y + 6 + Canvas::lineHeight() + 2, s.comp.get("purpose").str() + " | " + s.comp.get("type").str() + " | leader: " + s.comp.get("leader").str(), Color::hex(0x9fc5ff));
        int yy = y + 8 + 2 * (Canvas::lineHeight() + 2);
        int i = 0;
        for (auto& p : s.comp.get("participants").items()) {
            if (i++ >= rows) break;
            bool out = p.get("out").boolean();
            Color col = out ? Color(0.6f, 0.6f, 0.6f) : white;
            c.text(pad + 6, yy, strf("%d. %s", i, p.get("name").str().c_str()), col);
            c.text(pad + bw / 2, yy, out ? "OUT" : p.get("status").str(), out ? Color(1, 0.4f, 0.4f) : Color::hex(0x9fc5ff));
            int barX = pad + bw - 70, barW = 60;
            c.fillRect(barX, yy + 3, barW, 8, Color(1, 1, 1, 0.15f));
            c.fillRect(barX, yy + 3, int(barW * saturate(p.get("progress").f())), 8, out ? Color(0.5f, 0.2f, 0.2f) : blue);
            yy += Canvas::lineHeight() + 2;
        }
        std::string com = s.comp.get("commentary").str();
        if (!com.empty()) c.textWrapped(pad + 6, yy + 2, bw - 12, com, Color::hex(0xffd166), FontSize::Small, 2);
    }
    // Captions (bottom centre).
    if (!s.captionLines.empty()) {
        int y = H - pad - int(s.captionLines.size()) * (lh + 6) - pad;
        for (auto& line : s.captionLines) {
            std::string t = line.size() > 110 ? line.substr(0, 107) + "..." : line;
            int w = Canvas::textWidth(t, fs, sc);
            if (w > W - pad * 4) { fs = FontSize::Small; sc = 1; w = Canvas::textWidth(t, fs, sc); }
            c.fillRect(W / 2 - w / 2 - pad, y - 3, w + pad * 2, Canvas::lineHeight(fs, sc) + 6, Color(0, 0, 0, 0.7f));
            c.text(W / 2 - w / 2, y, t, Color(1, 1, 0.85f), fs, sc);
            y += lh + 6;
        }
    }
    // Bottom-left network bug.
    std::string bug = "WORLDFAMILYTREE RTV+";
    c.text(pad, H - pad - Canvas::lineHeight(), bug, Color(1, 1, 1, 0.55f));
}

} // namespace zmf
