#include "overlay.h"

#include <algorithm>
#include <cstring>
#include <vector>

#include "browser.h"
#include "budget.h"
#include "grade.h"
#include "gtahud.h"
#include "log.h"

namespace overlay {
namespace {
IDirect3DTexture9* g_tex = nullptr;
IDirect3DStateBlock9* g_state = nullptr;
IDirect3DTexture9* g_scene = nullptr;
IDirect3DPixelShader9* g_shader = nullptr;
bool g_failed = false;
int g_tier = 0, g_viewW = 0, g_viewH = 0;
Budget g_budget;
int g_texW = 0, g_texH = 0;
int g_bbW = 0, g_bbH = 0;
bool g_hasFrame = false;
int g_lastW = 0, g_lastH = 0;  // размер последнего кадра в g_buf (после Reset заливаем заново)
std::vector<uint8_t> g_buf;

struct Vertex {
    float x, y, z, rhw;
    float u, v;
};

void ReleaseScene() {
    if (g_scene) g_scene->Release();
    if (g_shader) g_shader->Release();
    g_scene = nullptr;
    g_shader = nullptr;
}

void Release() {
    ReleaseScene();
    g_failed = false;
    g_tier = g_bbW = g_bbH = 0;
    if (g_tex) g_tex->Release();
    if (g_state) g_state->Release();
    g_tex = nullptr;
    g_state = nullptr;
    g_texW = g_texH = 0;
    g_hasFrame = false;
}

bool Upload(IDirect3DDevice9* dev, int w, int h) {
    if (!g_tex || g_texW != w || g_texH != h) {
        if (g_tex) g_tex->Release();
        g_tex = nullptr;
        if (FAILED(dev->CreateTexture(w, h, 1, D3DUSAGE_DYNAMIC, D3DFMT_A8R8G8B8, D3DPOOL_DEFAULT, &g_tex, nullptr))) {
            Log("CreateTexture %dx%d failed", w, h);
            return false;
        }
        g_texW = w;
        g_texH = h;
    }
    D3DLOCKED_RECT lr;
    if (FAILED(g_tex->LockRect(0, &lr, nullptr, D3DLOCK_DISCARD))) return false;
    const size_t row = static_cast<size_t>(w) * 4;
    for (int y = 0; y < h; y++)
        memcpy(static_cast<uint8_t*>(lr.pBits) + static_cast<size_t>(y) * lr.Pitch, g_buf.data() + y * row, row);
    g_tex->UnlockRect(0);
    return true;
}

bool Resolve(IDirect3DDevice9* dev, IDirect3DSurface9* bb, const D3DSURFACE_DESC& d) {
    if (!g_shader && FAILED(dev->CreatePixelShader(reinterpret_cast<const DWORD*>(kGrade), &g_shader))) return false;
    if (!g_scene && FAILED(dev->CreateTexture(d.Width, d.Height, 1, D3DUSAGE_RENDERTARGET, d.Format,
                                               D3DPOOL_DEFAULT, &g_scene, nullptr))) return false;
    IDirect3DSurface9* target = nullptr;
    if (FAILED(g_scene->GetSurfaceLevel(0, &target))) return false;
    HRESULT hr = dev->StretchRect(bb, nullptr, target, nullptr, D3DTEXF_NONE);
    target->Release();
    return SUCCEEDED(hr);
}

void Draw(IDirect3DDevice9* dev, bool ui) {
    if (!g_state && FAILED(dev->CreateStateBlock(D3DSBT_ALL, &g_state))) return;
    if (FAILED(g_state->Capture())) return;
    D3DVIEWPORT9 vp = {0, 0, static_cast<DWORD>(g_bbW), static_cast<DWORD>(g_bbH), 0.f, 1.f};
    dev->SetViewport(&vp);

    dev->SetPixelShader(nullptr);
    dev->SetVertexShader(nullptr);
    dev->SetFVF(D3DFVF_XYZRHW | D3DFVF_TEX1);
    dev->SetTexture(0, g_tex);
    dev->SetTexture(1, nullptr);
    dev->SetRenderState(D3DRS_ZENABLE, FALSE);
    dev->SetRenderState(D3DRS_ZWRITEENABLE, FALSE);
    dev->SetRenderState(D3DRS_ALPHABLENDENABLE, TRUE);
    dev->SetRenderState(D3DRS_SRCBLEND, D3DBLEND_ONE);  // CEF отдаёт альфу, уже умноженную на цвет
    dev->SetRenderState(D3DRS_DESTBLEND, D3DBLEND_INVSRCALPHA);
    dev->SetRenderState(D3DRS_BLENDOP, D3DBLENDOP_ADD);
    dev->SetRenderState(D3DRS_ALPHATESTENABLE, FALSE);
    dev->SetRenderState(D3DRS_CULLMODE, D3DCULL_NONE);
    dev->SetRenderState(D3DRS_LIGHTING, FALSE);
    dev->SetRenderState(D3DRS_FOGENABLE, FALSE);
    dev->SetRenderState(D3DRS_STENCILENABLE, FALSE);
    dev->SetRenderState(D3DRS_SCISSORTESTENABLE, FALSE);
    dev->SetRenderState(D3DRS_SRGBWRITEENABLE, FALSE);
    dev->SetRenderState(D3DRS_COLORWRITEENABLE, 0xF);
    dev->SetTextureStageState(0, D3DTSS_COLOROP, D3DTOP_SELECTARG1);
    dev->SetTextureStageState(0, D3DTSS_COLORARG1, D3DTA_TEXTURE);
    dev->SetTextureStageState(0, D3DTSS_ALPHAOP, D3DTOP_SELECTARG1);
    dev->SetTextureStageState(0, D3DTSS_ALPHAARG1, D3DTA_TEXTURE);
    dev->SetTextureStageState(0, D3DTSS_TEXCOORDINDEX, 0);
    dev->SetTextureStageState(0, D3DTSS_TEXTURETRANSFORMFLAGS, D3DTTFF_DISABLE);
    dev->SetTextureStageState(1, D3DTSS_COLOROP, D3DTOP_DISABLE);
    dev->SetTextureStageState(1, D3DTSS_ALPHAOP, D3DTOP_DISABLE);
    dev->SetSamplerState(0, D3DSAMP_MINFILTER, D3DTEXF_POINT);
    dev->SetSamplerState(0, D3DSAMP_MAGFILTER, D3DTEXF_POINT);
    dev->SetSamplerState(0, D3DSAMP_MIPFILTER, D3DTEXF_NONE);
    dev->SetSamplerState(0, D3DSAMP_SRGBTEXTURE, FALSE);
    dev->SetSamplerState(0, D3DSAMP_ADDRESSU, D3DTADDRESS_CLAMP);
    dev->SetSamplerState(0, D3DSAMP_ADDRESSV, D3DTADDRESS_CLAMP);

    const float w = static_cast<float>(g_bbW) - 0.5f, h = static_cast<float>(g_bbH) - 0.5f;
    Vertex q[4] = {
        {-0.5f, -0.5f, 0.f, 1.f, 0.f, 0.f},
        {w, -0.5f, 0.f, 1.f, 1.f, 0.f},
        {-0.5f, h, 0.f, 1.f, 0.f, 1.f},
        {w, h, 0.f, 1.f, 1.f, 1.f},
    };
    if (SUCCEEDED(dev->BeginScene())) {
        if (g_tier > 0) {
            const auto& s = gtahud::settings;
            const float p[] = {
                1.f/g_bbW, 1.f/g_bbH, g_tier == 2 ? s.sharpness / 100.f : 0.f, g_tier == 2 ? 1.f : .8f,
                s.brightness / 100.f, s.contrast / 100.f, s.saturation / 100.f, 0.f
            };
            dev->SetRenderState(D3DRS_ALPHABLENDENABLE, FALSE);
            if (SUCCEEDED(dev->SetTexture(0, g_scene)) && SUCCEEDED(dev->SetPixelShader(g_shader)) &&
                SUCCEEDED(dev->SetPixelShaderConstantF(0, p, 2)))
                dev->DrawPrimitiveUP(D3DPT_TRIANGLESTRIP, 2, q, sizeof(Vertex));
        }
        if (ui) {
            dev->SetRenderState(D3DRS_ALPHABLENDENABLE, TRUE);
            dev->SetPixelShader(nullptr);
            dev->SetTexture(0, g_tex);
            if (g_texW != g_bbW) dev->SetSamplerState(0, D3DSAMP_MAGFILTER, D3DTEXF_LINEAR);
            dev->DrawPrimitiveUP(D3DPT_TRIANGLESTRIP, 2, q, sizeof(Vertex));
        }
        dev->EndScene();
    }
    g_state->Apply();
}
}  // namespace

int Tier() { return g_failed ? -1 : g_tier; }

void Present(IDirect3DDevice9* dev, bool fullPage, bool hud, int quality) {
    int tier = quality == 1 ? g_budget.Step(GetTickCount()) : quality;
    g_tier = 0;
    if (!tier && g_scene) ReleaseScene();
    IDirect3DSurface9* bb = nullptr;
    if (SUCCEEDED(dev->GetBackBuffer(0, 0, D3DBACKBUFFER_TYPE_MONO, &bb)) && bb) {
        D3DSURFACE_DESC d;
        if (SUCCEEDED(bb->GetDesc(&d))) {
            if (d.Width != static_cast<UINT>(g_bbW) || d.Height != static_cast<UINT>(g_bbH)) ReleaseScene();
            g_bbW = static_cast<int>(d.Width);
            g_bbH = static_cast<int>(d.Height);
            if (tier && !g_failed) {
                if (Resolve(dev, bb, d)) g_tier = tier;
                else {
                    Log("D3D9: postprocessing unavailable until Reset");
                    g_failed = true;
                    ReleaseScene();
                }
            }
        }
        bb->Release();
    }
    if (g_bbW <= 0 || g_bbH <= 0) return;
    // At 4K this caps the two BGRA browser buffers at 1/4 of their previous size.
    const double scale = (std::min)(1.0, (std::min)(1920.0/g_bbW, 1080.0/g_bbH));
    g_viewW = static_cast<int>(g_bbW * scale + .5);
    g_viewH = static_cast<int>(g_bbH * scale + .5);
    browser::Resize(g_viewW, g_viewH);

    int w = 0, h = 0;
    if (browser::TakeFrame(g_buf, w, h) && w > 0 && h > 0 && g_buf.size() >= static_cast<size_t>(w) * h * 4) {
        g_lastW = w;
        g_lastH = h;
        g_hasFrame = Upload(dev, w, h);
    } else if (!g_tex && g_lastW > 0) {
        g_hasFrame = Upload(dev, g_lastW, g_lastH);
    }

    // HUD occupies only the top right. Its top-left BGRA pixel is transparent.
    // Never replay an opaque menu/loading frame as HUD after F10, even if
    // the renderer stalls or the device restores the last frame after Reset.
    const bool ui = g_hasFrame && g_texW == g_viewW && g_texH == g_viewH &&
                    (fullPage || (hud && g_buf[3] == 0));
    if (ui || g_tier) Draw(dev, ui);
}

void OnLost() { Release(); }

void BackBufferSize(int& w, int& h) {
    w = g_viewW;
    h = g_viewH;
}

}  // namespace overlay
