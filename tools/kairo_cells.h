// Retained cards, list rows and bilingual controls. Coordinates are device pixels.
struct CellSpec {
    int x,y,w,h;
    unsigned key,kind,top,bottom,edge;
    float pad,y1,y2,size1,size2;
    unsigned ink1,ink2;
};
static HRESULT cell_label(Menu& m,const wchar_t* family,const wchar_t* text,float width,
        float height,float size,bool center,IDWriteTextLayout** out) {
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
    CHECK(format->SetTextAlignment(center ? DWRITE_TEXT_ALIGNMENT_CENTER : DWRITE_TEXT_ALIGNMENT_LEADING));
    CHECK(format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER));
    CHECK(format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP));
    CHECK(m.fonts->CreateTextLayout(text,UINT32(wcslen(text)),format.Get(),width,height,out));
    DWRITE_TEXT_METRICS metrics{};
    CHECK((*out)->GetMetrics(&metrics));
    if(center && metrics.width>width) return S_FALSE;
    if(metrics.width>width) {
        DWRITE_TRIMMING trim{DWRITE_TRIMMING_GRANULARITY_CHARACTER,0,0};
        ComPtr<IDWriteInlineObject> dots;
        CHECK(m.fonts->CreateEllipsisTrimmingSign(format.Get(),&dots));
        CHECK((*out)->SetTrimming(&trim,dots.Get()));
    }
    return S_OK;
}
static HRESULT paint_cell(Menu& m,Cell& cell,const CellSpec& b,const wchar_t* family,
        const wchar_t* text,const wchar_t* secondary,const wchar_t* detail) {
    float w=float(b.w),h=float(b.h);
    ComPtr<IDWriteTextLayout> lines[2];
    HRESULT hr=cell_label(m,family,text,w-2*b.pad,h,b.size1,b.kind==2,&lines[0]);
    if(hr!=S_OK) return hr;
    hr=cell_label(m,secondary,detail,w-2*b.pad,h,b.size2,b.kind==2,&lines[1]);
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
        if(b.kind) {
            D2D1_GRADIENT_STOP stops[]={{0,D2D1::ColorF(b.top)},{1,D2D1::ColorF(b.bottom)}};
            ComPtr<ID2D1GradientStopCollection> colors;
            ComPtr<ID2D1LinearGradientBrush> brush;
            CHECK(dc->CreateGradientStopCollection(stops,2,&colors));
            CHECK(dc->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(
                D2D1::Point2F(0,0),D2D1::Point2F(0,h)),colors.Get(),&brush));
            dc->FillRectangle(D2D1::RectF(0,0,w,h),brush.Get());
            if(b.kind==2) dc->DrawRectangle(D2D1::RectF(.5f,.5f,w-.5f,h-.5f),ink.Get());
        }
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
    if(c.live || b.w<=0 || b.h<=0 || b.w>4096 || b.h>2048 ||
        m.cellBytes-c.bytes+b.w*b.h*4>std::min(12u<<20,m.stats.limit/2)) return S_FALSE;
    if(b.kind==1) {
        if(slot>=48) return E_INVALIDARG;
        auto& album=m.albums[slot];
        if(album.key==b.key) {m.stats.reused++;return S_OK;}
        CHECK(load_font(m,path));
        Menu::Album next;
        const float width=float(b.w)-2*b.pad;
        HRESULT hr=cell_label(m,family,text,width,float(b.h),b.size1,false,&next.lines[0]);
        if(hr!=S_OK) return hr;
        hr=cell_label(m,secondary,detail,width,float(b.h),b.size2,false,&next.lines[1]);
        if(hr!=S_OK) return hr;
        next.key=b.key;album=next;m.stats.built++;
        return S_OK;
    }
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
// Album layouts share the existing cover surface. No per-album visuals.
API HRESULT km_album_draw(unsigned slot,const CellSpec* b) {
    if(!menu || !menu->dc || !b || slot>=48) return E_INVALIDARG;
    auto& a=menu->albums[slot];
    if(a.key!=b->key) return E_UNEXPECTED;
    auto& dc=menu->dc;
    const float x=float(b->x), y=float(b->y), w=float(b->w), h=float(b->h);
    if(!menu->cardInk) CHECK(dc->CreateSolidColorBrush(D2D1::ColorF(b->edge),&menu->cardInk));
    auto& ink=menu->cardInk;
    if(!menu->cardRamp || menu->cardTop!=b->top || menu->cardBottom!=b->bottom) {
        D2D1_GRADIENT_STOP stops[]={{0,D2D1::ColorF(b->top)},{1,D2D1::ColorF(b->bottom)}};
        ComPtr<ID2D1GradientStopCollection> colors;
        CHECK(dc->CreateGradientStopCollection(stops,2,&colors));
        menu->cardRamp.Reset();
        CHECK(dc->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(
            D2D1::Point2F(x,y),D2D1::Point2F(x,y+h)),colors.Get(),&menu->cardRamp));
        menu->cardTop=b->top;menu->cardBottom=b->bottom;
    }
    auto& ramp=menu->cardRamp;
    ramp->SetStartPoint(D2D1::Point2F(x,y));ramp->SetEndPoint(D2D1::Point2F(x,y+h));
    dc->FillRectangle(D2D1::RectF(x,y,x+w,y+h),ramp.Get());
    ink->SetColor(D2D1::ColorF(b->edge));
    dc->FillRectangle(D2D1::RectF(x,y,x+w,y+std::max(1.f,b->size1*.23f)),ink.Get());
    dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
    for(int i=0;i<2;i++) if(a.lines[i]) {
        ink->SetColor(D2D1::ColorF(i ? b->ink2 : b->ink1));
        dc->DrawTextLayout(D2D1::Point2F(x+b->pad,y+(i ? b->y2 : b->y1)-h*.5f),
            a.lines[i].Get(),ink.Get(),D2D1_DRAW_TEXT_OPTIONS_CLIP);
    }
    return S_OK;
}
