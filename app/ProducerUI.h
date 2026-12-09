// WorldFamilyTree RTV - production control room UI.
// Platform independent: draws into an Image and receives input events, so the
// same UI runs in the Windows window (D3D11/GDI presenter) and in automated
// screenshot tests. Every control on screen performs a real action.
#pragma once
#include "Runtime.h"
#include "render/Image.h"
#include <functional>
#include <string>
#include <vector>

namespace zmf {

class ProducerUI {
public:
    explicit ProducerUI(Runtime& rt);
    static int appCount();
    static const char* appName(int i);

    void render(Image& out);
    void mouseMove(int x, int y) { mx_ = x; my_ = y; }
    void mouseDown(int x, int y);
    void wheel(int delta);
    void key(int code);                 // VK-style codes: arrows, digits, F11 handled by the host
    void selectApp(int i) { if (i >= 0 && i < appCount()) { app_ = i; scroll_ = 0; } }
    int currentApp() const { return app_; }
    std::string status() const { return toast_; }
    bool fullscreenProgram = false;

private:
    struct Hit { int x, y, w, h; std::function<void()> fn; };
    Runtime& rt_;
    int app_ = 0, mx_ = 0, my_ = 0, scroll_ = 0;
    int selHg_ = 0;
    std::vector<Hit> hits_, nextHits_;
    std::string toast_; double toastUntil_ = 0;
    Image prog_, prev_;
    int lastMaxScroll_ = 0;

    // widgets
    bool button(Canvas& c, int x, int y, int w, int h, const std::string& label, std::function<void()> fn, bool on = false, bool enabled = true);
    void panel(Canvas& c, int x, int y, int w, int h, const std::string& title);
    void meter(Canvas& c, int x, int y, int w, int h, float v, const Color& col);
    void say(const std::string& s);
    int listTop(int y) const { return y - scroll_; }

    // chrome
    void drawTopBar(Canvas& c, int W);
    void drawSidebar(Canvas& c, int H);

    // apps
    void appProgram(Canvas& c, int x, int y, int w, int h);
    void appMultiview(Canvas& c, int x, int y, int w, int h);
    void appCameras(Canvas& c, int x, int y, int w, int h);
    void appMixer(Canvas& c, int x, int y, int w, int h);
    void appTime(Canvas& c, int x, int y, int w, int h);
    void appHouseguests(Canvas& c, int x, int y, int w, int h);
    void appRelationships(Canvas& c, int x, int y, int w, int h);
    void appAlliances(Canvas& c, int x, int y, int w, int h);
    void appBoard(Canvas& c, int x, int y, int w, int h);
    void appCompetition(Canvas& c, int x, int y, int w, int h);
    void appTranscript(Canvas& c, int x, int y, int w, int h, bool diaryOnly);
    void appEvents(Canvas& c, int x, int y, int w, int h);
    void appEpisodes(Canvas& c, int x, int y, int w, int h);
    void appSchedule(Canvas& c, int x, int y, int w, int h);
    void appDevices(Canvas& c, int x, int y, int w, int h);
    void appFamily(Canvas& c, int x, int y, int w, int h);
    void appVoices(Canvas& c, int x, int y, int w, int h);
    void appCasting(Canvas& c, int x, int y, int w, int h);
    void appHistory(Canvas& c, int x, int y, int w, int h);
    void appStorage(Canvas& c, int x, int y, int w, int h);
    void appPerformance(Canvas& c, int x, int y, int w, int h);
    void appJarvis(Canvas& c, int x, int y, int w, int h);
};

} // namespace zmf
