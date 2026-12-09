// ZMF Reality Engine - Direct3D 11 / GDI presenter.
#ifdef _WIN32
#include "Presenter.h"
#include "core/Log.h"
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi.h>
#include <vector>

namespace zmf {

struct Presenter::Impl {
    ID3D11Device* dev = nullptr;
    ID3D11DeviceContext* ctx = nullptr;
    IDXGISwapChain* swap = nullptr;
    ID3D11RenderTargetView* rtv = nullptr;
    ID3D11Texture2D* tex = nullptr;
    ID3D11ShaderResourceView* srv = nullptr;
    ID3D11VertexShader* vs = nullptr;
    ID3D11PixelShader* ps = nullptr;
    ID3D11SamplerState* samp = nullptr;
    int texW = 0, texH = 0, bbW = 0, bbH = 0;
    std::vector<uint32_t> bgra;   // GDI fallback buffer
};

template <class T> static void rel(T*& p) { if (p) { p->Release(); p = nullptr; } }

static const char* kShader = R"(
Texture2D tex : register(t0);
SamplerState smp : register(s0);
struct VO { float4 pos : SV_Position; float2 uv : TEXCOORD0; };
VO vs_main(uint id : SV_VertexID) {
    VO o; float2 uv = float2((id << 1) & 2, id & 2);
    o.uv = uv; o.pos = float4(uv * float2(2, -2) + float2(-1, 1), 0, 1); return o;
}
float4 ps_main(VO i) : SV_Target { return float4(tex.Sample(smp, i.uv).rgb, 1); }
)";

Presenter::~Presenter() { releaseD3D(); delete p_; }

bool Presenter::init(HWND hwnd, std::string& info) {
    hwnd_ = hwnd;
    p_ = new Impl;
    std::string err;
    d3d_ = initD3D(err);
    if (!d3d_) { releaseD3D(); info = "Direct3D 11 unavailable (" + err + "); using GDI presentation."; }
    else info = "Direct3D 11 presenter on " + adapter_;
    ZLOG_I("%s", info.c_str());
    return true;
}

// D3D11 and the shader compiler are loaded at runtime so the application still
// starts (with GDI presentation) on systems where they are missing.
typedef HRESULT(WINAPI* PFN_CreateDev)(IDXGIAdapter*, D3D_DRIVER_TYPE, HMODULE, UINT, const D3D_FEATURE_LEVEL*, UINT, UINT,
                                       const DXGI_SWAP_CHAIN_DESC*, IDXGISwapChain**, ID3D11Device**, D3D_FEATURE_LEVEL*, ID3D11DeviceContext**);
typedef HRESULT(WINAPI* PFN_Compile)(LPCVOID, SIZE_T, LPCSTR, const D3D_SHADER_MACRO*, ID3DInclude*, LPCSTR, LPCSTR, UINT, UINT, ID3DBlob**, ID3DBlob**);

bool Presenter::initD3D(std::string& err) {
    HMODULE d3d = LoadLibraryA("d3d11.dll");
    HMODULE comp = LoadLibraryA("d3dcompiler_47.dll");
    if (!comp) comp = LoadLibraryA("d3dcompiler_43.dll");
    auto createDev = d3d ? (PFN_CreateDev)GetProcAddress(d3d, "D3D11CreateDeviceAndSwapChain") : nullptr;
    auto compile = comp ? (PFN_Compile)GetProcAddress(comp, "D3DCompile") : nullptr;
    if (!createDev) { err = "d3d11.dll not available"; return false; }
    if (!compile) { err = "d3dcompiler_47.dll not available"; return false; }
    RECT rc; GetClientRect(hwnd_, &rc);
    DXGI_SWAP_CHAIN_DESC sd = {};
    sd.BufferCount = 2;
    sd.BufferDesc.Width = std::max<LONG>(1, rc.right - rc.left);
    sd.BufferDesc.Height = std::max<LONG>(1, rc.bottom - rc.top);
    sd.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    sd.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    sd.OutputWindow = hwnd_;
    sd.SampleDesc.Count = 1;
    sd.Windowed = TRUE;
    sd.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0};
    D3D_FEATURE_LEVEL got;
    HRESULT hr = createDev(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, levels, 3, D3D11_SDK_VERSION, &sd, &p_->swap, &p_->dev, &got, &p_->ctx);
    if (FAILED(hr)) hr = createDev(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, 0, levels, 3, D3D11_SDK_VERSION, &sd, &p_->swap, &p_->dev, &got, &p_->ctx);
    if (FAILED(hr)) { err = strf("D3D11CreateDeviceAndSwapChain 0x%08lx", (unsigned long)hr); return false; }
    // Adapter name (shown in Performance & Quality).
    IDXGIDevice* dxgiDev = nullptr;
    if (SUCCEEDED(p_->dev->QueryInterface(__uuidof(IDXGIDevice), (void**)&dxgiDev))) {
        IDXGIAdapter* ad = nullptr;
        if (SUCCEEDED(dxgiDev->GetAdapter(&ad))) {
            DXGI_ADAPTER_DESC d; ad->GetDesc(&d);
            char name[256]; WideCharToMultiByte(CP_UTF8, 0, d.Description, -1, name, sizeof name, nullptr, nullptr);
            adapter_ = name;
            ad->Release();
        }
        dxgiDev->Release();
    }
    ID3DBlob *vsb = nullptr, *psb = nullptr, *eb = nullptr;
    hr = compile(kShader, strlen(kShader), "present", nullptr, nullptr, "vs_main", "vs_4_0", 0, 0, &vsb, &eb);
    if (FAILED(hr)) { err = eb ? (const char*)eb->GetBufferPointer() : "vertex shader compile failed"; rel(eb); return false; }
    hr = compile(kShader, strlen(kShader), "present", nullptr, nullptr, "ps_main", "ps_4_0", 0, 0, &psb, &eb);
    if (FAILED(hr)) { err = eb ? (const char*)eb->GetBufferPointer() : "pixel shader compile failed"; rel(eb); rel(vsb); return false; }
    p_->dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), nullptr, &p_->vs);
    p_->dev->CreatePixelShader(psb->GetBufferPointer(), psb->GetBufferSize(), nullptr, &p_->ps);
    rel(vsb); rel(psb);
    D3D11_SAMPLER_DESC smp = {};
    smp.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    smp.AddressU = smp.AddressV = smp.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    p_->dev->CreateSamplerState(&smp, &p_->samp);
    if (!p_->vs || !p_->ps || !p_->samp) { err = "shader/sampler creation failed"; return false; }
    resize(sd.BufferDesc.Width, sd.BufferDesc.Height);
    return p_->rtv != nullptr;
}

void Presenter::releaseD3D() {
    if (!p_) return;
    rel(p_->srv); rel(p_->tex); rel(p_->rtv); rel(p_->samp); rel(p_->ps); rel(p_->vs); rel(p_->swap); rel(p_->ctx); rel(p_->dev);
    p_->texW = p_->texH = 0;
}

void Presenter::resize(int w, int h) {
    if (!p_ || !p_->swap || w <= 0 || h <= 0) return;
    rel(p_->rtv);
    p_->ctx->OMSetRenderTargets(0, nullptr, nullptr);
    p_->swap->ResizeBuffers(0, w, h, DXGI_FORMAT_UNKNOWN, 0);
    ID3D11Texture2D* bb = nullptr;
    if (SUCCEEDED(p_->swap->GetBuffer(0, __uuidof(ID3D11Texture2D), (void**)&bb))) {
        p_->dev->CreateRenderTargetView(bb, nullptr, &p_->rtv);
        bb->Release();
    }
    p_->bbW = w; p_->bbH = h;
}

void Presenter::present(const Image& img) {
    if (img.w <= 0 || img.h <= 0) return;
    if (!d3d_) { presentGdi(img); return; }
    Impl& p = *p_;
    if (p.texW != img.w || p.texH != img.h) {
        rel(p.srv); rel(p.tex);
        D3D11_TEXTURE2D_DESC td = {};
        td.Width = img.w; td.Height = img.h; td.MipLevels = 1; td.ArraySize = 1;
        td.Format = DXGI_FORMAT_R8G8B8A8_UNORM; td.SampleDesc.Count = 1;
        td.Usage = D3D11_USAGE_DYNAMIC; td.BindFlags = D3D11_BIND_SHADER_RESOURCE; td.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
        if (FAILED(p.dev->CreateTexture2D(&td, nullptr, &p.tex)) || FAILED(p.dev->CreateShaderResourceView(p.tex, nullptr, &p.srv))) {
            ZLOG_W("D3D11 texture creation failed; switching to GDI presentation");
            releaseD3D(); d3d_ = false; presentGdi(img); return;
        }
        p.texW = img.w; p.texH = img.h;
    }
    D3D11_MAPPED_SUBRESOURCE m;
    if (SUCCEEDED(p.ctx->Map(p.tex, 0, D3D11_MAP_WRITE_DISCARD, 0, &m))) {
        for (int y = 0; y < img.h; y++) memcpy((uint8_t*)m.pData + size_t(y) * m.RowPitch, &img.px[size_t(y) * img.w], size_t(img.w) * 4);
        p.ctx->Unmap(p.tex, 0);
    }
    D3D11_VIEWPORT vp = {0, 0, (float)p.bbW, (float)p.bbH, 0, 1};
    p.ctx->RSSetViewports(1, &vp);
    p.ctx->OMSetRenderTargets(1, &p.rtv, nullptr);
    p.ctx->IASetInputLayout(nullptr);
    p.ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    p.ctx->VSSetShader(p.vs, nullptr, 0);
    p.ctx->PSSetShader(p.ps, nullptr, 0);
    p.ctx->PSSetShaderResources(0, 1, &p.srv);
    p.ctx->PSSetSamplers(0, 1, &p.samp);
    p.ctx->Draw(3, 0);
    HRESULT hr = p.swap->Present(1, 0);
    if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) {
        ZLOG_W("D3D11 device lost; recreating");
        releaseD3D();
        std::string err;
        d3d_ = initD3D(err);
        if (!d3d_) releaseD3D();
    }
}

void Presenter::presentGdi(const Image& img) {
    auto& b = p_->bgra;
    b.resize(size_t(img.w) * img.h);
    for (size_t i = 0; i < b.size(); i++) { uint32_t c = img.px[i]; b[i] = (c & 0xff00ff00u) | ((c & 0xff) << 16) | ((c >> 16) & 0xff); }
    BITMAPINFO bi = {};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = img.w; bi.bmiHeader.biHeight = -img.h;
    bi.bmiHeader.biPlanes = 1; bi.bmiHeader.biBitCount = 32; bi.bmiHeader.biCompression = BI_RGB;
    RECT rc; GetClientRect(hwnd_, &rc);
    HDC dc = GetDC(hwnd_);
    StretchDIBits(dc, 0, 0, rc.right, rc.bottom, 0, 0, img.w, img.h, b.data(), &bi, DIB_RGB_COLORS, SRCCOPY);
    ReleaseDC(hwnd_, dc);
}

} // namespace zmf
#endif
