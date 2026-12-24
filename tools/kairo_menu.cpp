// Optional Windows menu layer. Calls are serialized on mpv's Lua script thread.
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <d2d1_1.h>
#include <dcomp.h>
#include <wrl/client.h>
#include <memory>
#include <dwrite_3.h>
#include <dxgi1_4.h>
#include <algorithm>
#include <unordered_map>
#include <vector>
#pragma comment(lib,"dwrite.lib")
using Microsoft::WRL::ComPtr;
#define API extern "C" __declspec(dllexport)
#define CHECK(call) do { HRESULT result=(call); if(FAILED(result)) return result; } while(0)

static void reduce_cover(const unsigned char* src,unsigned* dst) {
    for(int y0=0;y0<384;y0+=2) {
        auto a=src+y0*384*4;
        auto b=a+384*4;
        for(int i=0;i<384*4;i+=8) {
            unsigned pixel=0;
            for(int c=0;c<4;c++) {
                unsigned sum=a[i+c]+a[i+4+c]+b[i+c]+b[i+4+c];
                pixel|=((sum+2)>>2)<<(8*c);
            }
            *dst++=pixel;
        }
    }
}
// One bounded task. File I/O and resampling never touch Lua or Direct2D.
struct CoverWork {
    wchar_t path[1024]{};
    unsigned key{},pixels[192*192];
    unsigned char source[384*384*4];
    volatile LONG state{};
    PTP_WORK work{};
    static void CALLBACK run(PTP_CALLBACK_INSTANCE,void* ptr,PTP_WORK) {
        auto& c=*static_cast<CoverWork*>(ptr);
        HANDLE file=CreateFileW(c.path,GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_DELETE,
            nullptr,OPEN_EXISTING,FILE_FLAG_SEQUENTIAL_SCAN,nullptr);
        bool ok=false;
        if(file!=INVALID_HANDLE_VALUE) {
            LARGE_INTEGER size{};
            DWORD n=0;
            ok=GetFileSizeEx(file,&size) && size.QuadPart==sizeof(c.source)
                && ReadFile(file,c.source,sizeof(c.source),&n,nullptr) && n==sizeof(c.source);
            CloseHandle(file);
        }
        if(ok) reduce_cover(c.source,c.pixels);
        InterlockedExchange(&c.state,ok ? 2 : -1);
    }
    ~CoverWork() {
        if(work) { WaitForThreadpoolWorkCallbacks(work,TRUE); CloseThreadpoolWork(work); }
    }
};
struct Cell {
    ComPtr<IDCompositionVisual2> visual;
    unsigned key{},bytes{};
    int x{},y{};
    bool shown{},live{};
};
struct Metrics {
    unsigned hits{},uploads{},prefetched{},panels{},hovers{},submits{},bytes{},limit{},built{},reused{},prepared{};
};
namespace canvas { struct Canvas; }
struct Menu {
    std::shared_ptr<canvas::Canvas> canvas;
    struct Picture { ComPtr<IDCompositionVisual2> visual; ComPtr<IDCompositionSurface> surface; int w{},h{}; };
    Picture pictures[64];
    std::vector<unsigned char> picScratch;
    bool picturesDirty{};
    Metrics stats{};
    Cell cells[64];
    unsigned cellBytes{};
    std::unique_ptr<CoverWork> pending;
    bool panelDirty{};
    ComPtr<IDWriteFactory3> fonts;
    ComPtr<IDWriteFontCollection1> bundled;
    ComPtr<IDXGIAdapter3> adapter;
    ULONGLONG budgetCheck{};
    void budget() {
        auto now=GetTickCount64();
        if(now<budgetCheck) return;
        budgetCheck=now+2000;
        DXGI_QUERY_VIDEO_MEMORY_INFO info{};
        unsigned limit=24;
        if(adapter && SUCCEEDED(adapter->QueryVideoMemoryInfo(0,DXGI_MEMORY_SEGMENT_GROUP_LOCAL,&info)) && info.Budget) {
            auto freeMB=(info.Budget-std::min(info.Budget,info.CurrentUsage))>>20;
            limit=freeMB<128 ? 8 : freeMB<384 ? 16 : freeMB<1024 ? 24 : 36;
        }
        stats.limit=limit<<20;
        device->SetMaximumTextureMemory(stats.limit);
        trim(0);
    }
    HWND hwnd{};
    ComPtr<ID3D11Device> gpu;
    ComPtr<ID2D1Device> device;
    ComPtr<IDCompositionDesktopDevice> desktop;
    ComPtr<IDCompositionTarget> target;
    ComPtr<IDCompositionVisual2> scene, root, visual, meter, entry, loader;
    // At most four overlapping input changes. Old fades stay on top so
    // rapid reversals start from the currently displayed blend.
    struct Blend { ComPtr<IDCompositionVisual2> layer; ULONGLONG until{}; };
    Blend blends[6];
    std::shared_ptr<struct ClientFrame> prepared;
    ComPtr<IDCompositionSurface> bar;
    unsigned barColor{};
    int barWidth{},barHeight{};
    ComPtr<IDCompositionSurface> surface;
    ComPtr<ID2D1DeviceContext> dc, uploader;
    int width{},height{};
    struct Tile { unsigned key{}, bytes{}; unsigned long long used{}; ComPtr<ID2D1Bitmap1> image; };
    Tile tiles[192];
    std::unordered_map<unsigned,int> tileIndex;
    std::unique_ptr<unsigned[]> reduced;
    void trim(unsigned extra) {
        while(stats.bytes+extra>stats.limit && stats.bytes) {
            Tile* oldest=nullptr;
            for(auto& t:tiles) if(t.key && (!oldest || t.used<oldest->used)) oldest=&t;
            if(!oldest) break;
            tileIndex.erase(oldest->key);
            stats.bytes-=oldest->bytes;
            *oldest=Tile{};
        }
    }
    unsigned long long stamp{};
    struct Ramp { unsigned top{},bottom{}; ComPtr<ID2D1LinearGradientBrush> brush; };
    Ramp ramps[3];
    ~Menu() {
        if(dc) surface->EndDraw();
        if(target) { target->SetRoot(nullptr); desktop->Commit(); }
    }
    HRESULT init(HWND window) {
        hwnd=window;
        CHECK(D3D11CreateDevice(nullptr,D3D_DRIVER_TYPE_HARDWARE,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            nullptr,0,D3D11_SDK_VERSION,&gpu,nullptr,nullptr));
        ComPtr<IDXGIDevice> dx;
        CHECK(gpu.As(&dx));
        CHECK(D2D1CreateDevice(dx.Get(),nullptr,&device));
        ComPtr<IDXGIAdapter> base;
        if(SUCCEEDED(dx->GetAdapter(&base))) base.As(&adapter);
        budget();
        CHECK(DCompositionCreateDevice2(device.Get(),IID_PPV_ARGS(&desktop)));
        CHECK(desktop->CreateTargetForHwnd(hwnd,TRUE,&target));
        CHECK(desktop->CreateVisual(&visual));
        CHECK(desktop->CreateVisual(&root));
        CHECK(root->AddVisual(visual.Get(),TRUE,nullptr));
        CHECK(desktop->CreateVisual(&scene));
        CHECK(scene->AddVisual(root.Get(),TRUE,nullptr));
        return target->SetRoot(scene.Get());
    }
    HRESULT begin(int x,int y,int w,int h,const RECT* region=nullptr) {
        if(dc || w<=0 || h<=0 || w>8192 || h>8192 || w*h>4194304) return E_INVALIDARG;
        CHECK(gpu->GetDeviceRemovedReason());
        if(region && (!surface || w!=width || h!=height)) return S_FALSE;
        if(w!=width || h!=height) {
            surface.Reset();
            CHECK(desktop->CreateSurface(w,h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&surface));
            width=w; height=h;
        }
        CHECK(visual->SetContent(surface.Get()));
        CHECK(visual->SetOffsetX(float(x)));
        CHECK(visual->SetOffsetY(float(y)));
        POINT offset{};
        CHECK(surface->BeginDraw(region,IID_PPV_ARGS(&dc),&offset));
        dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
        dc->SetTransform(D2D1::Matrix3x2F::Translation(float(offset.x-x-(region?region->left:0)),float(offset.y-y-(region?region->top:0))));
        dc->Clear(D2D1::ColorF(0u,0.0f));
        return S_OK;
    }
};
static std::unique_ptr<Menu> menu;
static BOOL CALLBACK find_window(HWND h,LPARAM data) {
    DWORD pid{};
    GetWindowThreadProcessId(h,&pid);
    if(pid==GetCurrentProcessId() && IsWindowVisible(h) && !GetWindow(h,GW_OWNER)) {
        *reinterpret_cast<HWND*>(data)=h;
        return FALSE;
    }
    return TRUE;
}
API HRESULT km_ready(int sw,int sh) {
    HWND window=menu ? menu->hwnd : nullptr;
    if(!window) EnumWindows(find_window,reinterpret_cast<LPARAM>(&window));
    RECT r{};
    DWORD pid{};
    GetWindowThreadProcessId(window,&pid);
    if(pid!=GetCurrentProcessId() || !GetClientRect(window,&r) || r.right!=sw || r.bottom!=sh)
        return S_FALSE;
    if(!menu) {
        menu.reset(new(std::nothrow) Menu());
        if(!menu) return E_OUTOFMEMORY;
        CHECK(menu->init(window));
    }
    menu->budget();
    return menu->gpu->GetDeviceRemovedReason();
}
API HRESULT km_begin(int sw,int sh,int x,int y,int w,int h) {
    auto hr=km_ready(sw,sh);
    return hr==S_OK ? menu->begin(x,y,w,h) : hr;
}
API HRESULT km_patch(int sw,int sh,int x,int y,int w,int h,int l,int t,int r,int b) {
    if(l<0 || t<0 || r>w || b>h || l>=r || t>=b) return E_INVALIDARG;
    auto hr=km_ready(sw,sh);
    RECT region{l,t,r,b};
    return hr==S_OK ? menu->begin(x,y,w,h,&region) : hr;
}
API HRESULT km_tile(unsigned key,int x,int y,int dw,int dh,int w,int h,const void* data) {
    if(!menu || (dw && !menu->dc) || !key || w<=0 || h<=0 || w>512 || h>512) return E_INVALIDARG;
    int idx=0;
    auto found=menu->tileIndex.find(key);
    if(found!=menu->tileIndex.end()) {
        idx=found->second;
    } else {
        for(int i=1;i<192;++i) {
            if(menu->tiles[i].used<menu->tiles[idx].used) idx=i;
        }
    }
    auto* slot=&menu->tiles[idx];
    // Keep half-resolution copies for dense album cards. A larger view
    // upgrades the entry on demand. Never reduce icons or non-square tiles.
    const bool compactTile=w==384 && h==384 && dw<=192 && dh<=192;
    if(slot->key!=key || (!compactTile && slot->bytes < unsigned(w*h)*4)) {
        if(!data) return S_FALSE; // request one upload on cache miss
        auto context=menu->dc.Get();
        if(!context) {
            if(!menu->uploader) CHECK(menu->device->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE,&menu->uploader));
            context=menu->uploader.Get();
        }
        auto& tile=*slot;
        if(compactTile) {
            if(!menu->reduced) menu->reduced.reset(new(std::nothrow) unsigned[192*192]);
            if(!menu->reduced) return E_OUTOFMEMORY;
            auto src=static_cast<const unsigned char*>(data);
            auto dst=menu->reduced.get();
            reduce_cover(src,dst);
            data=menu->reduced.get();
            w=h=192;
        }
        unsigned bytes=unsigned(w*h)*4;
        if(tile.key) menu->tileIndex.erase(tile.key);
        menu->stats.bytes-=tile.bytes;
        tile=Menu::Tile{};
        menu->trim(bytes);
        auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED));
        CHECK(context->CreateBitmap(D2D1::SizeU(w,h),data,4*w,&props,&tile.image));
        tile.key=key;
        tile.bytes=bytes;
        menu->tileIndex[key]=idx;
        menu->stats.bytes+=bytes;
        menu->stats.uploads++;
        if(!dw) menu->stats.prefetched++;
    } else if(dw) menu->stats.hits++;
    slot->used=++menu->stamp;
    if(!dw) return S_OK;
    auto dest=D2D1::RectF(float(x),float(y),float(x+dw),float(y+dh));
    menu->dc->DrawBitmap(slot->image.Get(),&dest,1.f,D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC,nullptr,nullptr);
    return S_OK;
}
API HRESULT km_gradient_cached(unsigned index,float x,float y,float w,float h,unsigned top,unsigned bottom) {
    if(!menu || !menu->dc || index>=3) return E_UNEXPECTED;
    auto& ramp=menu->ramps[index];
    if(!ramp.brush || ramp.top!=top || ramp.bottom!=bottom) {
        D2D1_GRADIENT_STOP stops[]={{0,D2D1::ColorF(top)},{1,D2D1::ColorF(bottom)}};
        ComPtr<ID2D1GradientStopCollection> colors;
        CHECK(menu->dc->CreateGradientStopCollection(stops,2,&colors));
        ramp.brush.Reset();
        CHECK(menu->dc->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(
            D2D1::Point2F(x,y),D2D1::Point2F(x,y+h)),colors.Get(),&ramp.brush));
        ramp.top=top; ramp.bottom=bottom;
    } else {
        ramp.brush->SetStartPoint(D2D1::Point2F(x,y));
        ramp.brush->SetEndPoint(D2D1::Point2F(x,y+h));
    }
    menu->dc->FillRectangle(D2D1::RectF(x,y,x+w,y+h),ramp.brush.Get());
    return S_OK;
}
API HRESULT km_end() {
    if(!menu || !menu->dc) return E_UNEXPECTED;
    menu->stats.submits++;
    menu->picturesDirty=false;
    menu->dc.Reset();
    CHECK(menu->surface->EndDraw());
    return menu->desktop->Commit();
}
// The compositor drives the three bars without a frame callback or audio filter.
API HRESULT km_meter(int x,int y,int w,int h,int gap,unsigned color) {
    if(!menu || menu->dc) return E_UNEXPECTED;
    auto& m=*menu;
    if(w==0) {
        if(!m.meter) return S_OK;
        CHECK(m.root->RemoveVisual(m.meter.Get()));
        m.meter.Reset();
        return m.desktop->Commit();
    }
    if(w<1 || w>128 || h<1 || h>512) return E_INVALIDARG;
    if(!m.bar || w!=m.barWidth || h!=m.barHeight) {
        m.bar.Reset();
        CHECK(m.desktop->CreateSurface(w,h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&m.bar));
        m.barWidth=w; m.barHeight=h; m.barColor=0xffffffff;
        if(m.meter) { CHECK(m.root->RemoveVisual(m.meter.Get())); m.meter.Reset(); }
    }
    if(color!=m.barColor) {
        ComPtr<ID2D1DeviceContext> paint;
        POINT origin{};
        CHECK(m.bar->BeginDraw(nullptr,IID_PPV_ARGS(&paint),&origin));
        paint->Clear(D2D1::ColorF(color));
        paint.Reset();
        CHECK(m.bar->EndDraw());
        m.barColor=color;
    }
    if(!m.meter) {
        CHECK(m.desktop->CreateVisual(&m.meter));
        for(int i=0;i<3;i++) {
            ComPtr<IDCompositionVisual2> bar;
            ComPtr<IDCompositionScaleTransform> scale;
            ComPtr<IDCompositionAnimation> wave;
            CHECK(m.desktop->CreateVisual(&bar));
            CHECK(bar->SetContent(m.bar.Get()));
            CHECK(bar->SetOffsetX(float(i*gap)));
            CHECK(m.desktop->CreateScaleTransform(&scale));
            CHECK(scale->SetCenterY(h*.5f));
            CHECK(scale->SetScaleX(1.f));
            CHECK(m.desktop->CreateAnimation(&wave));
            CHECK(wave->AddSinusoidal(0,.63f,.35f,1.06f+i*.26f,i*119.f));
            CHECK(scale->SetScaleY(wave.Get()));
            CHECK(bar->SetTransform(scale.Get()));
            CHECK(m.meter->AddVisual(bar.Get(),TRUE,nullptr));
        }
        CHECK(m.root->AddVisual(m.meter.Get(),TRUE,nullptr));
    }
    CHECK(m.meter->SetOffsetX(float(x)));
    CHECK(m.meter->SetOffsetY(float(y)));
    return m.desktop->Commit();
}
// A small solid layer fades over the completed player. The compositor
// advances it independently of Lua and the cost of laying out a cold queue.
API HRESULT km_entry(int width,int height,unsigned color,int ms,int classic) {
    if(!menu) return S_FALSE;
    auto& m=*menu;
    if(m.entry && ms>0) {
        ComPtr<IDCompositionEffectGroup> effect;
        ComPtr<IDCompositionAnimation> fade;
        CHECK(m.desktop->CreateEffectGroup(&effect));
        CHECK(m.desktop->CreateAnimation(&fade));
        const float k=1000.f/ms;
        if(classic) CHECK(fade->AddCubic(0,.94f,-.94f*k,0,0));
        else CHECK(fade->AddCubic(0,.94f,0,-2.82f*k*k,1.88f*k*k*k));
        CHECK(fade->End(ms/1000.,0.f));
        CHECK(effect->SetOpacity(fade.Get()));
        CHECK(m.entry->SetEffect(effect.Get()));
        return m.desktop->Commit();
    }
    if(m.entry) {
        CHECK(m.scene->RemoveVisual(m.entry.Get()));
        m.entry.Reset();
        if(!ms) return m.desktop->Commit();
    }
    if(!ms) return S_OK;
    if(ms!=-1 || width<1 || height<1) return E_INVALIDARG;
    ComPtr<IDCompositionSurface> surface;
    CHECK(m.desktop->CreateSurface(2,2,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&surface));
    ComPtr<ID2D1DeviceContext> paint;
    POINT origin{};
    CHECK(surface->BeginDraw(nullptr,IID_PPV_ARGS(&paint),&origin));
    paint->Clear(D2D1::ColorF(color));
    paint.Reset();
    CHECK(surface->EndDraw());
    ComPtr<IDCompositionVisual2> curtain;
    ComPtr<IDCompositionEffectGroup> effect;
    ComPtr<IDCompositionAnimation> fade;
    CHECK(m.desktop->CreateVisual(&curtain));
    CHECK(curtain->SetContent(surface.Get()));
    CHECK(curtain->SetBitmapInterpolationMode(DCOMPOSITION_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR));
    CHECK(curtain->SetTransform(D2D1::Matrix3x2F::Scale(width*.5f,height*.5f)));
    CHECK(m.desktop->CreateEffectGroup(&effect));
    CHECK(m.desktop->CreateAnimation(&fade));
    // Always uncover the player even if a resize interrupts the first frame.
    CHECK(fade->AddCubic(0,.94f,0,0,0));
    CHECK(fade->AddCubic(.35,.94f,-9.4f,0,0));
    CHECK(fade->End(.45,0.f));
    CHECK(effect->SetOpacity(fade.Get()));
    CHECK(curtain->SetEffect(effect.Get()));
    CHECK(m.scene->AddVisual(curtain.Get(),TRUE,m.root.Get()));
    m.entry=curtain;
    return m.desktop->Commit();
}
API HRESULT km_hide() {
    if(!menu) return S_OK;
    if(menu->dc) return E_UNEXPECTED;
    if(menu->meter) { CHECK(menu->root->RemoveVisual(menu->meter.Get())); menu->meter.Reset(); }
    CHECK(menu->visual->SetContent(nullptr));
    return menu->desktop->Commit();
}
API void km_close() { menu.reset(); }
API int km_metrics2(Metrics* out) {
    if(!menu || !out) return 0;
    *out=menu->stats; return 1;
}
// Poll from the owner thread, where all GPU uploads are serialized.
API int km_prepare(unsigned key,const wchar_t* path) {
    if(!menu) return -1;
    auto& job=menu->pending;
    if(!job) {
        if(!key) return 0;
        job.reset(new(std::nothrow) CoverWork);
        if(!job) return -1;
        job->work=CreateThreadpoolWork(CoverWork::run,job.get(),nullptr);
        if(!job->work) {job.reset();return -1;}
    }
    LONG state=InterlockedCompareExchange(&job->state,0,0);
    if(state==1) return 1;
    if(state==2) { // Visible rows may evict the least recently used tile.
        if(km_tile(job->key,0,0,0,0,192,192,job->pixels)==S_OK) menu->stats.prepared++;
    }
    InterlockedExchange(&job->state,0);
    if(!key) return 0;
    if(!path || wcslen(path)>=1024 || path[0]==L'\\' || path[1]!=L':') return -1;
    if(km_tile(key,0,0,0,0,384,384,nullptr)!=S_FALSE) return 0;
    wcscpy_s(job->path,path);
    job->key=key;
    InterlockedExchange(&job->state,1);
    SubmitThreadpoolWork(job->work);
    return 1;
}
#include "kairo_panels.h"
#include "kairo_canvas.h"
#include "kairo_motion.h"
#include "kairo_cells.h"
#include "kairo_ime.h"
