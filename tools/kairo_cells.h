// Retained text only. Leave material gradients and borders to the shared
// renderer. Keep the reserved fields for compatibility with older profiles.
struct CellSpec {
    int x,y,w,h;
    unsigned key,kind,top,bottom,edge;
    float pad,y1,y2,size1,size2;
    unsigned ink1,ink2;
};
static HRESULT cell_label(Menu& m,const wchar_t* family,const wchar_t* text,float width,
        float height,float size,IDWriteTextLayout** out) {
    if(!text || !*text) return S_OK;
    if(!family || size<=0 || width<2) return S_FALSE;
    ComPtr<IDWriteTextFormat> format;
    auto fonts=(wcscmp(family,L"Zen Kaku Gothic New")==0 || wcscmp(family,L"IBM Plex Sans")==0) ? m.bundled.Get() : nullptr;
    if(!fonts) {
        ComPtr<IDWriteFontCollection> system;
        CHECK(m.fonts->GetSystemFontCollection(&system));
        UINT32 index;BOOL exists;
        CHECK(system->FindFamilyName(family,&index,&exists));
        if(!exists) return S_FALSE;
    }
    CHECK(m.fonts->CreateTextFormat(family,fonts,DWRITE_FONT_WEIGHT_NORMAL,
        DWRITE_FONT_STYLE_NORMAL,DWRITE_FONT_STRETCH_NORMAL,size,L"",&format));
    CHECK(format->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_LEADING));
    CHECK(format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER));
    CHECK(format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP));
    CHECK(m.fonts->CreateTextLayout(text,UINT32(wcslen(text)),format.Get(),width,height,out));
    DWRITE_TEXT_METRICS metrics{};
    CHECK((*out)->GetMetrics(&metrics));
    // Long labels use KAIRO's own scaling, clipping and ellipsis rules.
    if(metrics.width>width) return S_FALSE;
    return S_OK;
}
static HRESULT paint_cell(Menu& m,Cell& cell,const CellSpec& b,const wchar_t* family,
        const wchar_t* text,const wchar_t* secondary,const wchar_t* detail) {
    float w=float(b.w),h=float(b.h);
    ComPtr<IDWriteTextLayout> lines[2];
    HRESULT hr=cell_label(m,family,text,w-2*b.pad,h,b.size1,&lines[0]);
    if(hr!=S_OK) return hr;
    hr=cell_label(m,secondary,detail,w-2*b.pad,h,b.size2,&lines[1]);
    if(hr!=S_OK) return hr;
    ComPtr<IDCompositionSurface> surface;
    CHECK(m.desktop->CreateVisual(&cell.visual));
    CHECK(m.desktop->CreateSurface(b.w,b.h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&surface));
    ComPtr<ID2D1DeviceContext> dc;
    POINT p{};
    CHECK(surface->BeginDraw(nullptr,IID_PPV_ARGS(&dc),&p));
    dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
    dc->SetTransform(D2D1::Matrix3x2F::Translation(float(p.x),float(p.y)));
    dc->Clear(D2D1::ColorF(0u,0.f));
    auto draw=[&]()->HRESULT {
        ComPtr<ID2D1SolidColorBrush> ink;
        CHECK(dc->CreateSolidColorBrush(D2D1::ColorF(b.edge),&ink));
        dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        for(int i=0;i<2;i++) if(lines[i]) {
            ink->SetColor(D2D1::ColorF(i ? b.ink2 : b.ink1));
            dc->DrawTextLayout(D2D1::Point2F(b.pad,(i ? b.y2 : b.y1)-h*.5f),lines[i].Get(),ink.Get());
        }
        return S_OK;
    };
    hr=draw();
    dc.Reset();
    CHECK(surface->EndDraw());
    CHECK(hr);
    CHECK(cell.visual->SetContent(surface.Get()));
    cell.key=b.key;
    cell.bytes=b.w*b.h*4;
    cell.x=cell.y=-1;
    return S_OK;
}
API HRESULT km_cell(unsigned slot,const CellSpec* spec,const wchar_t* path,const wchar_t* family,
        const wchar_t* text,const wchar_t* secondary,const wchar_t* detail) {
    if(!menu || !spec || slot>=64 || !path) return E_INVALIDARG;
    auto& m=*menu;auto& c=m.cells[slot];const auto& b=*spec;
    if(b.kind!=0 || c.live || b.w<=0 || b.h<=0 || b.w>4096 || b.h>2048 ||
        m.cellBytes-c.bytes+b.w*b.h*4>std::min(12u<<20,m.stats.limit/2)) return S_FALSE;
    if(c.key!=b.key || !c.visual) {
        CHECK(load_font(m,path));
        Cell next;
        HRESULT hr=paint_cell(m,next,b,family,text,secondary,detail);
        if(hr!=S_OK) return hr;
        if(c.shown) CHECK(m.root->RemoveVisual(c.visual.Get()));
        m.cellBytes=m.cellBytes-c.bytes+next.bytes;
        c=next;
        m.stats.built++;
    } else m.stats.reused++;
    if(c.x!=b.x || c.y!=b.y) {
        CHECK(c.visual->SetOffsetX(float(b.x)));
        CHECK(c.visual->SetOffsetY(float(b.y)));
        c.x=b.x;c.y=b.y;m.panelDirty=true;
    }
    if(!c.shown) {
        CHECK(m.root->AddVisual(c.visual.Get(),TRUE,nullptr));
        c.shown=true;m.panelDirty=true;
    }
    c.live=true;
    return S_OK;
}
