// Retained controls. Only the changed visual is rebuilt or animated.
// The caller supplies the installed UI font, final device coordinates and theme colors.
struct Face { unsigned top,bottom,edge,foot,ink; };
struct Control {
    int x,y,w,h;
    float size;
    unsigned key;
    Face normal,hot;
};
static HRESULT load_font(Menu& m,const wchar_t* path) {
    if(m.bundled) return S_OK;
    if(!m.fonts) CHECK(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED,__uuidof(IDWriteFactory3),
        reinterpret_cast<IUnknown**>(m.fonts.GetAddressOf())));
    ComPtr<IDWriteFontFaceReference> file;
    CHECK(m.fonts->CreateFontFaceReference(path,nullptr,0,DWRITE_FONT_SIMULATIONS_NONE,&file));
    ComPtr<IDWriteFontSetBuilder> builder;
    CHECK(m.fonts->CreateFontSetBuilder(&builder));
    CHECK(builder->AddFontFaceReference(file.Get()));
    ComPtr<IDWriteFontSet> set;
    CHECK(builder->CreateFontSet(&set));
    return m.fonts->CreateFontCollectionFromFontSet(set.Get(),&m.bundled);
}
static HRESULT paint_face(Menu& m,IDCompositionVisual2* v,const Control& b,
                          const Face& f,IDWriteTextLayout* label) {
    ComPtr<IDCompositionSurface> layer;
    CHECK(m.desktop->CreateSurface(b.w,b.h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&layer));
    ComPtr<ID2D1DeviceContext> dc;
    POINT p{};
    CHECK(layer->BeginDraw(nullptr,IID_PPV_ARGS(&dc),&p));
    dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
    dc->SetTransform(D2D1::Matrix3x2F::Translation(float(p.x),float(p.y)));
    float w=float(b.w),h=float(b.h);
    auto fill=[&](unsigned top,unsigned bottom,float pad)->HRESULT {
        D2D1_GRADIENT_STOP stops[]={{0,D2D1::ColorF(top)},{1,D2D1::ColorF(bottom)}};
        ComPtr<ID2D1GradientStopCollection> colors;
        ComPtr<ID2D1LinearGradientBrush> brush;
        CHECK(dc->CreateGradientStopCollection(stops,2,&colors));
        CHECK(dc->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(
            D2D1::Point2F(0,0),D2D1::Point2F(0,h)),colors.Get(),&brush));
        dc->FillRectangle(D2D1::RectF(pad,pad,w-pad,h-pad),brush.Get());
        return S_OK;
    };
    dc->Clear(D2D1::ColorF(f.bottom));
    HRESULT hr=fill(f.edge,f.foot,0);
    if(SUCCEEDED(hr)) hr=fill(f.top,f.bottom,std::max(1.f,float(int(b.size/10+.5f))));
    ComPtr<ID2D1SolidColorBrush> ink;
    if(SUCCEEDED(hr)) hr=dc->CreateSolidColorBrush(D2D1::ColorF(f.ink),&ink);
    if(SUCCEEDED(hr)) {
        dc->SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
        dc->DrawTextLayout(D2D1::Point2F(0,0),label,ink.Get(),D2D1_DRAW_TEXT_OPTIONS_CLIP);
    }
    dc.Reset();
    CHECK(layer->EndDraw());
    if(FAILED(hr)) return hr;
    return v->SetContent(layer.Get());
}
static HRESULT build_panel(Menu& m,Panel& out,const Control& b,const wchar_t* path,
                           const wchar_t* family,const wchar_t* text) {
    CHECK(load_font(m,path));
    ComPtr<IDWriteTextFormat> format;
    CHECK(m.fonts->CreateTextFormat(family,m.bundled.Get(),DWRITE_FONT_WEIGHT_NORMAL,
        DWRITE_FONT_STYLE_NORMAL,DWRITE_FONT_STRETCH_NORMAL,b.size,L"",&format));
    CHECK(format->SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER));
    CHECK(format->SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER));
    CHECK(format->SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP));
    ComPtr<IDWriteTextLayout> label;
    CHECK(m.fonts->CreateTextLayout(text,UINT32(wcslen(text)),format.Get(),float(b.w),float(b.h),&label));
    DWRITE_TEXT_METRICS metrics{};
    CHECK(label->GetMetrics(&metrics));
    if(metrics.width>b.w-10 || metrics.height>b.h) return S_FALSE;
    CHECK(m.desktop->CreateVisual(&out.base));
    CHECK(m.desktop->CreateVisual(&out.lit));
    CHECK(m.desktop->CreateEffectGroup(&out.fade));
    CHECK(out.lit->SetEffect(out.fade.Get()));
    CHECK(paint_face(m,out.base.Get(),b,b.normal,label.Get()));
    CHECK(paint_face(m,out.lit.Get(),b,b.hot,label.Get()));
    CHECK(out.base->AddVisual(out.lit.Get(),TRUE,nullptr));
    out.key=b.key;
    out.x=out.y=-9999;
    m.stats.panels++;
    return S_OK;
}
API HRESULT km_panel(unsigned index,const Control* box,const wchar_t* path,const wchar_t* family,
                     const wchar_t* text,int hot,float seconds) {
    if(!menu || index>=12 || !box || !text || !family || !path) return E_INVALIDARG;
    auto& m=*menu; auto& item=m.panels[index]; const auto& b=*box;
    if(b.w<8 || b.h<8 || b.w>4096 || b.h>512 || b.w*b.h>262144) return S_FALSE;
    if(item.key!=b.key || !item.base) {
        Panel next;
        HRESULT hr=build_panel(m,next,b,path,family,text);
        if(hr!=S_OK) return hr;
        if(item.shown) CHECK(m.root->RemoveVisual(item.base.Get()));
        item=next;
    }
    if(item.x!=b.x || item.y!=b.y) {
        CHECK(item.base->SetOffsetX(float(b.x))); CHECK(item.base->SetOffsetY(float(b.y)));
        item.x=b.x;item.y=b.y;m.panelDirty=true;
    }
    if(!item.shown || item.hot!=bool(hot)) {
        const float level=hot ? 1.f : 0.f;
        if(seconds>0 && item.shown) {
            ComPtr<IDCompositionAnimation> curve;
            CHECK(m.desktop->CreateAnimation(&curve));
            const float delta=2*level-1;
            CHECK(curve->AddCubic(0,1-level,2*delta/seconds,-delta/(seconds*seconds),0));
            CHECK(curve->End(seconds,level));
            CHECK(item.fade->SetOpacity(curve.Get()));
            m.stats.hovers++;
        } else CHECK(item.fade->SetOpacity(level));
        item.hot=bool(hot);m.panelDirty=true;
    }
    if(!item.shown) { CHECK(m.root->AddVisual(item.base.Get(),TRUE,nullptr));item.shown=true; }
    m.liveMask|=1u<<index;
    return S_OK;
}
API HRESULT km_panels_end(int clear) {
    if(!menu) return S_OK;
    auto& m=*menu;
    for(unsigned i=0;i<12;i++) {
        auto& item=m.panels[i];
        if(item.shown && (clear || !(m.liveMask&(1u<<i)))) {
            CHECK(m.root->RemoveVisual(item.base.Get()));
            item.shown=false;m.panelDirty=true;
        }
    }
    m.liveMask=0;
    if(!m.panelDirty) return S_OK;
    m.panelDirty=false;
    return m.desktop->Commit();
}
