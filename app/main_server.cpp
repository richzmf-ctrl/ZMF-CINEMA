// WorldFamilyTree RTV - headless network server (no window): runs the living
// house, live feeds, RTV+ streaming and episode production. Also used for the
// automated acceptance run on machines without a display.
#include "Runtime.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include <atomic>
#include <csignal>
#include <cstdio>
#include <cstring>

using namespace zmf;
static std::atomic<bool> g_quit{false};
static void onSignal(int) { g_quit = true; }

static void usage() {
    printf("zmf_rtv_server [options]\n"
           "  --data DIR            content directory (houses, sample GEDCOM, web app)\n"
           "  --runtime DIR         writable state directory\n"
           "  --gedcom FILE         import a GEDCOM for casting (default: labelled demo family)\n"
           "  --cast N              houseguests (8-24, default 12)\n"
           "  --seed N              deterministic season seed\n"
           "  --mode reality|accelerated|broadcast|pause\n"
           "  --speed X             acceleration factor (default 60)\n"
           "  --quality eco|standard|ultra   (default: benchmark)\n"
           "  --port N              RTV+ port (default 8642)\n"
           "  --no-stream           do not run the live encoder\n"
           "  --llm                 use a local llama-server on 127.0.0.1:8080 if available\n"
           "  --fresh               ignore checkpoints and cast a new season\n"
           "  --run-seconds N       stop after N wall seconds (tests)\n"
           "  --pair-code           print the current device pairing code and keep running\n");
}

int main(int argc, char** argv) {
    RuntimeConfig cfg;
    double runSeconds = 0;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() -> std::string { return i + 1 < argc ? argv[++i] : ""; };
        if (a == "--data") cfg.dataDir = next();
        else if (a == "--runtime") cfg.runtimeDir = next();
        else if (a == "--gedcom") cfg.gedcomPath = next();
        else if (a == "--cast") cfg.castSize = atoi(next().c_str());
        else if (a == "--seed") cfg.seed = strtoull(next().c_str(), nullptr, 10);
        else if (a == "--mode") { std::string m = next(); cfg.timeMode = m == "accelerated" ? TimeMode::Accelerated : m == "broadcast" ? TimeMode::Broadcast : m == "pause" ? TimeMode::Pause : TimeMode::Reality; }
        else if (a == "--speed") cfg.accelerated = (float)atof(next().c_str());
        else if (a == "--quality") { std::string q = next(); cfg.autoQuality = false; cfg.quality = q == "ultra" ? Quality::Ultra : q == "standard" ? Quality::Standard : Quality::Eco; }
        else if (a == "--port") cfg.port = atoi(next().c_str());
        else if (a == "--no-stream") cfg.stream = false;
        else if (a == "--llm") cfg.useLLM = true;
        else if (a == "--fresh") cfg.resume = false;
        else if (a == "--run-seconds") runSeconds = atof(next().c_str());
        else if (a == "--episode-minutes") cfg.episodeMinutes = atoi(next().c_str());
        else if (a == "--help" || a == "-h") { usage(); return 0; }
        else if (a == "--pair-code") {}
        else { printf("unknown option %s\n", a.c_str()); usage(); return 2; }
    }
    signal(SIGINT, onSignal);
    signal(SIGTERM, onSignal);
    Runtime rt;
    std::string err;
    if (!rt.start(cfg, err)) { fprintf(stderr, "startup failed: %s\n", err.c_str()); return 1; }
    if (!rt.serverRunning()) { fprintf(stderr, "RTV+ server could not listen on port %d (already in use?). Stopping.\n", cfg.port); rt.stop(); return 1; }
    printf("WorldFamilyTree RTV Network V0.1.0 running.\nRTV+ address: %s\nPairing code: %s (valid 10 minutes, single use)\n", rt.lanUrl().c_str(), rt.pairingCode().c_str());
    fflush(stdout);
    double t0 = nowSeconds(), lastStatus = 0;
    while (!g_quit) {
        sleepMs(200);
        if (runSeconds > 0 && nowSeconds() - t0 > runSeconds) break;
        if (nowSeconds() - lastStatus > 30) {
            lastStatus = nowSeconds();
            Json s = rt.statusJson(false);
            printf("[%s] %s | %s | x%.0f | %s\n", s.get("clock").str().c_str(), s.get("phase").str().c_str(), s.get("liveLabel").str().c_str(),
                   s.get("timeScale").num(), s.get("episodeStatus").str().c_str());
            fflush(stdout);
        }
    }
    rt.stop();
    return 0;
}
