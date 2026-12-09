// WorldFamilyTree RTV Network V0.1.0 - Windows production application.
// Window + input + Direct3D 11 presentation + monitor audio around the shared
// Runtime (simulation, cameras, streaming, episodes) and the control-room UI.
#ifdef _WIN32
#include <windows.h>
#include <windowsx.h>
#include <shellapi.h>
#include "Runtime.h"
#include "ProducerUI.h"
#include "win32/Presenter.h"
#include "win32/WaveOut.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include <memory>
#include <string>
#include <vector>

using namespace zmf;

namespace {
Runtime* g_rt = nullptr;
ProducerUI* g_ui = nullptr;
Presenter* g_pres = nullptr;
Image g_frame;
bool g_quit = false;
WINDOWPLACEMENT g_prevPlacement = {sizeof(WINDOWPLACEMENT)};

void toggleBorderlessFullscreen(HWND hwnd) {
    DWORD style = GetWindowLong(hwnd, GWL_STYLE);
    if (style & WS_OVERLAPPEDWINDOW) {
        MONITORINFO mi = {sizeof(mi)};
        if (GetWindowPlacement(hwnd, &g_prevPlacement) && GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
            SetWindowLong(hwnd, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
            SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top, mi.rcMonitor.right - mi.rcMonitor.left, mi.rcMonitor.bottom - mi.rcMonitor.top, SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
        }
    } else {
        SetWindowLong(hwnd, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
        SetWindowPlacement(hwnd, &g_prevPlacement);
        SetWindowPos(hwnd, nullptr, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    }
}

LRESULT CALLBACK wndProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    switch (msg) {
        case WM_SIZE:
            if (g_pres && LOWORD(lp) > 0 && HIWORD(lp) > 0) g_pres->resize(LOWORD(lp), HIWORD(lp));
            return 0;
        case WM_MOUSEMOVE: if (g_ui) g_ui->mouseMove(GET_X_LPARAM(lp), GET_Y_LPARAM(lp)); return 0;
        case WM_LBUTTONDOWN: if (g_ui) g_ui->mouseDown(GET_X_LPARAM(lp), GET_Y_LPARAM(lp)); return 0;
        case WM_MOUSEWHEEL: if (g_ui) g_ui->wheel(GET_WHEEL_DELTA_WPARAM(wp) / 2); return 0;
        case WM_KEYDOWN:
            if (!g_ui) return 0;
            if (wp == VK_F11) { g_ui->fullscreenProgram = !g_ui->fullscreenProgram; toggleBorderlessFullscreen(hwnd); }
            else if (wp == VK_ESCAPE && g_ui->fullscreenProgram) { g_ui->fullscreenProgram = false; toggleBorderlessFullscreen(hwnd); }
            else g_ui->key((int)wp);
            return 0;
        case WM_ERASEBKGND: return 1;
        case WM_CLOSE: g_quit = true; return 0;
        case WM_DESTROY: PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

std::string narrow(const wchar_t* w) {
    int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    std::string s(n > 0 ? n - 1 : 0, '\0');
    if (n > 1) WideCharToMultiByte(CP_UTF8, 0, w, -1, &s[0], n, nullptr, nullptr);
    return s;
}

void paintSplash(HWND hwnd, const char* text) {
    HDC dc = GetDC(hwnd);
    RECT rc; GetClientRect(hwnd, &rc);
    HBRUSH b = CreateSolidBrush(RGB(11, 13, 20));
    FillRect(dc, &rc, b); DeleteObject(b);
    SetBkMode(dc, TRANSPARENT); SetTextColor(dc, RGB(245, 182, 56));
    TextOutA(dc, 40, 40, "WORLDFAMILYTREE RTV COMPETITION NETWORK V0.1.0", 46);
    SetTextColor(dc, RGB(233, 236, 245));
    TextOutA(dc, 40, 70, text, (int)strlen(text));
    ReleaseDC(hwnd, dc);
}
} // namespace

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE, PWSTR, int show) {
    // Per-monitor DPI awareness keeps the UI crisp on high-DPI laptops.
    if (HMODULE u = LoadLibraryA("user32.dll")) {
        typedef BOOL(WINAPI * SetCtx)(HANDLE);
        if (auto f = (SetCtx)GetProcAddress(u, "SetProcessDpiAwarenessContext")) f((HANDLE)-4);
    }
    RuntimeConfig cfg;
    int argc = 0;
    LPWSTR* wargv = CommandLineToArgvW(GetCommandLineW(), &argc);
    for (int i = 1; i < argc; i++) {
        std::string a = narrow(wargv[i]);
        auto next = [&]() { return i + 1 < argc ? narrow(wargv[++i]) : std::string(); };
        if (a == "--data") cfg.dataDir = next();
        else if (a == "--runtime") cfg.runtimeDir = next();
        else if (a == "--gedcom") cfg.gedcomPath = next();
        else if (a == "--cast") cfg.castSize = atoi(next().c_str());
        else if (a == "--port") cfg.port = atoi(next().c_str());
        else if (a == "--eco") { cfg.autoQuality = false; cfg.quality = Quality::Eco; }
        else if (a == "--standard") { cfg.autoQuality = false; cfg.quality = Quality::Standard; }
        else if (a == "--ultra") { cfg.autoQuality = false; cfg.quality = Quality::Ultra; }
        else if (a == "--accelerated") cfg.timeMode = TimeMode::Accelerated;
        else if (a == "--no-stream") cfg.stream = false;
        else if (a == "--no-server") cfg.server = false;
        else if (a == "--llm") cfg.useLLM = true;
        else if (a == "--fresh") cfg.resume = false;
    }
    LocalFree(wargv);

    WNDCLASSEXW wc = {sizeof(wc)};
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = wndProc;
    wc.hInstance = inst;
    wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
    wc.hIcon = LoadIconW(inst, MAKEINTRESOURCEW(1));
    wc.lpszClassName = L"WorldFamilyTreeRTV";
    RegisterClassExW(&wc);
    HWND hwnd = CreateWindowExW(0, wc.lpszClassName, L"WorldFamilyTree RTV Competition Network V0.1.0", WS_OVERLAPPEDWINDOW,
                                CW_USEDEFAULT, CW_USEDEFAULT, 1600, 900, nullptr, nullptr, inst, nullptr);
    if (!hwnd) return 1;
    ShowWindow(hwnd, show == SW_SHOWMINIMIZED ? SW_SHOWNORMAL : show);
    UpdateWindow(hwnd);
    paintSplash(hwnd, "Starting the ZMF Reality Engine: loading the house, family tree and cast, running the benchmark...");

    Runtime rt;
    std::string err;
    if (!rt.start(cfg, err)) {
        std::string m = "WorldFamilyTree RTV could not start:\n\n" + err + "\n\nSee the Troubleshooting Guide in the docs folder.";
        MessageBoxA(hwnd, m.c_str(), "WorldFamilyTree RTV", MB_ICONERROR);
        return 1;
    }
    ProducerUI ui(rt);
    Presenter pres;
    std::string pinfo;
    pres.init(hwnd, pinfo);
    rt.note(pinfo);
    g_rt = &rt; g_ui = &ui; g_pres = &pres;
    WaveOutPlayer audio;
    rt.monitorAudio = true;
    audio.start([&rt](float* d, size_t n) { rt.pullMonitorAudio(d, n); }, AUDIO_RATE);

    MSG msg;
    double nextFrame = nowSeconds();
    while (!g_quit) {
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) g_quit = true;
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        if (g_quit) break;
        double now = nowSeconds();
        if (now < nextFrame) { Sleep(std::max(1, int((nextFrame - now) * 1000))); continue; }
        nextFrame = now + 1.0 / 30.0;
        RECT rc; GetClientRect(hwnd, &rc);
        int w = std::max<LONG>(320, rc.right - rc.left), h = std::max<LONG>(240, rc.bottom - rc.top);
        if (IsIconic(hwnd)) continue;
        if (g_frame.w != w || g_frame.h != h) g_frame.resize(w, h);
        ui.render(g_frame);
        pres.present(g_frame);
    }
    paintSplash(hwnd, "Saving a checkpoint and stopping the live feeds...");
    audio.stop();
    g_ui = nullptr; g_pres = nullptr;
    rt.stop();
    g_rt = nullptr;
    DestroyWindow(hwnd);
    return 0;
}
#endif
