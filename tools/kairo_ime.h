// A small focus target puts the IME client origin at the painted caret.
// Its lifetime is limited to an active field in this process's mpv window.
#include <commctrl.h>
#include <atomic>
#include <imm.h>
#pragma comment(lib,"gdi32.lib")
#pragma comment(lib,"imm32.lib")
#pragma comment(lib,"comctl32.lib")
namespace kime {
static HWND host, field;
static HHOOK watch;
static UINT refresh;
static std::atomic<int> nextX, nextY, nextH, nextWidth, nextBg, nextFg;
static COLORREF bg, fg;
static int available;
static int x, y, height;

static bool converting, draining;
static void flush_text() {
    if (converting || draining || !field || !GetWindowTextLengthW(field)) return;
    draining=true;
    wchar_t value[4097]{};
    int n=GetWindowTextW(field,value,4097);
    SetWindowTextW(field,L"");
    for (int i=0;i<n;i++) SendMessageW(host,WM_CHAR,value[i],1);
    draining=false;
}

static LRESULT CALLBACK input(HWND win, UINT msg, WPARAM w, LPARAM l,
                              UINT_PTR key, DWORD_PTR) {
    switch (msg) {
    case WM_NCHITTEST: return HTTRANSPARENT;
    case WM_IME_STARTCOMPOSITION:
        converting=true;
        SetLayeredWindowAttributes(win,bg,255,LWA_ALPHA | LWA_COLORKEY);
        break;
    case WM_IME_ENDCOMPOSITION: {
        const auto result=DefSubclassProc(win,msg,w,l);
        converting=false;
        SetLayeredWindowAttributes(win,0,0,LWA_ALPHA);
        flush_text();
        return result;
    }
    case WM_KILLFOCUS:
        if (reinterpret_cast<HWND>(w) != host && IsWindow(host))
            SendMessageW(host,msg,w,l);
        break;
    case WM_KEYDOWN: case WM_KEYUP: case WM_SYSKEYDOWN: case WM_SYSKEYUP:
        if (w == VK_PROCESSKEY || converting) break;
        [[fallthrough]];
    case WM_CHAR: case WM_UNICHAR: case WM_SYSCHAR: case WM_DEADCHAR:
        if (!converting) return SendMessageW(host,msg,w,l);
        break;
    case WM_NCDESTROY:
        RemoveWindowSubclass(win,input,key);
        if (field==win) field=nullptr;
        break;
    }
    return DefSubclassProc(win,msg,w,l);
}

static void place() {
    if (!height) return;
    RECT rc{};
    GetClientRect(host,&rc);
    int width=std::max<LONG>(1,std::min<LONG>(available,rc.right-x));
    if (!field) {
        HWND child=CreateWindowExW(WS_EX_LAYERED | WS_EX_NOACTIVATE,L"EDIT",L"",
            WS_CHILD | ES_AUTOHSCROLL,x,y,width,height,host,nullptr,GetModuleHandleW(nullptr),nullptr);
        if (!child) return;
        if (!SetWindowSubclass(child,input,1,0)) { DestroyWindow(child); return; }
        field=child;
        converting=false;
        ImmAssociateContextEx(child,nullptr,IACE_DEFAULT);
        SendMessageW(child,EM_SETLIMITTEXT,4096,0);
        SendMessageW(child,EM_SETMARGINS,EC_LEFTMARGIN | EC_RIGHTMARGIN,0);
        SetLayeredWindowAttributes(child,0,0,LWA_ALPHA);
        ShowWindow(field,SW_SHOWNOACTIVATE);
    }
    SetWindowPos(field,nullptr,x,y,width,height,SWP_NOZORDER | SWP_NOACTIVATE);
    if (GetFocus()==host) SetFocus(field);
}
static LRESULT CALLBACK player(HWND win, UINT msg, WPARAM w, LPARAM l,
                               UINT_PTR key, DWORD_PTR) {
    if (msg==WM_CTLCOLOREDIT && field && reinterpret_cast<HWND>(l)==field) {
        HDC dc=reinterpret_cast<HDC>(w);
        SetTextColor(dc,fg);
        SetBkColor(dc,bg);
        SetDCBrushColor(dc,bg);
        return reinterpret_cast<LRESULT>(GetStockObject(DC_BRUSH));
    }
    if (msg==WM_COMMAND && field && reinterpret_cast<HWND>(l)==field) {
        if (HIWORD(w)==EN_CHANGE) flush_text();
        return 0;
    }
    if (msg==WM_KILLFOCUS && field && reinterpret_cast<HWND>(w)==field) return 0;
    if (msg==WM_SETFOCUS && field && reinterpret_cast<HWND>(w)==field) return 0;
    if (msg==WM_NCDESTROY) RemoveWindowSubclass(win,player,key);
    if (msg==WM_SETFOCUS && height) PostMessageW(win,refresh,0,0);
    return DefSubclassProc(win,msg,w,l);
}

static LRESULT CALLBACK observe(int code, WPARAM w, LPARAM l) {
    if (code == HC_ACTION) {
        const auto &m=*reinterpret_cast<const CWPSTRUCT*>(l);
        if (m.hwnd==host && m.message==refresh) {
            x=nextX.load();y=nextY.load();height=nextH.load();
            available=nextWidth.load(); bg=nextBg.load(); fg=nextFg.load();
            if (height) {
                if (SetWindowSubclass(host,player,1,0)) place();
            } else {
                if (field && GetFocus()==field) SetFocus(host);
                if (field) DestroyWindow(field);
                RemoveWindowSubclass(host,player,1);
            }
        }
    }
    return CallNextHookEx(nullptr,code,w,l);
}
}
API int km_ime_field(HWND target,int cx,int cy,int h,int width,int background,int foreground) {
    using namespace kime;
    if (watch && target != host) {
        nextH=0;
        if (IsWindow(host)) SendMessageW(host,refresh,0,0);
        UnhookWindowsHookEx(watch);
        watch=nullptr;
        host=nullptr;
    }
    if (!target) return 1;
    if (!watch) {
        DWORD pid=0;
        const DWORD thread=GetWindowThreadProcessId(target,&pid);
        if (!thread || pid != GetCurrentProcessId()) return 0;
        refresh=RegisterWindowMessageW(L"KAIRO.PositionText");
        if (!refresh) return 0;
        host=target;
        watch=SetWindowsHookExW(WH_CALLWNDPROC,observe,nullptr,thread);
        if (!watch) return 0;
    }
    nextX=cx; nextY=cy; nextH=h;
    nextWidth=width; nextBg=background; nextFg=foreground;
    SendMessageW(host,refresh,0,0);
    return 1;
}
