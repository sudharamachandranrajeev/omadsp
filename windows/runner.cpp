// W2 desktop host. Private numerical preview only, no Windows audio APIs.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <shellapi.h>
#include <objbase.h>
#include <flutter_windows.h>
#include <atomic>
#include <algorithm>
#include <cwchar>

namespace {
constexpr UINT notify = WM_APP + 1, finish = WM_APP + 2;
constexpr wchar_t windowClass[] = L"OmaDSP.W2.4dfc6d20-80e0-43ec-9c1e-37ab5e91a605";
FlutterDesktopViewControllerRef view{};
HWND parent{}, child{};
NOTIFYICONDATAW icon{};
bool testing{}, tray{}, hideFirst{};
UINT restart{};
std::atomic<int> status{};
SRWLOCK guard = SRWLOCK_INIT;
int commands[32]{};
unsigned head{}, count{};
bool closing{};
void enqueue(int id) {
    AcquireSRWLockExclusive(&guard);
    if (!closing) {
        if (id == 5)
            closing = true;
        // Reserve a slot for exit even if Dart has temporarily stalled.
        if (count < 31 || closing) {
            commands[(head + count) % 32] = id;
            ++count;
        }
    }
    ReleaseSRWLockExclusive(&guard);
}
alignas(16) double coefficients[340]{};
alignas(16) float peaks[4]{};

HICON makeIcon() {
    BITMAPV5HEADER h{};
    h.bV5Size = sizeof h;
    h.bV5Width = 32;
    h.bV5Height = -32;
    h.bV5Planes = 1;
    h.bV5BitCount = 32;
    h.bV5Compression = BI_BITFIELDS;
    h.bV5RedMask = 0xff0000;
    h.bV5GreenMask = 0xff00;
    h.bV5BlueMask = 0xff;
    h.bV5AlphaMask = 0xff000000;
    void *data{};
    HBITMAP color =
        CreateDIBSection(nullptr, reinterpret_cast<BITMAPINFO *>(&h), DIB_RGB_COLORS, &data, nullptr, 0);
    if (!color)
        return nullptr;
    for (int y = 0; y < 32; ++y)
        for (int x = 0; x < 32; ++x) {
            int distance = (x - 16) * (x - 16) + (y - 16) * (y - 16);
            bool line = (x >= 7 && x <= 10 && y >= 12 && y <= 20) || (x >= 14 && x <= 17 && y >= 5 && y <= 26) ||
                        (x >= 21 && x <= 24 && y >= 9 && y <= 22);
            static_cast<DWORD *>(data)[32 * y + x] = distance > 250 ? 0 : line ? 0xffbcf76a : 0xff111619;
        }
    HBITMAP mask = CreateBitmap(32, 32, 1, 1, nullptr);
    ICONINFO info{TRUE, 0, 0, mask, color};
    auto result = CreateIconIndirect(&info);
    DeleteObject(mask);
    DeleteObject(color);
    return result;
}

void show() {
    ShowWindow(parent, IsIconic(parent) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(parent);
    SetFocus(child);
}
void installTray() {
    tray = Shell_NotifyIconW(NIM_ADD, &icon) != FALSE;
    if (!tray && !IsWindowVisible(parent))
        show();
}
void menu() {
    POINT pt{};
    GetCursorPos(&pt);
    HMENU popup = CreatePopupMenu();
    auto state = status.load();
    AppendMenuW(popup, MF_STRING, 10, L"Open OmaDSP preview");
    AppendMenuW(popup, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(popup, MF_STRING | (state & 1 ? MF_CHECKED : 0), 1, L"Preview EQ");
    AppendMenuW(popup, MF_STRING | (state & 2 ? MF_CHECKED : 0), 2, L"A/B bypass");
    AppendMenuW(popup, MF_STRING, 3, L"Previous preset");
    AppendMenuW(popup, MF_STRING, 4, L"Next preset");
    AppendMenuW(popup, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(popup, MF_STRING, 11, L"Exit OmaDSP");
    SetForegroundWindow(parent);
    int id = TrackPopupMenu(popup, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, parent, nullptr);
    DestroyMenu(popup);
    PostMessageW(parent, WM_NULL, 0, 0);
    if (id == 10)
        show();
    if (id == 11)
        PostMessageW(parent, WM_CLOSE, 0, 0);
    if (id >= 1 && id <= 4)
        enqueue(id);
}
LRESULT CALLBACK procedure(HWND w, UINT message, WPARAM wp, LPARAM lp) {
    if (restart && message == restart && !testing) {
        installTray();
        return 0;
    }
    if (message == notify && !testing) {
        if (lp == WM_LBUTTONUP)
            show();
        if (lp == WM_RBUTTONUP)
            menu();
        return 0;
    }
    if (message == finish) {
        if (wp == 93) {
            show();
            return 0;
        }
        PostQuitMessage(static_cast<int>(wp));
        return 0;
    }
    if (message == WM_TIMER && wp == 1) {
        PostQuitMessage(90);
        return 0;
    }
    if (message == WM_CLOSE) {
        if (testing)
            PostQuitMessage(91);
        else
            enqueue(5);
        return 0;
    }
    if (message == WM_SYSCOMMAND && (wp & 0xfff0) == SC_MINIMIZE && tray) {
        ShowWindow(w, SW_HIDE);
        return 0;
    }
    if (message == WM_GETMINMAXINFO) {
        const auto dpi = GetDpiForWindow(w);
        RECT bounds{0, 0, MulDiv(464, dpi, 96), MulDiv(520, dpi, 96)};
        AdjustWindowRectExForDpi(&bounds, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
        reinterpret_cast<MINMAXINFO *>(lp)->ptMinTrackSize =
            {bounds.right - bounds.left, bounds.bottom - bounds.top};
        return 0;
    }
    if (message == WM_DPICHANGED) {
        auto r = reinterpret_cast<RECT *>(lp);
        SetWindowPos(w, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
        return 0;
    }
    if (message == WM_SIZE && child && wp != SIZE_MINIMIZED)
        MoveWindow(child, 0, 0, LOWORD(lp), HIWORD(lp), TRUE);
    if (message == WM_SETFOCUS && child)
        SetFocus(child);
    LRESULT result{};
    if (view && FlutterDesktopViewControllerHandleTopLevelWindowProc(view, w, message, wp, lp, &result))
        return result;
    return DefWindowProcW(w, message, wp, lp);
}
} // namespace

extern "C" __declspec(dllexport) double *oma_coefficients() { return coefficients; }
extern "C" __declspec(dllexport) float *oma_peaks() { return peaks; }
extern "C" __declspec(dllexport) int oma_poll(int state) {
    status.store(state);
    AcquireSRWLockExclusive(&guard);
    int result = 0;
    if (count) {
        result = commands[head];
        head = (head + 1) % 32;
        --count;
    }
    ReleaseSRWLockExclusive(&guard);
    return result;
}
extern "C" __declspec(dllexport) void oma_done(int code) { PostMessageW(parent, finish, code, 0); }

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    int argc = 0;
    wchar_t **argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    bool quick = false;
    for (int i = 1; i < argc; ++i) {
        if (!wcscmp(argv[i], L"--quick"))
            quick = true;
        else if (!wcscmp(argv[i], L"--tray"))
            hideFirst = true;
        else if (!wcscmp(argv[i], L"--self-test"))
            testing = true;
        else
            return 2;
    }
    LocalFree(argv);
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)))
        return 3;
    if (!testing) {
        // Retain the handle until process termination, including Flutter teardown.
        if (!CreateMutexW(nullptr, FALSE, windowClass))
            return 9;
        if (GetLastError() == ERROR_ALREADY_EXISTS) {
            if (auto existing = FindWindowW(windowClass, nullptr))
                PostMessageW(existing, notify, 0, WM_LBUTTONUP);
            return 0;
        }
    }
    WNDCLASSW wc{};
    wc.lpfnWndProc = procedure;
    wc.hInstance = instance;
    wc.lpszClassName = testing ? L"OmaDSP.W2.Test.Private" : windowClass;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hIcon = makeIcon();
    wc.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    if (!RegisterClassW(&wc))
        return 4;
    const int dpi = GetDpiForSystem();
    RECT size{0, 0, MulDiv(quick ? 464 : 1240, dpi, 96), MulDiv(quick ? 660 : 820, dpi, 96)};
    AdjustWindowRectExForDpi(&size, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
    RECT work{};
    SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0);
    parent = CreateWindowExW(
        0, wc.lpszClassName, L"OmaDSP  |  Isolated preview", WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT,
        std::min(size.right - size.left, work.right - work.left),
        std::min(size.bottom - size.top, work.bottom - work.top), nullptr, nullptr, instance, nullptr);
    if (!parent)
        return 5;
    FlutterDesktopEngineProperties props{};
    props.assets_path = L"data\\flutter_assets";
    props.icu_data_path = L"data\\icudtl.dat";
    props.aot_library_path = L"data\\app.so";
    const char *args[2]{};
    if (quick)
        args[props.dart_entrypoint_argc++] = "--quick";
    if (testing)
        args[props.dart_entrypoint_argc++] = "--self-test";
    props.dart_entrypoint_argv = args;
    auto engine = FlutterDesktopEngineCreate(&props);
    if (!engine)
        return 6;
    RECT client{};
    GetClientRect(parent, &client);
    view = FlutterDesktopViewControllerCreate(client.right, client.bottom, engine);
    if (!view)
        return 7;
    child = FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(view));
    if (!child)
        return 8;
    SetParent(child, parent);
    MoveWindow(child, 0, 0, client.right, client.bottom, TRUE);
    if (testing) {
        SetTimer(parent, 1, 20000, nullptr);
        enqueue(2);
    } else {
        restart = RegisterWindowMessageW(L"TaskbarCreated");
        icon.cbSize = sizeof icon;
        icon.uID = 1;
        icon.hWnd = parent;
        icon.hIcon = wc.hIcon;
        icon.uFlags = NIF_TIP | NIF_ICON | NIF_MESSAGE;
        icon.uCallbackMessage = notify;
        lstrcpyW(icon.szTip, L"OmaDSP  |  Preview only");
        installTray();
        if (!hideFirst || !tray)
            show();
    }
    FlutterDesktopViewControllerForceRedraw(view);
    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    if (tray)
        Shell_NotifyIconW(NIM_DELETE, &icon);
    auto dying = view;
    view = nullptr;
    child = nullptr;
    FlutterDesktopViewControllerDestroy(dying);
    DestroyWindow(parent);
    DestroyIcon(wc.hIcon);
    CoUninitialize();
    return static_cast<int>(msg.wParam);
}
