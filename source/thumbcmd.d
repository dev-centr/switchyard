module thumbcmd;

import catalog;
import core.sys.windows.windef : DWORD, HKEY, LPBYTE;
import core.sys.windows.winerror : ERROR_SUCCESS;
import core.sys.windows.winnt : KEY_READ, KEY_WRITE;
import core.sys.windows.winreg : HKEY_CURRENT_USER, REG_SZ, RegCloseKey, RegCreateKeyExW, RegOpenKeyExW, RegQueryValueExW, RegSetValueExW;
import core.sys.windows.shlobj : SHCNE_ASSOCCHANGED, SHCNF_IDLIST, SHChangeNotify;
import std.file : copy, exists, mkdirRecurse, thisExePath;
import std.path : buildPath, dirName;
import std.process : environment;
import std.stdio : stderr, writeln, writefln;
import std.string : fromStringz;
import std.utf : toUTF16z, toUTF8;

extern (Windows) int RegDeleteTreeW(HKEY, const(wchar)*);
extern (Windows) int RegEnumKeyExW(HKEY, DWORD, wchar*, DWORD*, DWORD*, wchar*, DWORD*, void*);

private enum string ourClsid = "{8F4C2A91-6B3E-4D17-9C5A-1E7B0D44A2C6}";
private enum string handlerId = "{e357fccd-a995-4576-b01f-234630154e96}";

int cmdThumb(string[] args)
{
    if (args.length < 1)
    {
        thumbHelp();
        return 1;
    }
    switch (args[0])
    {
    case "match":
        return cmdMatch(args[1 .. $]);
    case "render":
        return cmdRender(args[1 .. $]);
    case "install":
        return cmdInstall(args[1 .. $]);
    case "uninstall":
        return cmdUninstall();
    case "revert":
        return cmdRevert(args[1 .. $]);
    case "settings":
        return cmdSettings();
    case "status":
        return cmdThumbStatus();
    default:
        thumbHelp();
        return 1;
    }
}

void thumbHelp()
{
    writeln("usage: switchyard thumb match <file>");
    writeln("       switchyard thumb render <file> [--size N] [--out file.bmp]");
    writeln("       switchyard thumb install [<.ext>...]");
    writeln("       switchyard thumb revert --all | <.ext> [<.ext>...]");
    writeln("       switchyard thumb settings");
    writeln("       switchyard thumb uninstall");
    writeln("       switchyard thumb status");
}

private string wideText(const(wchar)* s)
{
    int n = 0;
    while (s[n])
        n++;
    return toUTF8(s[0 .. n]);
}

private string findRoles()
{
    auto env = environment.get("SWITCHYARD_ROLES");
    if (env.length && exists(env))
        return env;
    auto code = environment.get("CODE_ROOT");
    if (!code.length)
        code = environment.get("code");
    if (code.length)
    {
        auto pKdl = buildPath(code, "github.com", "dev-centr", "agent-rules", "catalogs", "file-roles.kdl");
        if (exists(pKdl))
            return pKdl;
        auto pSdl = buildPath(code, "github.com", "dev-centr", "agent-rules", "catalogs", "file-roles.sdl");
        if (exists(pSdl))
            return pSdl;
    }
    return null;
}

int cmdMatch(string[] args)
{
    if (!args.length)
    {
        stderr.writeln("usage: switchyard thumb match <file>");
        return 1;
    }
    auto roles = findRoles();
    ThumbMatch m;
    int rc = resolveThumbnail(args[0].toUTF16z, roles.length ? roles.toUTF16z : null, &m);
    if (rc != 0)
    {
        writeln("match none");
        return 1;
    }
    writefln("match %s", wideText(m.role.ptr));
    writefln("glyph %s", wideText(m.glyph.ptr));
    if (m.icon[0])
        writefln("icon %s", wideText(m.icon.ptr));
    return 0;
}

int cmdRender(string[] args)
{
    if (!args.length)
    {
        stderr.writeln("usage: switchyard thumb render <file> [--size N] [--out file.bmp]");
        return 1;
    }
    string file = args[0];
    uint size = 128;
    string outPath = file ~ ".switchyard-thumb.bmp";
    size_t i = 1;
    while (i < args.length)
    {
        if (args[i] == "--size" && i + 1 < args.length)
        {
            import std.conv : to;
            size = args[i + 1].to!uint;
            i += 2;
            continue;
        }
        if (args[i] == "--out" && i + 1 < args.length)
        {
            outPath = args[i + 1];
            i += 2;
            continue;
        }
        stderr.writefln("unknown argument: %s", args[i]);
        return 1;
    }
    auto roles = findRoles();
    if (roles.length)
        environment["SWITCHYARD_ROLES"] = roles;
    auto dll = buildPath(dirName(thisExePath), "switchyard-thumb.dll");
    if (!exists(dll))
    {
        stderr.writefln("thumbnail handler is not built: %s", dll);
        return 1;
    }
    import core.sys.windows.winbase : GetProcAddress, LoadLibraryW;
    auto lib = LoadLibraryW(dll.toUTF16z);
    if (!lib)
    {
        stderr.writeln("could not load switchyard-thumb.dll");
        return 1;
    }
    alias RenderFn = extern (Windows) int function(const(wchar)*, uint, const(wchar)*);
    auto fn = cast(RenderFn) GetProcAddress(lib, "SwitchyardRenderFile");
    if (!fn)
    {
        stderr.writeln("SwitchyardRenderFile is missing from the handler");
        return 1;
    }
    int rc = fn(file.toUTF16z, size, outPath.toUTF16z);
    if (rc == 1)
    {
        writeln("match none");
        return 1;
    }
    if (rc != 0)
    {
        stderr.writefln("render failed (%s)", rc);
        return 1;
    }
    writefln("wrote %s", outPath);
    return 0;
}

int cmdInstall(string[] only)
{
    string[] wanted;
    foreach (a; only)
        wanted ~= normExt(a);
    auto built = buildPath(dirName(thisExePath), "switchyard-thumb.dll");
    if (!exists(built))
    {
        stderr.writefln("build the handler first: %s", built);
        return 1;
    }
    auto local = environment.get("LOCALAPPDATA");
    if (!local.length)
    {
        stderr.writeln("LOCALAPPDATA is unset");
        return 1;
    }
    auto dir = buildPath(local, "Dev-Centr", "Switchyard");
    mkdirRecurse(dir);
    auto dest = buildPath(dir, "switchyard-thumb.dll");
    try
        copy(built, dest);
    catch (Exception e)
    {
        stderr.writefln("could not copy the handler (it may be loaded): %s", e.msg);
        return 1;
    }
    if (!writeInproc(dest))
        return 1;
    auto roles = findRoles();
    if (!roles.length)
    {
        stderr.writeln("file-roles.kdl (or file-roles.sdl) was not found. Set CODE_ROOT or SWITCHYARD_ROLES.");
        return 1;
    }
    if (!writeSz("Software\\Dev-Centr\\Switchyard", null, roles))
        return 1;
    char[1024] extBuf;
    listInterceptExtensions(roles.toUTF16z, extBuf.ptr, extBuf.length);
    const(char)* p = extBuf.ptr;
    int n = 0;
    while (*p)
    {
        string ext = fromStringz(p).idup;
        bool use = wanted.length == 0;
        foreach (w; wanted)
            if (w == ext)
                use = true;
        if (use)
        {
            if (!installOne(ext))
                return 1;
            n++;
        }
        while (*p)
            p++;
        p++;
    }
    if (n == 0)
    {
        stderr.writeln("no matching extensions");
        return 1;
    }
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, null, null);
    writefln("thumbnail handler installed for %s extensions", n);
    writefln("dll %s", dest);
    return 0;
}

int cmdRevert(string[] args)
{
    if (!args.length)
    {
        stderr.writeln("usage: switchyard thumb revert --all");
        stderr.writeln("       switchyard thumb revert <.ext> [<.ext>...]");
        stderr.writeln("list:  switchyard thumb settings");
        return 1;
    }
    string[] exts;
    if (args.length == 1 && args[0] == "--all")
        exts = knownExtensions();
    else
    {
        foreach (a; args)
            exts ~= normExt(a);
    }
    if (!exts.length)
    {
        writeln("nothing to revert");
        return 0;
    }
    int restored = 0;
    foreach (ext; exts)
    {
        if (restoreOne(ext))
            restored++;
    }
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, null, null);
    writefln("reverted %s", restored);
    return 0;
}

string thumbSettingsReport()
{
    import std.array : appender;
    auto buf = appender!string();
    string dll = regSz(`Software\Classes\CLSID\` ~ ourClsid ~ `\InprocServer32`, null);
    buf.put("handler ");
    buf.put(dll.length ? dll : "(not registered)");
    buf.put("\n");
    auto exts = knownExtensions();
    if (!exts.length)
    {
        buf.put("(no extensions)\n");
        return buf.data;
    }
    foreach (ext; exts)
    {
        string cur = regSz(handlerKey(ext), null);
        string prev = regSz(prevKey(ext), null);
        string state = cur == ourClsid ? "active" : (prev.length ? "reverted" : "off");
        buf.put(ext);
        buf.put(" ");
        buf.put(state);
        buf.put(" current ");
        buf.put(cur.length ? cur : "(none)");
        buf.put(" previous ");
        buf.put(prev.length ? prev : "(none)");
        buf.put("\n");
    }
    return buf.data;
}

int cmdSettings()
{
    writeln(thumbSettingsReport());
    writeln("revert one:  switchyard thumb revert <.ext>");
    writeln("revert all:  switchyard thumb revert --all");
    writeln("remove:      switchyard thumb uninstall");
    return 0;
}

int cmdUninstall()
{
    auto exts = knownExtensions();
    int restored = 0;
    foreach (ext; exts)
    {
        if (restoreOne(ext))
            restored++;
        deleteTree(prevKey(ext));
    }
    deleteTree(`Software\Classes\CLSID\` ~ ourClsid);
    SHChangeNotify(SHCNE_ASSOCCHANGED, SHCNF_IDLIST, null, null);
    writefln("reverted %s and unregistered the handler", restored);
    return 0;
}

int cmdThumbStatus()
{
    string roles = regSz("Software\\Dev-Centr\\Switchyard", "RolesCatalog");
    string dll = regSz(`Software\Classes\CLSID\` ~ ourClsid ~ `\InprocServer32`, null);
    writefln("roles %s", roles.length ? roles : "(none)");
    writefln("dll %s", dll.length ? dll : "(not registered)");
    if (!roles.length)
        roles = findRoles();
    if (!roles.length)
        return 0;
    char[1024] extBuf;
    listInterceptExtensions(roles.toUTF16z, extBuf.ptr, extBuf.length);
    const(char)* p = extBuf.ptr;
    while (*p)
    {
        string ext = fromStringz(p).idup;
        string cur = regSz("Software\\Classes\\" ~ ext ~ "\\ShellEx\\" ~ handlerId, null);
        string prev = regSz("Software\\Dev-Centr\\Switchyard\\ThumbPrevious\\" ~ ext, null);
        writefln("%s current %s previous %s", ext, cur.length ? cur : "(none)", prev.length ? prev : "(none)");
        while (*p)
            p++;
        p++;
    }
    return 0;
}

private string normExt(string ext)
{
    import std.string : toLower;
    ext = ext.toLower;
    if (!ext.length)
        return ext;
    if (ext[0] != '.')
        ext = "." ~ ext;
    return ext;
}

private string handlerKey(string ext)
{
    return "Software\\Classes\\" ~ ext ~ "\\ShellEx\\" ~ handlerId;
}

private string prevKey(string ext)
{
    return "Software\\Dev-Centr\\Switchyard\\ThumbPrevious\\" ~ ext;
}

private string[] catalogExtensions()
{
    string[] exts;
    auto roles = findRoles();
    if (!roles.length)
        return exts;
    char[1024] extBuf;
    listInterceptExtensions(roles.toUTF16z, extBuf.ptr, extBuf.length);
    const(char)* p = extBuf.ptr;
    while (*p)
    {
        exts ~= fromStringz(p).idup;
        while (*p)
            p++;
        p++;
    }
    return exts;
}

private string[] trackedExtensions()
{
    string[] exts;
    HKEY h;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, "Software\\Dev-Centr\\Switchyard\\ThumbPrevious".toUTF16z, 0, KEY_READ, &h) != ERROR_SUCCESS)
        return exts;
    scope (exit)
        RegCloseKey(h);
    wchar[64] name;
    DWORD i = 0;
    for (;;)
    {
        DWORD n = name.length;
        if (RegEnumKeyExW(h, i, name.ptr, &n, null, null, null, null) != ERROR_SUCCESS)
            break;
        exts ~= toUTF8(name[0 .. n]);
        i++;
    }
    return exts;
}

private string[] knownExtensions()
{
    string[] exts = catalogExtensions();
    foreach (t; trackedExtensions())
    {
        bool have = false;
        foreach (e; exts)
            if (e == t)
                have = true;
        if (!have)
            exts ~= t;
    }
    return exts;
}

private bool restoreOne(string ext)
{
    string current = regSz(handlerKey(ext), null);
    string prev = regSz(prevKey(ext), null);
    if (current != ourClsid)
    {
        if (prev.length)
            writefln("%s already reverted", ext);
        else
            writefln("%s is not using this handler", ext);
        return false;
    }
    if (prev.length && prev != "-")
    {
        if (!writeSz(handlerKey(ext), null, prev))
            return false;
        writefln("%s restored %s", ext, prev);
    }
    else
    {
        deleteTree(handlerKey(ext));
        writefln("%s restored (no previous handler)", ext);
    }
    return true;
}

private bool installOne(string ext)
{
    string key = handlerKey(ext);
    string current = regSz(key, null);
    string previous = prevKey(ext);
    if (current != ourClsid)
    {
        if (!writeSz(previous, null, current.length ? current : "-"))
            return false;
    }
    return writeSz(key, null, ourClsid);
}

private bool writeInproc(string dllPath)
{
    string key = `Software\Classes\CLSID\` ~ ourClsid ~ `\InprocServer32`;
    if (!writeSz(key, null, dllPath))
        return false;
    return writeSz(key, "ThreadingModel", "Apartment");
}

private bool writeSz(string sub, const(char)[] name, string value)
{
    const(wchar)* nameW = name.length ? name.toUTF16z : null;
    HKEY h;
    DWORD disp;
    if (RegCreateKeyExW(HKEY_CURRENT_USER, sub.toUTF16z, 0, null, 0, KEY_WRITE, null, &h, &disp) != ERROR_SUCCESS)
    {
        stderr.writefln("registry create failed: %s", sub);
        return false;
    }
    scope (exit)
        RegCloseKey(h);
    auto w = value.toUTF16z;
    int n = 0;
    while (w[n])
        n++;
    DWORD cb = cast(DWORD) ((n + 1) * wchar.sizeof);
    if (RegSetValueExW(h, nameW, 0, REG_SZ, cast(LPBYTE) w, cb) != ERROR_SUCCESS)
    {
        stderr.writefln("registry write failed: %s", sub);
        return false;
    }
    return true;
}

private string regSz(string sub, const(char)[] name)
{
    HKEY h;
    const(wchar)* nameW = name.length ? name.toUTF16z : null;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, sub.toUTF16z, 0, KEY_READ, &h) != ERROR_SUCCESS)
        return null;
    scope (exit)
        RegCloseKey(h);
    DWORD typ, cb;
    if (RegQueryValueExW(h, nameW, null, &typ, null, &cb) != ERROR_SUCCESS || typ != REG_SZ || cb == 0)
        return null;
    auto buf = new wchar[](cb / wchar.sizeof + 1);
    if (RegQueryValueExW(h, nameW, null, &typ, cast(LPBYTE) buf.ptr, &cb) != ERROR_SUCCESS)
        return null;
    auto n = cb / wchar.sizeof;
    if (n && buf[n - 1] == 0)
        n--;
    return toUTF8(buf[0 .. n]);
}

private void deleteTree(string sub)
{
    RegDeleteTreeW(HKEY_CURRENT_USER, sub.toUTF16z);
}
