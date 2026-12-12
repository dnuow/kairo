// Optional Windows menu layer. Calls are serialized on mpv's Lua script thread.
#define NOMINMAX
#include <windows.h>
#include <d3d11.h>
#include <d2d1_1.h>
#include <dcomp.h>
#include <wrl/client.h>
#include <memory>
using Microsoft::WRL::ComPtr;
#define API extern "C" __declspec(dllexport)
#define CHECK(call) do { HRESULT result=(call); if(FAILED(result)) return result; } while(0)

struct Menu {
    HWND hwnd{};
    ComPtr<ID3D11Device> gpu;
    ComPtr<ID2D1Device> device;
    ComPtr<IDCompositionDesktopDevice> desktop;
    ComPtr<IDCompositionTarget> target;
    ComPtr<IDCompositionVisual2> visual;
    ComPtr<IDCompositionSurface> surface;
    ComPtr<ID2D1DeviceContext> dc;
    int width{},height{};
    struct Tile { unsigned key{}; ComPtr<ID2D1Bitmap1> image; };
    Tile tiles[48]; // bounded cache, released on exit or mode change
    unsigned next{};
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
        CHECK(DCompositionCreateDevice2(device.Get(),IID_PPV_ARGS(&desktop)));
        CHECK(desktop->CreateTargetForHwnd(hwnd,TRUE,&target));
        CHECK(desktop->CreateVisual(&visual));
        return target->SetRoot(visual.Get());
    }
    HRESULT begin(int x,int y,int w,int h) {
        if(dc || w<=0 || h<=0 || w>8192 || h>8192 || w*h>4194304) return E_INVALIDARG;
        CHECK(gpu->GetDeviceRemovedReason());
        if(w!=width || h!=height) {
            surface.Reset();
            CHECK(desktop->CreateSurface(w,h,DXGI_FORMAT_B8G8R8A8_UNORM,DXGI_ALPHA_MODE_PREMULTIPLIED,&surface));
            width=w; height=h;
        }
        CHECK(visual->SetContent(surface.Get()));
        CHECK(visual->SetOffsetX(float(x)));
        CHECK(visual->SetOffsetY(float(y)));
        POINT offset{};
        CHECK(surface->BeginDraw(nullptr,IID_PPV_ARGS(&dc),&offset));
        dc->SetUnitMode(D2D1_UNIT_MODE_PIXELS);
        dc->SetTransform(D2D1::Matrix3x2F::Translation(float(offset.x-x),float(offset.y-y)));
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
API HRESULT km_begin(int sw,int sh,int x,int y,int w,int h) {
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
    return menu->begin(x,y,w,h);
}
API HRESULT km_tile(unsigned key,int x,int y,int dw,int dh,int w,int h,const void* data) {
    if(!menu || !menu->dc || !key || w<=0 || h<=0 || w>512 || h>512) return E_INVALIDARG;
    ID2D1Bitmap1* image=nullptr;
    for(auto& tile:menu->tiles) if(tile.key==key) { image=tile.image.Get(); break; }
    if(!image) {
        if(!data) return S_FALSE; // request one upload on cache miss
        auto& tile=menu->tiles[menu->next++ % 48];
        tile.image.Reset();
        auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED));
        CHECK(menu->dc->CreateBitmap(D2D1::SizeU(w,h),data,4*w,&props,&tile.image));
        tile.key=key; image=tile.image.Get();
    }
    auto dest=D2D1::RectF(float(x),float(y),float(x+dw),float(y+dh));
    menu->dc->DrawBitmap(image,&dest,1.f,D2D1_INTERPOLATION_MODE_HIGH_QUALITY_CUBIC,nullptr,nullptr);
    return S_OK;
}
API HRESULT km_gradient(float x,float y,float w,float h,unsigned top,unsigned bottom) {
    if(!menu || !menu->dc) return E_UNEXPECTED;
    D2D1_GRADIENT_STOP stops[]={{0,D2D1::ColorF(top)},{1,D2D1::ColorF(bottom)}};
    ComPtr<ID2D1GradientStopCollection> colors;
    ComPtr<ID2D1LinearGradientBrush> brush;
    CHECK(menu->dc->CreateGradientStopCollection(stops,2,&colors));
    CHECK(menu->dc->CreateLinearGradientBrush(D2D1::LinearGradientBrushProperties(
        D2D1::Point2F(x,y),D2D1::Point2F(x,y+h)),colors.Get(),&brush));
    menu->dc->FillRectangle(D2D1::RectF(x,y,x+w,y+h),brush.Get());
    return S_OK;
}
API HRESULT km_end() {
    if(!menu || !menu->dc) return E_UNEXPECTED;
    menu->dc.Reset();
    CHECK(menu->surface->EndDraw());
    return menu->desktop->Commit();
}
API void km_close() { menu.reset(); }
