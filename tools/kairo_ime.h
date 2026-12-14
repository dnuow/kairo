// IME positioning for mpv's custom-drawn fields. All window procedures
// below run on our own player thread. No keyboard messages are intercepted.
#include <commctrl.h>
#include <imm.h>
#include <atomic>
#pragma comment(lib,"comctl32.lib")
namespace kime {
static HWND host, composing;
static HHOOK watch;
static UINT refresh;
static std::atomic<int> nextX, nextY, nextH;
static int x, y, height;

static LRESULT CALLBACK text_window(HWND win, UINT msg, WPARAM w, LPARAM l,
                                     UINT_PTR key, DWORD_PTR) {
    if (msg == WM_WINDOWPOSCHANGING && l && height && GetFocus() == host) {
        auto pos = reinterpret_cast<WINDOWPOS*>(l);
        if (!(pos->flags & SWP_NOMOVE)) {
            POINT pt{x,y};
            if (ClientToScreen(host,&pt)) {
                pos->x = pt.x;
                pos->y = pt.y;
            }
        }
    }
    if (msg == WM_NCDESTROY) {
        RemoveWindowSubclass(win,text_window,key);
        if (win == composing) composing = nullptr;
    }
    return DefSubclassProc(win,msg,w,l);
}
static LRESULT CALLBACK player(HWND win, UINT msg, WPARAM w, LPARAM l,
                               UINT_PTR key, DWORD_PTR) {
    if (msg == WM_IME_REQUEST && w == IMR_QUERYCHARPOSITION && l && height) {
        auto p = reinterpret_cast<IMECHARPOSITION*>(l);
        if (p->dwSize >= sizeof(*p)) {
            p->pt = {x,y};
            ClientToScreen(win,&p->pt);
            p->cLineHeight = height;
            GetClientRect(win,&p->rcDocument);
            MapWindowPoints(win,nullptr,reinterpret_cast<POINT*>(&p->rcDocument),2);
            return TRUE;
        }
    }
    if (msg == WM_NCDESTROY) RemoveWindowSubclass(win,player,key);
    return DefSubclassProc(win,msg,w,l);
}
static LRESULT CALLBACK observe(int code, WPARAM w, LPARAM l) {
    if (code == HC_ACTION) {
        const auto &m = *reinterpret_cast<const CWPSTRUCT*>(l);
        if (m.hwnd == host && m.message == refresh) {
            x=nextX.load(); y=nextY.load(); height=nextH.load();
            if (height) {
                SetWindowSubclass(host,player,1,0);
            } else {
                RemoveWindowSubclass(host,player,1);
                if (composing) RemoveWindowSubclass(composing,text_window,1);
                composing=nullptr;
            }
        } else if (height && m.hwnd != host && m.hwnd != composing &&
                   (m.message == WM_CREATE || m.message == WM_WINDOWPOSCHANGING ||
                    m.message == WM_SHOWWINDOW)) {
            wchar_t cls[64]{};
            if (GetClassNameW(m.hwnd,cls,64) && !wcscmp(cls,L"MSCTFIME Composition")) {
                if (composing) RemoveWindowSubclass(composing,text_window,1);
                if (SetWindowSubclass(m.hwnd,text_window,1,0)) composing=m.hwnd;
            }
        }
    }
    return CallNextHookEx(nullptr,code,w,l);
}
}
API int km_ime(HWND target,int cx,int cy,int h) {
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
    SendMessageW(host,refresh,0,0);
    return 1;
}
