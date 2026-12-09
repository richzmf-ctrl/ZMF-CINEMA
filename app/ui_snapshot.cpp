// Renders every production app of the control-room UI to BMP files without a
// window. Used by the automated checks (and handy for documentation).
#include "ProducerUI.h"
#include "core/Log.h"
#include "platform/Platform.h"
#include <cstdio>

using namespace zmf;

int main(int argc, char** argv) {
    if (argc < 4) { printf("ui_snapshot DATA_DIR RUNTIME_DIR OUT_DIR [warmup_seconds]\n"); return 2; }
    RuntimeConfig cfg; cfg.dataDir = argv[1]; cfg.runtimeDir = argv[2]; cfg.server = false; cfg.stream = false;
    cfg.timeMode = TimeMode::Accelerated; cfg.accelerated = 120; cfg.autoQuality = false; cfg.quality = Quality::Standard; cfg.seed = 7;
    double warm = argc > 4 ? atof(argv[4]) : 20;
    Runtime rt; std::string err;
    if (!rt.start(cfg, err)) { fprintf(stderr, "start failed: %s\n", err.c_str()); return 1; }
    sleepMs(int(warm * 1000));
    ProducerUI ui(rt);
    Image img(1600, 900);
    makeDirs(argv[3]);
    for (int i = 0; i < ProducerUI::appCount(); i++) {
        ui.selectApp(i);
        ui.render(img); ui.render(img);
        std::string f = joinPath(argv[3], strf("app_%02d.bmp", i + 1));
        img.saveBMP(f);
        printf("%s %s\n", f.c_str(), ProducerUI::appName(i));
    }
    rt.stop();
    return 0;
}
