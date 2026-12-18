// Render sign text from the existing Cyrillic font atlas. This runs on the render
// thread without a second ImGui frame, camera changes or a WebView round trip.
#include "imgui.h"
#include <algorithm>
#include <cstring>

static constexpr int signSizes[][2] = {
    {32,32}, {64,32}, {64,64}, {128,32}, {128,64}, {128,128}, {256,32},
    {256,64}, {256,128}, {256,256}, {512,64}, {512,128}, {512,256}, {512,512}
};
static int signPixels = 0;
static constexpr int signBudget = 4 * 1024 * 1024;

static void BastionReleaseSign(CObject& obj, int i)
{
    if (obj.m_MaterialTextTexture[i]) {
        const auto& size = signSizes[obj.m_iMaterialSize[i] / 10 - 1];
        signPixels -= size[0] * size[1];
        RwTextureDestroy(reinterpret_cast<RwTexture*>(obj.m_MaterialTextTexture[i]));
        obj.m_MaterialTextTexture[i] = obj.m_MaterialTexture[i] = 0;
    }
    delete[] obj.m_szMaterialText[i];
    obj.m_szMaterialText[i] = nullptr;
}

void CObject::SetMaterialText(int i, char* text, int size, char*, int points, bool bold,
                              uint32_t fg, uint32_t bg, int align)
{
    if (i < 0 || i >= 16 || !text || size < 10 || size > 140 || size % 10 || align < 0 || align > 2) return;
    BastionReleaseSign(*this, i);
    m_iMaterialType[i] = MATERIAL_TYPE_TEXT;
    m_MaterialTexture[i] = 0;
    m_dwMaterialColor[i] = 0;
    m_iMaterialSize[i] = size;
    m_iMaterialFontSize[i] = std::clamp(points, 1, 255) * (bold ? -1 : 1);
    m_dwMaterialFontColor[i] = fg;
    m_dwMaterialBackColor[i] = bg;
    m_iMaterialTextAlign[i] = align;
    const auto len = strnlen(text, 2047);
    m_szMaterialText[i] = new char[len + 1];
    memcpy(m_szMaterialText[i], text, len);
    m_szMaterialText[i][len] = 0;
    m_bHasMaterialText = true;
}

static ImWchar SignGlyph(unsigned char ch)
{
    if (ch >= 192) return 0x410 + ch - 192;
    if (ch == 168 || ch == 184) return ch == 168 ? 0x401 : 0x451;
    return ch == 185 ? 0x2116 : ch;
}

static RwTexture* SignTexture(const char* text, ImFontAtlas& atlas, int w, int h,
                              int points, uint32_t fg, uint32_t bg, int align)
{
    auto* font = atlas.Fonts[0];
    const bool bold = points < 0;
    float scale = std::abs(points) / font->FontSize;
    int rows = 1;
    float maxWidth = 0, line = 0;
    for (auto p = text; *p; ++p) {
        if (*p == '\n') { ++rows; line = 0; continue; }
        if (*p != '\r') line += font->GetCharAdvance(SignGlyph(*p));
        maxWidth = std::max(maxWidth, line);
    }
    scale = std::min(scale, (h - 2) / (rows * font->FontSize));
    if (maxWidth > 0) scale = std::min(scale, (w - 4) / maxWidth);
    auto* img = RwImageCreate(w, h, 32);
    if (!img) return nullptr;
    if (!RwImageAllocatePixels(img)) { RwImageDestroy(img); return nullptr; }
    auto color = [](uint32_t argb) {
        return RwRGBA{uint8_t(argb >> 16),uint8_t(argb >> 8),uint8_t(argb),uint8_t(argb >> 24)};
    };
    RwRGBA ink = color(fg), paper = color(bg);
    auto row = [&](int y) { return reinterpret_cast<RwRGBA*>(img->cpPixels + y * img->stride); };
    for (int y = 0; y < h; ++y) std::fill_n(row(y), w, paper);

    float top = align == 1 ? (h - rows * font->FontSize * scale) / 2 : 0;
    for (auto p = text; *p; ) {
        float width = 0;
        for (auto q = p; *q && *q != '\n'; ++q)
            if (*q != '\r') width += font->GetCharAdvance(SignGlyph(*q)) * scale;
        float x = align == 1 ? (w - width)/2 : align == 2 ? w - width : 0;
        for (; *p && *p != '\n'; ++p) {
            if (*p == '\r') continue;
            const auto* g = font->FindGlyph(SignGlyph(*p));
            if (!g) continue;
            const int x0 = std::lround(x + g->X0 * scale), x1 = std::lround(x + g->X1 * scale);
            const int y0 = std::lround(top + g->Y0 * scale), y1 = std::lround(top + g->Y1 * scale);
            x += g->AdvanceX * scale;
            for (int j = std::max(y0,0); j < std::min(y1,h); ++j) {
                int v = int(atlas.TexHeight * (g->V0 + (g->V1-g->V0)*(j-y0+.5f)/(y1-y0)));
                if (v < 0 || v >= atlas.TexHeight) continue;
                for (int i = std::max(x0,0); i < std::min(x1,w); ++i) {
                    int u = int(atlas.TexWidth * (g->U0 + (g->U1-g->U0)*(i-x0+.5f)/(x1-x0)));
                    if (u < 0 || u >= atlas.TexWidth) continue;
                    int a = atlas.TexPixelsAlpha8[v * atlas.TexWidth + u] * ink.alpha / 255;
                    if (!a) continue;
                    for (int k = i; k <= i + int(bold) && k < w; ++k) {
                        auto& dest = row(j)[k];
                        int b = dest.alpha * (255-a)/255;
                        dest.red = (a*ink.red + b*dest.red)/(a+b);
                        dest.green = (a*ink.green + b*dest.green)/(a+b);
                        dest.blue = (a*ink.blue + b*dest.blue)/(a+b);
                        dest.alpha = a+b;
                    }
                }
            }
        }
        if (*p) ++p;
        top += font->FontSize * scale;
    }

    RwTexture* texture = nullptr;
    RwInt32 rw, rh, depth, format;
    if (RwImageFindRasterFormat(img, rwRASTERTYPETEXTURE, &rw, &rh, &depth, &format)) {
        auto* raster = RwRasterCreate(rw, rh, depth, format);
        if (raster && RwRasterSetFromImage(raster, img)) texture = RwTextureCreate(raster);
        if (!texture && raster) RwRasterDestroy(raster);
    }
    RwImageDestroy(img);
    if (texture) texture->filterAddressing = (texture->filterAddressing & ~0xFF) | rwFILTERLINEAR;
    return texture;
}

void CObject::ProcessMaterialText()
{
    if (!m_bHasMaterialText || !m_pEntity || !ImGui::GetCurrentContext()) return;
    auto* atlas = ImGui::GetIO().Fonts;
    if (!atlas || !atlas->TexPixelsAlpha8 || !atlas->Fonts.Size || atlas->Fonts[0]->FontSize <= 0) return;
    m_bHasMaterialText = false;
    for (int i = 0; i < 16; ++i) {
        if (!m_szMaterialText[i] || m_iMaterialType[i] != MATERIAL_TYPE_TEXT) continue;
        const auto& size = signSizes[m_iMaterialSize[i] / 10 - 1];
        const int area = size[0] * size[1];
        if (signPixels + area <= signBudget) {
            auto* tex = SignTexture(m_szMaterialText[i], *atlas, size[0], size[1], m_iMaterialFontSize[i],
                                    m_dwMaterialFontColor[i], m_dwMaterialBackColor[i], m_iMaterialTextAlign[i]);
            if (tex) {
                signPixels += area;
                m_MaterialTextTexture[i] = m_MaterialTexture[i] = reinterpret_cast<uintptr_t>(tex);
                m_dwMaterialColor[i] = 0xFFFFFFFF;
                g_BastionMaterialObjects[m_pEntity] = this;
            }
        }
        delete[] m_szMaterialText[i];
        m_szMaterialText[i] = nullptr;
    }
}
