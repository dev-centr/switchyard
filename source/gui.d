module gui;

import core.sys.windows.windef : HINSTANCE, HMENU, HWND, LPARAM, LRESULT, WPARAM;
import core.sys.windows.winuser;
import std.exception : assumeWontThrow;
import std.utf : toUTF16z;
import thumbcmd;

extern (Windows) int FreeConsole();
extern (Windows) HINSTANCE GetModuleHandleW(const(wchar)*);

enum int idRefresh = 101;
enum int idRevert = 102;
enum int idRemove = 103;

private HWND gEdit;

extern (Windows) nothrow LRESULT wndProc(HWND hwnd, uint msg, WPARAM wParam, LPARAM lParam)
{
    if (msg == WM_COMMAND)
    {
        int id = cast(int) (wParam & 0xFFFF);
        if (id == idRefresh)
            assumeWontThrow(fillReport());
        else if (id == idRevert)
            assumeWontThrow({ cmdRevert(["--all"]); fillReport(); }());
        else if (id == idRemove)
            assumeWontThrow({ cmdUninstall(); fillReport(); }());
        return 0;
    }
    if (msg == WM_DESTROY)
    {
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

private void fillReport()
{
    if (!gEdit)
        return;
    SetWindowTextW(gEdit, thumbSettingsReport().toUTF16z);
}

int cmdGui()
{
    FreeConsole();
    HINSTANCE inst = GetModuleHandleW(null);
    WNDCLASSW wc;
    wc.lpfnWndProc = &wndProc;
    wc.hInstance = inst;
    wc.hCursor = LoadCursorW(null, IDC_ARROW);
    wc.hbrBackground = cast(typeof(wc.hbrBackground)) (COLOR_WINDOW + 1);
    wc.lpszClassName = "SwitchyardSettings"w.ptr;
    RegisterClassW(&wc);

    HWND hwnd = CreateWindowExW(0, "SwitchyardSettings"w.ptr, "Switchyard"w.ptr,
        WS_OVERLAPPEDWINDOW | WS_VISIBLE,
        CW_USEDEFAULT, CW_USEDEFAULT, 720, 480,
        null, null, inst, null);
    if (!hwnd)
        return 1;

    CreateWindowExW(0, "BUTTON"w.ptr, "Refresh"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 12, 12, 100, 28, hwnd, cast(HMENU) idRefresh, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Revert all"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 120, 12, 110, 28, hwnd, cast(HMENU) idRevert, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Remove handler"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 238, 12, 140, 28, hwnd, cast(HMENU) idRemove, inst, null);
    gEdit = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT"w.ptr, ""w.ptr,
        WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_READONLY | ES_AUTOVSCROLL | WS_VSCROLL,
        12, 52, 680, 370, hwnd, null, inst, null);
    fillReport();

    MSG msg;
    while (GetMessageW(&msg, null, 0, 0))
    {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    return 0;
}
