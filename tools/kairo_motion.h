// Freeze only the outgoing control pixels, below the existing GPU icons.
// PrintWindow targets the player's own client, never an area of the desktop.
// No window pixels are written to disk or returned to Lua.
#pragma comment(lib,"gdi32.lib")
struct ClientFrame {
    HWND window{};
    int width{},height{};
    volatile LONG ready{};
    PTP_WORK work{};
    static void CALLBACK prepare(PTP_CALLBACK_INSTANCE,void* ptr,PTP_WORK) {
        auto& f=*static_cast<ClientFrame*>(ptr);
        InterlockedExchange(&f.ready,f.read(f.window,f.width,f.height) ? 1 : -1);
    }
    HDC dc{};
    HBITMAP image{};
    HGDIOBJ previous{};
    void* pixels{};
    ~ClientFrame() {
        if(work) { WaitForThreadpoolWorkCallbacks(work,TRUE); CloseThreadpoolWork(work); }
        if(previous) SelectObject(dc,previous);
        if(image) DeleteObject(image);
        if(dc) DeleteDC(dc);
    }
    bool read(HWND hwnd,int w,int h) {
        DWORD pid{};
        GetWindowThreadProcessId(hwnd,&pid);
        if(pid!=GetCurrentProcessId() || !IsWindowVisible(hwnd) || IsIconic(hwnd)) return false;
        BITMAPINFO info{};
        info.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
        info.bmiHeader.biWidth=w;
        info.bmiHeader.biHeight=-h;
        info.bmiHeader.biPlanes=1;
        info.bmiHeader.biBitCount=32;
        info.bmiHeader.biCompression=BI_RGB;
        dc=CreateCompatibleDC(nullptr);
        if(!dc) return false;
        image=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&pixels,nullptr,0);
        if(!image || !pixels) return false;
        previous=SelectObject(dc,image);
        if(!previous || !PrintWindow(hwnd,dc,PW_CLIENTONLY|PW_RENDERFULLCONTENT)) return false;
        GdiFlush();
        return true;
    }
};
// One idle-menu frame, prepared off the script thread. No recurring poll.
API HRESULT km_prime(int w,int h) {
    if(!menu) return S_FALSE;
    auto& m=*menu;
    m.prepared.reset();
    if(!w || !h || (m.canvas && m.canvas->shown)) return S_OK;
    if(w<1 || h<1 || w>8192 || h>8192 || w*h>4194304 || km_ready(w,h)!=S_OK) return S_FALSE;
    auto f=std::make_shared<ClientFrame>();
    f->window=m.hwnd; f->width=w; f->height=h;
    f->work=CreateThreadpoolWork(ClientFrame::prepare,f.get(),nullptr);
    if(!f->work) return E_OUTOFMEMORY;
    m.prepared=f;
    SubmitThreadpoolWork(f->work);
    return S_OK;
}
enum MotionKind { Focus, Page, OpenBars, CloseBars, ClosePage, Press, Popup };
API HRESULT km_transition_hz(int w,int h,const RECT* boxes,int count,int ms,int kind,double hz) {
    if(!menu) return S_FALSE;
    auto& m=*menu;
    const auto now=GetTickCount64();
    bool changed=false;
    Menu::Blend* available=nullptr;
    for(auto& b:m.blends) {
        if(b.layer && (!ms || b.until<=now)) {
            CHECK(m.scene->RemoveVisual(b.layer.Get()));
            b.layer.Reset();
            changed=true;
        }
        if(!b.layer) available=&b;
    }
    if(!ms) {
        if(changed) CHECK(m.desktop->Commit());
        return S_OK;
    }
    auto flush_if=[&](HRESULT hr){ if(changed) m.desktop->Commit(); return hr; };
    if(!available || !boxes || count<1 || count>16 || ms<1 || ms>2000 ||
       w<=0 || h<=0 || w>8192 || h>8192 || w*h>8847360 || IsIconic(m.hwnd) ||
       !IsWindowVisible(m.hwnd) || km_ready(w,h)!=S_OK) return flush_if(S_FALSE);
    unsigned area=0;
    for(int i=0;i<count;++i) {
        auto& r=boxes[i];
        if(r.left<0 || r.top<0 || r.right>w || r.bottom>h ||
           r.right<=r.left || r.bottom<=r.top) return flush_if(E_INVALIDARG);
        area+=(r.right-r.left)*(r.bottom-r.top);
    }
    if(area>4194304) return flush_if(S_FALSE);
    auto prepared=std::move(m.prepared);
    ClientFrame fresh;
    const bool cached=prepared && prepared->width==w && prepared->height==h &&
        InterlockedCompareExchange(&prepared->ready,0,0)==1;
    bool retained=m.canvas && m.canvas->shown && m.canvas->width==w && m.canvas->height==h;
    if(kind!=Press && !retained && !cached && (kind==Focus || kind==Popup || !fresh.read(m.hwnd,w,h))) return flush_if(S_FALSE);
    auto& frame=cached ? *prepared : fresh;
    // A minimized or protected swap chain can return a blank surface.
    auto pixels=static_cast<unsigned*>(frame.pixels);
    bool populated=kind==Press || retained;
    for(int i=0;i<w*h && !populated;i+=113) populated=(pixels[i]&0xffffffu)!=0;
    if(!populated || km_ready(w,h)!=S_OK) return flush_if(S_FALSE);
    ComPtr<IDCompositionVisual2> group;
    CHECK(m.desktop->CreateVisual(&group));
    for(int i=0;i<count;++i) {
        auto& r=boxes[i];
        const int width=r.right-r.left,height=r.bottom-r.top;
        ComPtr<IDCompositionSurface> surface;
        CHECK(m.desktop->CreateSurface(width,height,DXGI_FORMAT_B8G8R8A8_UNORM,retained && kind!=Press ? DXGI_ALPHA_MODE_PREMULTIPLIED : DXGI_ALPHA_MODE_IGNORE,&surface));
        POINT origin{};
        ComPtr<ID2D1DeviceContext> dc;
        CHECK(surface->BeginDraw(nullptr,IID_PPV_ARGS(&dc),&origin));
        ComPtr<ID2D1Bitmap1> bitmap;
        auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_IGNORE));
        HRESULT copied=S_OK;
        if(kind==Press) dc->Clear(D2D1::ColorF(0u,1.f));
        else if(retained){
            dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
            auto source=D2D1::RectF(float(r.left),float(r.top),float(r.right),float(r.bottom));
            auto dest=D2D1::RectF(float(origin.x),float(origin.y),float(origin.x+width),float(origin.y+height));
            dc->Clear(D2D1::ColorF(0u,0.f));
            dc->DrawBitmap(m.canvas->bitmap.Get(),&dest,1.f,D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR,&source,nullptr);
            if(m.canvas->captions){
                auto point=D2D1::Point2F(float(origin.x),float(origin.y));
                dc->DrawImage(m.canvas->captions.Get(),&point,&source);
            }
        }
        else copied=dc->CreateBitmap(D2D1::SizeU(width,height),pixels+r.top*w+r.left,w*4,props,&bitmap);
        if(bitmap && SUCCEEDED(copied)) {
            dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
            dc->DrawBitmap(bitmap.Get(),D2D1::RectF(float(origin.x),float(origin.y),
                float(origin.x+width),float(origin.y+height)),1.f,D2D1_INTERPOLATION_MODE_NEAREST_NEIGHBOR);
        }
        dc.Reset();
        CHECK(surface->EndDraw());
        CHECK(copied);
        ComPtr<IDCompositionVisual2> tile;
        CHECK(m.desktop->CreateVisual(&tile));
        CHECK(tile->SetContent(surface.Get()));
        CHECK(tile->SetOffsetX(float(r.left)));
        if(kind==CloseBars || kind==ClosePage || kind==Page) {
            const float dy=kind==CloseBars ? float(i ? height : -height) :
                           kind==ClosePage ? -float(height) : -6.f;
            const float scale=1000.f/ms;
            ComPtr<IDCompositionAnimation> offset;
            CHECK(m.desktop->CreateAnimation(&offset));
            CHECK(offset->AddCubic(0,float(r.top),0,3*dy*scale*scale,-2*dy*scale*scale*scale));
            CHECK(offset->End(ms/1000.,r.top+dy));
            CHECK(tile->SetOffsetY(offset.Get()));
        } else CHECK(tile->SetOffsetY(float(r.top)));
        CHECK(group->AddVisual(tile.Get(),TRUE,nullptr));
    }
    ComPtr<IDCompositionAnimation> fade;
    ComPtr<IDCompositionEffectGroup> effect;
    CHECK(m.desktop->CreateAnimation(&fade));
    CHECK(m.desktop->CreateEffectGroup(&effect));
    const float k=1000.f/ms;
    const float alpha=kind==Press ? .21f : 1.f;
    // Give mpv one presentation interval to publish the destination below
    // the outgoing pixels. Otherwise an expensive first paint skips shades.
    const double lead=(kind==Focus || kind==Popup) ? 1./(hz>=30 && hz<=600 ? hz : 100.) : 0.;
    if(lead) CHECK(fade->AddCubic(0,alpha,0,0,0));
    CHECK(fade->AddCubic(lead,alpha,0,-3*alpha*k*k,2*alpha*k*k*k));
    CHECK(fade->End(lead+ms/1000.,0.f));
    CHECK(effect->SetOpacity(fade.Get()));
    CHECK(group->SetEffect(effect.Get()));
    // Fade the old page underneath the live icon and cover subtree. A
    // press is the only tint that must also cover the artwork itself.
    CHECK(m.scene->AddVisual(group.Get(),kind==Press,m.root.Get()));
    available->layer=group;
    available->until=GetTickCount64()+ms+30+static_cast<ULONGLONG>(lead*1000.+.5);
    return m.desktop->Commit();
}

API HRESULT km_transition(int w,int h,const RECT* boxes,int count,int ms,int kind) {
    return km_transition_hz(w,h,boxes,count,ms,kind,100.);
}
// Independent of the music meter. Buffering may appear over that meter.
API HRESULT km_loader(float x,float y,float sx,float sy,unsigned ink,unsigned muted) {
    if(!menu) return S_FALSE;
    auto& m=*menu;
    if(m.loader) {
        CHECK(m.scene->RemoveVisual(m.loader.Get()));
        m.loader.Reset();
        if(!sx) return m.desktop->Commit();
    }
    if(!sx) return S_OK;
    if(sx<=0 || sy<=0 || sx>20 || sy>20) return E_INVALIDARG;
    ComPtr<IDCompositionVisual2> group;
    CHECK(m.desktop->CreateVisual(&group));
    CHECK(group->SetOffsetX(x));
    CHECK(group->SetOffsetY(y));
    for(int i=0;i<4;++i) {
        bool sweep=i==3;
        int w=std::max(1,int((sweep ? 52 : 3)*sx+.5f));
        int h=std::max(1,int((sweep ? 2 : 12)*sy+.5f));
        ComPtr<IDCompositionSurface> surface;
        CHECK(m.desktop->CreateSurface(w,h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&surface));
        POINT origin{};
        ComPtr<ID2D1DeviceContext> dc;
        CHECK(surface->BeginDraw(nullptr,IID_PPV_ARGS(&dc),&origin));
        dc->Clear(D2D1::ColorF(sweep ? muted : ink));
        if(sweep) {
            auto bounds=D2D1::RectF(origin.x+12*sx,float(origin.y),origin.x+40*sx,float(origin.y+h));
            dc->PushAxisAlignedClip(bounds,D2D1_ANTIALIAS_MODE_ALIASED);
            dc->Clear(D2D1::ColorF(ink));
            dc->PopAxisAlignedClip();
        }
        dc.Reset();
        CHECK(surface->EndDraw());
        ComPtr<IDCompositionVisual2> v;
        ComPtr<IDCompositionAnimation> wave;
        CHECK(m.desktop->CreateAnimation(&wave));
        CHECK(m.desktop->CreateVisual(&v));
        CHECK(v->SetContent(surface.Get()));
        if(sweep) {
            CHECK(wave->AddSinusoidal(0,72*sx,58*sx,.66845f,0));
            CHECK(v->SetOffsetX(wave.Get()));
            CHECK(v->SetOffsetY(29*sy));
        } else {
            ComPtr<IDCompositionScaleTransform> scale;
            CHECK(m.desktop->CreateScaleTransform(&scale));
            CHECK(scale->SetScaleX(1.f));
            CHECK(scale->SetCenterY(h*.5f));
            CHECK(wave->AddSinusoidal(0,2.f/3,1.f/3,1.0345f,-65.89f*i));
            CHECK(scale->SetScaleY(wave.Get()));
            CHECK(v->SetTransform(scale.Get()));
            CHECK(v->SetOffsetX((14+i*5)*sx));
            CHECK(v->SetOffsetY(9*sy));
        }
        CHECK(group->AddVisual(v.Get(),TRUE,nullptr));
    }
    CHECK(m.scene->AddVisual(group.Get(),TRUE,m.root.Get()));
    m.loader=group;
    return m.desktop->Commit();
}
