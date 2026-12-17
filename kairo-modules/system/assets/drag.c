// OLE calls the destination synchronously, even if that application is hung.
// Keep the entire operation, including shell path resolution, off mpv's threads.
#define COBJMACROS
#include <windows.h>
#include <shlobj.h>

enum { DRAG_OK = 0, DRAG_ERROR = 1, DRAG_MISSING = 2, MAX_FILES = 4096 };
static const volatile DWORD *player;
static PIDLIST_ABSOLUTE paths[MAX_FILES];

// This process owns one drop source for the lifetime of DoDragDrop.
static BOOL same_iid(REFIID a, REFIID b) {
    // Freestanding build: IsEqualIID would pull in the C runtime.
    for (UINT i = 0; i < sizeof(IID); ++i)
        if (((const BYTE *)a)[i] != ((const BYTE *)b)[i]) return FALSE;
    return TRUE;
}
static HRESULT WINAPI query(IDropSource *self, REFIID iid, void **out) {
    static const IID unknown = {0, 0, 0, {0xc0,0,0,0,0,0,0,0x46}};
    static const IID source = {0x121, 0, 0, {0xc0,0,0,0,0,0,0,0x46}};
    *out = NULL;
    if (!same_iid(iid, &unknown) && !same_iid(iid, &source)) return E_NOINTERFACE;
    *out = self;
    IDropSource_AddRef(self);
    return S_OK;
}
static ULONG WINAPI retain(IDropSource *self) { (void)self; return 2; }
static ULONG WINAPI release(IDropSource *self) { (void)self; return 1; }
static HRESULT WINAPI proceed(IDropSource *self, BOOL escape, DWORD keys) {
    (void)self;
    if (escape || !*player || (keys & MK_RBUTTON)) return DRAGDROP_S_CANCEL;
    if (keys & MK_LBUTTON) return S_OK;
    // Releasing back over KAIRO must not replace the playing queue.
    POINT point;
    DWORD pid = 0;
    if (!GetCursorPos(&point) || !GetWindowThreadProcessId(WindowFromPoint(point), &pid)
            || pid == *player) return DRAGDROP_S_CANCEL;
    return DRAGDROP_S_DROP;
}
static HRESULT WINAPI feedback(IDropSource *self, DWORD effect) {
    (void)self; (void)effect;
    return DRAGDROP_S_USEDEFAULTCURSORS;
}
static IDropSourceVtbl methods = {query, retain, release, proceed, feedback};
static IDropSource source = {&methods};

static int drag(UINT count) {
    static const GUID handler = {0xb8c0bd9f,0xed24,0x455c,{0x83,0xe6,0xd5,0x39,0x0c,0x4f,0xe8,0xc4}};
    static const IID data_id = {0x10e,0,0,{0xc0,0,0,0,0,0,0,0x46}};
    IShellItemArray *items;
    IDataObject *data;
    HRESULT hr = SHCreateShellItemArrayFromIDLists(count, (PCIDLIST_ABSOLUTE *)paths, &items);
    if (FAILED(hr)) return DRAG_ERROR;
    hr = IShellItemArray_BindToHandler(items, NULL, &handler, &data_id, (void **)&data);
    IShellItemArray_Release(items);
    if (FAILED(hr)) return DRAG_ERROR;
    DWORD effect = 0;
    // Only a foreground input queue can capture a drag outside its window.
    // Borrow the player's queue without taking focus away from playback.
    DWORD pid = 0, thread = GetWindowThreadProcessId(GetForegroundWindow(), &pid);
    DWORD me = GetCurrentThreadId();
    if (thread && pid == *player && GetAsyncKeyState(VK_LBUTTON) < 0
            && AttachThreadInput(me, thread, TRUE)) {
        hr = DoDragDrop(data, &source, DROPEFFECT_COPY, &effect);
        AttachThreadInput(me, thread, FALSE);
    }
    IDataObject_Release(data);
    return FAILED(hr) ? DRAG_ERROR : DRAG_OK;
}

// Header: mpv PID, number of UTF-16 code units, then NUL-separated paths.
// The parent retains the mapping, so no filenames need to go into logs or files.
// The worker validates paths before the shell sees them. Do not resolve UNC,
// mapped shares, reparse-point ancestors, cloud placeholders or named streams.
static BOOL local_regular_file(const WCHAR *file, SIZE_T length) {
    if (length < 4 || length >= MAX_PATH ||
            !((file[0] >= L'A' && file[0] <= L'Z') || (file[0] >= L'a' && file[0] <= L'z')) ||
            file[1] != L':' || file[2] != L'\\') return FALSE;
    WCHAR item[MAX_PATH];
    item[0]=file[0]; item[1]=L':'; item[2]=L'\\'; item[3]=0;
    UINT drive=GetDriveTypeW(item);
    if (drive != DRIVE_FIXED && drive != DRIVE_REMOVABLE && drive != DRIVE_CDROM) return FALSE;
    SIZE_T start=3;
    for (SIZE_T i=3;i<=length;++i) {
        WCHAR ch=file[i];
        if (ch == L':' || ch == L'/') return FALSE;
        if (ch == L'\\' || i == length) {
            if (i == start || file[i-1] == L'.' || file[i-1] == L' ') return FALSE;
            item[i]=0;
            DWORD attr=GetFileAttributesW(item);
            BOOL dir=(attr & FILE_ATTRIBUTE_DIRECTORY) != 0;
            if (attr == INVALID_FILE_ATTRIBUTES || (attr & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE))
                    || dir != (i < length)) return FALSE;
            start=i+1;
        }
        item[i]=ch;
    }
    return TRUE;
}
static int run(const DWORD *header) {
    MEMORY_BASIC_INFORMATION info;
    if (!VirtualQuery(header, &info, sizeof info) || info.RegionSize < 8) return DRAG_ERROR;
    player = header;  // The player clears its PID on Escape.
    DWORD units = header[1];
    if (!units || units > (info.RegionSize - 8) / sizeof(WCHAR)) return DRAG_ERROR;
    const WCHAR *p = (const WCHAR *)(header + 2), *end = p + units;
    int result = DRAG_ERROR;
    UINT count = 0;
    while (p < end) {
        if (!*player || GetAsyncKeyState(VK_LBUTTON) >= 0) { result = DRAG_OK; goto done; }
        const WCHAR *file = p;
        while (p < end && *p) ++p;
        if (p == end || p - file < 4 || file[1] != ':' || file[2] != '\\'
                || count == MAX_FILES) goto done;
        if (!local_regular_file(file, (SIZE_T)(p - file))) {
            result = DRAG_MISSING;
            goto done;
        }
        paths[count] = ILCreateFromPathW(file);
        if (!paths[count]) goto done;
        ++count;
        ++p;
    }
    result = drag(count);
done:
    while (count) CoTaskMemFree(paths[--count]);
    return result;
}

void entry(void) {
    int argc;
    WCHAR **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv || argc != 2) ExitProcess(DRAG_ERROR);
    HANDLE map = OpenFileMappingW(FILE_MAP_READ, FALSE, argv[1]);
    LocalFree(argv);
    if (!map) ExitProcess(DRAG_ERROR);
    const DWORD *header = MapViewOfFile(map, FILE_MAP_READ, 0, 0, 0);
    CloseHandle(map);
    if (!header || FAILED(OleInitialize(NULL))) ExitProcess(DRAG_ERROR);
    int code = run(header);
    UnmapViewOfFile(header);
    OleUninitialize();
    ExitProcess(code);
}
