module gui;

import app_essentials;
import core.sys.windows.windef : HINSTANCE, HMENU, HWND, LPARAM, LRESULT, WPARAM;
import core.sys.windows.winuser;
import std.exception : assumeWontThrow;
import std.string : strip;
import std.utf : toUTF16z;
import thumbcmd;

extern (Windows) int FreeConsole();
extern (Windows) HINSTANCE GetModuleHandleW(const(wchar)*);

enum int idRefresh = 101;
enum int idRevert = 102;
enum int idRemove = 103;
enum int idSettings = 104;

enum int idUpdCheck = 201;
enum int idUpdInstall = 202;
enum int idAutoCheck = 203;
enum int idCopyDbg = 204;
enum int idExportDbg = 205;
enum int idOpenLog = 206;
enum int idOpenLogsDir = 207;
enum int idVerboseLog = 208;

private __gshared HWND gMainHwnd;
private __gshared HWND gEdit;
private __gshared HWND gSettingsHwnd;
private __gshared HWND gStatusLabel;
private __gshared HWND gDbgEdit;
private __gshared HWND gInstallBtn;
private __gshared HWND gAutoCheckCb;
private __gshared HWND gVerboseCb;
private __gshared AppEssentials gEssentials;

private AppEssentials ensureEssentials()
{
    if (gEssentials !is null)
        return gEssentials;
    BuildInfo info;
    info.appId = "switchyard";
    info.appName = "Switchyard";
    info.appVersion = import("version.txt").strip;
    info.toolkit = "D + Win32";
    info.repoSlug = "dev-centr/switchyard";
    info.wingetId = "DevCentr.Switchyard";
    info.issuesUrl = "https://github.com/dev-centr/switchyard/issues";
    gEssentials = new AppEssentials(info, false);
    gEssentials.onRequestQuit = () {
        if (gMainHwnd)
            PostMessageW(gMainHwnd, WM_CLOSE, 0, 0);
    };
    return gEssentials;
}

private void refreshSettingsControls()
{
    if (!gSettingsHwnd)
        return;
    auto mgr = ensureEssentials();
    auto snap = mgr.snapshot();
    if (gStatusLabel)
    {
        auto line = "v" ~ snap.currentVersion ~ " (" ~ snap.installChannel ~ ") — " ~ snap.statusMessage;
        SetWindowTextW(gStatusLabel, line.toUTF16z);
    }
    if (gDbgEdit)
        SetWindowTextW(gDbgEdit, snap.debugReportMarkdown.toUTF16z);
    if (gInstallBtn)
        EnableWindow(gInstallBtn, snap.canApply ? 1 : 0);
    if (gAutoCheckCb)
        SendMessageW(gAutoCheckCb, 0x00F1 /*BM_SETCHECK*/, snap.autoCheckEnabled ? 1 : 0, 0);
    if (gVerboseCb)
        SendMessageW(gVerboseCb, 0x00F1 /*BM_SETCHECK*/, snap.verboseLogging ? 1 : 0, 0);
}

extern (Windows) nothrow LRESULT settingsWndProc(HWND hwnd, uint msg, WPARAM wParam, LPARAM lParam)
{
    if (msg == WM_COMMAND)
    {
        int id = cast(int) (wParam & 0xFFFF);
        assumeWontThrow({
            auto mgr = ensureEssentials();
            if (id == idUpdCheck)
            {
                mgr.checkForUpdates();
                refreshSettingsControls();
            }
            else if (id == idUpdInstall)
            {
                mgr.installUpdate();
                refreshSettingsControls();
            }
            else if (id == idAutoCheck)
            {
                auto state = SendMessageW(gAutoCheckCb, 0x00F0 /*BM_GETCHECK*/, 0, 0);
                mgr.setAutoCheck(state == 1);
                refreshSettingsControls();
            }
            else if (id == idCopyDbg)
            {
                const ok = mgr.copyDebugInfo();
                if (gStatusLabel)
                    SetWindowTextW(gStatusLabel, (ok ? "Copied redacted debug info to clipboard." : "Clipboard unavailable.").toUTF16z);
            }
            else if (id == idExportDbg)
            {
                auto p = mgr.exportDebugDumpFile();
                if (gStatusLabel)
                    SetWindowTextW(gStatusLabel, ("Exported debug dump: " ~ p).toUTF16z);
            }
            else if (id == idOpenLog)
                mgr.openLogFile();
            else if (id == idOpenLogsDir)
                mgr.openLogsFolder();
            else if (id == idVerboseLog)
            {
                auto state = SendMessageW(gVerboseCb, 0x00F0 /*BM_GETCHECK*/, 0, 0);
                mgr.setVerboseLogging(state == 1);
                refreshSettingsControls();
            }
        }());
        return 0;
    }
    if (msg == WM_DESTROY)
    {
        gSettingsHwnd = null;
        gStatusLabel = null;
        gDbgEdit = null;
        gInstallBtn = null;
        gAutoCheckCb = null;
        gVerboseCb = null;
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

private void openSettingsWindow(HWND parent)
{
    if (gSettingsHwnd)
    {
        SetForegroundWindow(gSettingsHwnd);
        refreshSettingsControls();
        return;
    }
    HINSTANCE inst = GetModuleHandleW(null);
    WNDCLASSW wc;
    wc.lpfnWndProc = &settingsWndProc;
    wc.hInstance = inst;
    wc.hCursor = LoadCursorW(null, IDC_ARROW);
    wc.hbrBackground = cast(typeof(wc.hbrBackground)) (COLOR_WINDOW + 1);
    wc.lpszClassName = "SwitchyardUpdatesDiag"w.ptr;
    RegisterClassW(&wc);

    gSettingsHwnd = CreateWindowExW(0, "SwitchyardUpdatesDiag"w.ptr,
        "Switchyard — Settings, Updates & Diagnostics"w.ptr,
        WS_OVERLAPPEDWINDOW | WS_VISIBLE,
        CW_USEDEFAULT, CW_USEDEFAULT, 640, 520,
        parent, null, inst, null);
    if (!gSettingsHwnd)
        return;

    auto mgr = ensureEssentials();
    auto snap = mgr.snapshot();

    CreateWindowExW(0, "STATIC"w.ptr, "1. Version & Updates"w.ptr, WS_CHILD | WS_VISIBLE,
        12, 12, 600, 20, gSettingsHwnd, null, inst, null);
    gStatusLabel = CreateWindowExW(0, "STATIC"w.ptr, ""w.ptr, WS_CHILD | WS_VISIBLE,
        12, 34, 600, 22, gSettingsHwnd, null, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Check for updates"w.ptr, WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        12, 62, 150, 28, gSettingsHwnd, cast(HMENU) idUpdCheck, inst, null);
    gInstallBtn = CreateWindowExW(0, "BUTTON"w.ptr, "Install update & restart"w.ptr, WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        170, 62, 180, 28, gSettingsHwnd, cast(HMENU) idUpdInstall, inst, null);
    gAutoCheckCb = CreateWindowExW(0, "BUTTON"w.ptr, "Auto-check updates"w.ptr, WS_CHILD | WS_VISIBLE | 0x0003 /*BS_AUTOCHECKBOX*/,
        360, 64, 240, 24, gSettingsHwnd, cast(HMENU) idAutoCheck, inst, null);

    CreateWindowExW(0, "STATIC"w.ptr, "2. Debug Information"w.ptr, WS_CHILD | WS_VISIBLE,
        12, 102, 600, 20, gSettingsHwnd, null, inst, null);
    gDbgEdit = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT"w.ptr, ""w.ptr,
        WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_READONLY | ES_AUTOVSCROLL | WS_VSCROLL,
        12, 126, 600, 210, gSettingsHwnd, null, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Copy debug info"w.ptr, WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        12, 344, 140, 28, gSettingsHwnd, cast(HMENU) idCopyDbg, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Export debug dump..."w.ptr, WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        160, 344, 170, 28, gSettingsHwnd, cast(HMENU) idExportDbg, inst, null);

    CreateWindowExW(0, "STATIC"w.ptr, ("3. Application Logs: " ~ snap.logFilePath).toUTF16z, WS_CHILD | WS_VISIBLE,
        12, 384, 600, 20, gSettingsHwnd, null, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Open log file"w.ptr, WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        12, 410, 120, 28, gSettingsHwnd, cast(HMENU) idOpenLog, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Open logs folder"w.ptr, WS_CHILD | WS_VISIBLE | WS_TABSTOP,
        140, 410, 140, 28, gSettingsHwnd, cast(HMENU) idOpenLogsDir, inst, null);
    gVerboseCb = CreateWindowExW(0, "BUTTON"w.ptr, "Verbose logging"w.ptr, WS_CHILD | WS_VISIBLE | 0x0003 /*BS_AUTOCHECKBOX*/,
        292, 412, 180, 24, gSettingsHwnd, cast(HMENU) idVerboseLog, inst, null);

    refreshSettingsControls();
}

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
        else if (id == idSettings)
            assumeWontThrow(openSettingsWindow(hwnd));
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
    ensureEssentials();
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
    gMainHwnd = hwnd;

    CreateWindowExW(0, "BUTTON"w.ptr, "Refresh"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 12, 12, 100, 28, hwnd, cast(HMENU) idRefresh, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Revert all"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 120, 12, 110, 28, hwnd, cast(HMENU) idRevert, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Remove handler"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 238, 12, 140, 28, hwnd, cast(HMENU) idRemove, inst, null);
    CreateWindowExW(0, "BUTTON"w.ptr, "Updates & Diagnostics…"w.ptr,
        WS_CHILD | WS_VISIBLE | WS_TABSTOP, 386, 12, 190, 28, hwnd, cast(HMENU) idSettings, inst, null);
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
