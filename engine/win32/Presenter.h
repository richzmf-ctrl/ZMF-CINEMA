// ZMF Reality Engine - Windows window presentation.
// Direct3D 11 swap chain that uploads the CPU-rendered frame as a texture and
// draws it with a fullscreen triangle. Falls back to GDI (StretchDIBits) when no
// D3D11 device can be created (reduced-capability path, e.g. remote desktop).
#pragma once
#ifdef _WIN32
#include <windows.h>
#include <string>
#include "render/Image.h"

namespace zmf {

class Presenter {
public:
    ~Presenter();
    bool init(HWND hwnd, std::string& info);
    void resize(int w, int h);
    void present(const Image& img);
    bool usingD3D11() const { return d3d_; }
    const std::string& adapterName() const { return adapter_; }
private:
    bool initD3D(std::string& err);
    void releaseD3D();
    void presentGdi(const Image& img);
    HWND hwnd_ = nullptr;
    bool d3d_ = false;
    std::string adapter_;
    struct Impl; Impl* p_ = nullptr;
};

} // namespace zmf
#endif
