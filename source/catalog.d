module catalog;

import core.stdc.stdlib : free, malloc;
import core.stdc.string : memcpy, memset;

extern (Windows)
{
    alias HANDLE = void*;
    alias HKEY = void*;
    alias DWORD = uint;

    int MultiByteToWideChar(uint, DWORD, const(char)*, int, wchar*, int);
    int WideCharToMultiByte(uint, DWORD, const(wchar)*, int, char*, int, const(char)*, int*);
    HANDLE CreateFileW(const(wchar)*, DWORD, DWORD, void*, DWORD, DWORD, HANDLE);
    int ReadFile(HANDLE, void*, DWORD, DWORD*, void*);
    int CloseHandle(HANDLE);
    DWORD GetFileSize(HANDLE, DWORD*);
    DWORD GetFileAttributesW(const(wchar)*);
    DWORD GetEnvironmentVariableW(const(wchar)*, wchar*, DWORD);
    int RegOpenKeyExW(HKEY, const(wchar)*, DWORD, DWORD, HKEY*);
    int RegQueryValueExW(HKEY, const(wchar)*, DWORD*, DWORD*, ubyte*, DWORD*);
    int RegCloseKey(HKEY);
}

enum uint CP_UTF8 = 65001;
enum DWORD GENERIC_READ = 0x80000000;
enum DWORD OPEN_EXISTING = 3;
enum DWORD FILE_SHARE_READ = 1;
enum DWORD FILE_ATTRIBUTE_NORMAL = 0x80;
enum DWORD INVALID_FILE_ATTRIBUTES = 0xFFFFFFFF;
enum HKEY HKEY_CURRENT_USER = cast(HKEY) 0x80000001;
enum DWORD KEY_READ = 0x20019;

struct ThumbMatch
{
    int hit;
    wchar[32] glyph;
    wchar[1024] icon;
    wchar[80] role;
}

struct Role
{
    wchar[32] glyph;
    char[72][8] names;
    int nameCount;
    char[20][8] exts;
    int extCount;
    char[120][4] paths;
    int pathCount;
}

struct Claim
{
    char[180] pattern;
    wchar[32] glyph;
    wchar[520] icon;
}

extern (C) void thumbClsidBytes(ubyte* sixteen)
{
    uint d1 = 0x8f4c2a91;
    ushort d2 = 0x6b3e;
    ushort d3 = 0x4d17;
    ubyte[8] d4 = [0x9c, 0x5a, 0x1e, 0x7b, 0x0d, 0x44, 0xa2, 0xc6];
    memcpy(sixteen, &d1, 4);
    memcpy(sixteen + 4, &d2, 2);
    memcpy(sixteen + 6, &d3, 2);
    memcpy(sixteen + 8, d4.ptr, 8);
}

extern (C) const(wchar)* thumbClsidString()
{
    return "{8F4C2A91-6B3E-4D17-9C5A-1E7B0D44A2C6}"w.ptr;
}

extern (C) const(wchar)* thumbHandlerSubkey()
{
    return "{e357fccd-a995-4576-b01f-234630154e96}"w.ptr;
}

private bool fileExists(const(wchar)* path)
{
    return GetFileAttributesW(path) != INVALID_FILE_ATTRIBUTES;
}

private char* readUtf8(const(wchar)* path, size_t* outLen)
{
    *outLen = 0;
    HANDLE h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    if (h == cast(HANDLE) -1)
        return null;
    DWORD sz = GetFileSize(h, null);
    if (sz == 0xFFFFFFFF || sz > 1024 * 1024)
    {
        CloseHandle(h);
        return null;
    }
    char* buf = cast(char*) malloc(sz + 1);
    if (!buf)
    {
        CloseHandle(h);
        return null;
    }
    DWORD got;
    int ok = ReadFile(h, buf, sz, &got, null);
    CloseHandle(h);
    if (!ok)
    {
        free(buf);
        return null;
    }
    buf[got] = 0;
    size_t start = 0;
    if (got >= 3 && buf[0] == 0xEF && buf[1] == 0xBB && buf[2] == 0xBF)
        start = 3;
    *outLen = got - start;
    if (start)
    {
        size_t i;
        for (i = 0; i < *outLen; i++)
            buf[i] = buf[start + i];
        buf[*outLen] = 0;
    }
    return buf;
}

private void skipWs(const(char)* s, size_t n, size_t* i)
{
    while (*i < n)
    {
        char c = s[*i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n')
        {
            (*i)++;
            continue;
        }
        if (c == '/' && *i + 1 < n && s[*i + 1] == '/')
        {
            while (*i < n && s[*i] != '\n')
                (*i)++;
            continue;
        }
        break;
    }
}

private bool keyword(const(char)* s, size_t n, size_t* i, const(char)* word)
{
    size_t start = *i;
    skipWs(s, n, i);
    size_t k = 0;
    while (word[k])
    {
        if (*i + k >= n || s[*i + k] != word[k])
        {
            *i = start;
            return false;
        }
        k++;
    }
    if (*i > 0)
    {
        char p = s[*i - 1];
        if ((p >= 'a' && p <= 'z') || (p >= 'A' && p <= 'Z') || p == '_' || p == '-')
        {
            *i = start;
            return false;
        }
    }
    if (*i + k < n)
    {
        char c = s[*i + k];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '-')
        {
            *i = start;
            return false;
        }
    }
    *i += k;
    return true;
}

private bool consumeString(const(char)* s, size_t n, size_t* i)
{
    if (*i >= n || s[*i] != '"')
        return false;
    (*i)++;
    while (*i < n && s[*i] != '"')
        (*i)++;
    if (*i < n)
        (*i)++;
    return true;
}

private bool readValue(const(char)* s, size_t n, size_t* i, char* dest, int cap)
{
    skipWs(s, n, i);
    if (*i < n && s[*i] == '"')
        return readQuoted(s, n, i, dest, cap);
    int w = 0;
    while (*i < n)
    {
        char c = s[*i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '{' || c == '}')
            break;
        if (w + 1 < cap)
            dest[w++] = c;
        (*i)++;
    }
    dest[w] = 0;
    return w > 0;
}

private bool readQuoted(const(char)* s, size_t n, size_t* i, char* dest, int cap)
{
    skipWs(s, n, i);
    if (*i >= n || s[*i] != '"')
        return false;
    (*i)++;
    int w = 0;
    while (*i < n && s[*i] != '"')
    {
        if (w + 1 < cap)
            dest[w++] = s[*i];
        (*i)++;
    }
    if (*i < n && s[*i] == '"')
        (*i)++;
    dest[w] = 0;
    return true;
}

private void toWide(const(char)* src, wchar* dest, int cap)
{
    int n = 0;
    while (src[n])
        n++;
    int got = MultiByteToWideChar(CP_UTF8, 0, src, n, dest, cap - 1);
    if (got < 0)
        got = 0;
    dest[got] = 0;
}

private char lowerAscii(char c)
{
    if (c >= 'A' && c <= 'Z')
        return cast(char) (c + 32);
    return c;
}

private bool eqCi(const(char)* a, const(char)* b)
{
    size_t i = 0;
    for (;;)
    {
        char ca = lowerAscii(a[i]);
        char cb = lowerAscii(b[i]);
        if (ca != cb)
            return false;
        if (ca == 0)
            return true;
        i++;
    }
}

private bool wildCi(const(char)* pat, const(char)* text)
{
    const(char)* star = null;
    size_t i = 0;
    while (pat[i])
    {
        if (pat[i] == '*')
        {
            star = pat + i;
            break;
        }
        i++;
    }
    if (!star)
        return eqCi(pat, text);
    char[200] prefix;
    size_t n = cast(size_t) (star - pat);
    if (n >= prefix.length)
        n = prefix.length - 1;
    size_t k;
    for (k = 0; k < n; k++)
        prefix[k] = pat[k];
    prefix[n] = 0;
    size_t tlen = 0;
    while (text[tlen])
        tlen++;
    if (tlen < n)
        return false;
    size_t j;
    for (j = 0; j < n; j++)
    {
        if (lowerAscii(text[j]) != lowerAscii(prefix[j]))
            return false;
    }
    const(char)* suffix = star + 1;
    size_t sl = 0;
    while (suffix[sl])
        sl++;
    if (tlen < n + sl)
        return false;
    size_t s;
    for (s = 0; s < sl; s++)
    {
        if (lowerAscii(text[tlen - sl + s]) != lowerAscii(suffix[s]))
            return false;
    }
    if (sl == 0 && n > 0 && pat[n - 1] != '/' && pat[n - 1] != '\\' && text[n] == 0)
        return false;
    return true;
}

private void basenameOf(const(char)* path, char* dest, int cap)
{
    size_t i = 0;
    size_t slash = 0;
    int any = 0;
    while (path[i])
    {
        if (path[i] == '/' || path[i] == '\\')
        {
            slash = i + 1;
            any = 1;
        }
        i++;
    }
    size_t start = any ? slash : 0;
    int w = 0;
    while (path[start] && w + 1 < cap)
        dest[w++] = path[start++];
    dest[w] = 0;
}

private void extensionOf(const(char)* base, char* dest, int cap)
{
    dest[0] = 0;
    if (base[0] == '.')
        return;
    size_t i = 0;
    size_t dot = 0;
    int found = 0;
    while (base[i])
    {
        if (base[i] == '.')
        {
            dot = i;
            found = 1;
        }
        i++;
    }
    if (!found || dot == 0)
        return;
    int w = 0;
    while (base[dot] && w + 1 < cap)
        dest[w++] = lowerAscii(base[dot++]);
    dest[w] = 0;
}

private int loadRoles(const(wchar)* path, Role* roles, int cap)
{
    size_t n;
    char* buf = readUtf8(path, &n);
    if (!buf)
        return 0;
    int count = 0;
    size_t i = 0;
    while (i < n && count < cap)
    {
        if (consumeString(buf, n, &i))
            continue;
        if (!keyword(buf, n, &i, "role"))
        {
            if (i < n)
                i++;
            continue;
        }
        char[80] id;
        if (!readQuoted(buf, n, &i, id.ptr, id.length))
            continue;
        skipWs(buf, n, &i);
        if (i >= n || buf[i] != '{')
            continue;
        i++;
        Role* r = &roles[count];
        memset(r, 0, Role.sizeof);
        toWide(id.ptr, r.glyph.ptr, r.glyph.length);
        int depth = 1;
        while (i < n && depth > 0)
        {
            if (consumeString(buf, n, &i))
                continue;
            if (depth == 1 && keyword(buf, n, &i, "glyph"))
            {
                char[40] g;
                if (readValue(buf, n, &i, g.ptr, g.length))
                    toWide(g.ptr, r.glyph.ptr, r.glyph.length);
                continue;
            }
            if (depth == 1 && keyword(buf, n, &i, "name") && r.nameCount < 8)
            {
                readQuoted(buf, n, &i, r.names[r.nameCount].ptr, 72);
                r.nameCount++;
                continue;
            }
            if (depth == 1 && keyword(buf, n, &i, "extension") && r.extCount < 8)
            {
                readQuoted(buf, n, &i, r.exts[r.extCount].ptr, 20);
                r.extCount++;
                continue;
            }
            if (depth == 1 && keyword(buf, n, &i, "path") && r.pathCount < 4)
            {
                readQuoted(buf, n, &i, r.paths[r.pathCount].ptr, 120);
                r.pathCount++;
                continue;
            }
            if (buf[i] == '{')
                depth++;
            else if (buf[i] == '}')
                depth--;
            i++;
        }
        count++;
    }
    free(buf);
    return count;
}

private int loadClaims(const(wchar)* path, Claim* claims, int cap)
{
    size_t n;
    char* buf = readUtf8(path, &n);
    if (!buf)
        return 0;
    int count = 0;
    size_t i = 0;
    wchar[32] ownerGlyph;
    wchar[520] ownerIcon;
    ownerGlyph[0] = 0;
    ownerIcon[0] = 0;
    int inOwner = 0;
    while (i < n && count < cap)
    {
        if (consumeString(buf, n, &i))
            continue;
        size_t mark = i;
        if (keyword(buf, n, &i, "owner"))
        {
            char[80] id;
            readQuoted(buf, n, &i, id.ptr, id.length);
            ownerGlyph[0] = 0;
            ownerIcon[0] = 0;
            inOwner = 1;
            continue;
        }
        i = mark;
        if (inOwner && keyword(buf, n, &i, "glyph"))
        {
            char[40] g;
            if (readValue(buf, n, &i, g.ptr, g.length))
                toWide(g.ptr, ownerGlyph.ptr, ownerGlyph.length);
            continue;
        }
        i = mark;
        if (inOwner && keyword(buf, n, &i, "icon"))
        {
            char[400] g;
            if (readValue(buf, n, &i, g.ptr, g.length))
                toWide(g.ptr, ownerIcon.ptr, ownerIcon.length);
            continue;
        }
        i = mark;
        if (!keyword(buf, n, &i, "file"))
        {
            if (i < n)
                i++;
            continue;
        }
        char[180] pat;
        if (!readQuoted(buf, n, &i, pat.ptr, pat.length))
            continue;
        skipWs(buf, n, &i);
        wchar[32] glyph;
        wchar[520] icon;
        int gi;
        for (gi = 0; gi < 32; gi++)
            glyph[gi] = ownerGlyph[gi];
        for (gi = 0; gi < 520; gi++)
            icon[gi] = ownerIcon[gi];
        int sole = 1;
        if (i < n && buf[i] == '{')
        {
            i++;
            int depth = 1;
            while (i < n && depth > 0)
            {
                if (consumeString(buf, n, &i))
                    continue;
                size_t m2 = i;
                if (depth == 1 && keyword(buf, n, &i, "scope"))
                {
                    skipWs(buf, n, &i);
                    if (keyword(buf, n, &i, "keys"))
                        sole = 0;
                    else
                        keyword(buf, n, &i, "sole");
                    continue;
                }
                i = m2;
                if (depth == 1 && keyword(buf, n, &i, "glyph"))
                {
                    char[40] g;
                    if (readValue(buf, n, &i, g.ptr, g.length))
                        toWide(g.ptr, glyph.ptr, glyph.length);
                    continue;
                }
                i = m2;
                if (depth == 1 && keyword(buf, n, &i, "icon"))
                {
                    char[400] g;
                    if (readValue(buf, n, &i, g.ptr, g.length))
                        toWide(g.ptr, icon.ptr, icon.length);
                    continue;
                }
                if (i < n && buf[i] == '{')
                    depth++;
                else if (i < n && buf[i] == '}')
                    depth--;
                if (i < n)
                    i++;
            }
        }
        if (!sole)
            continue;
        Claim* c = &claims[count];
        memset(c, 0, Claim.sizeof);
        size_t p;
        for (p = 0; pat[p] && p + 1 < c.pattern.length; p++)
            c.pattern[p] = pat[p];
        c.pattern[p] = 0;
        for (gi = 0; gi < 32; gi++)
            c.glyph[gi] = glyph[gi];
        for (gi = 0; gi < 520; gi++)
            c.icon[gi] = icon[gi];
        count++;
    }
    free(buf);
    return count;
}

private bool joinPath(const(wchar)* a, const(wchar)* b, wchar* dest, int cap)
{
    int n = 0;
    int i = 0;
    while (a[i] && n + 1 < cap)
        dest[n++] = a[i++];
    if (n > 0 && dest[n - 1] != '\\' && dest[n - 1] != '/' && n + 1 < cap)
        dest[n++] = '\\';
    i = 0;
    while (b[i] && n + 1 < cap)
    {
        wchar c = b[i++];
        dest[n++] = (c == '/') ? '\\' : c;
    }
    dest[n] = 0;
    return b[0] != 0;
}

private bool rolesPathFromEnvOrReg(wchar* dest, int cap)
{
    DWORD n = GetEnvironmentVariableW("SWITCHYARD_ROLES"w.ptr, dest, cap);
    if (n > 0 && n < cap)
        return true;
    return RegOpenRead("Software\\Dev-Centr\\Switchyard"w.ptr, "RolesCatalog"w.ptr, dest, cap);
}

private bool RegOpenRead(const(wchar)* sub, const(wchar)* name, wchar* dest, int cap)
{
    HKEY h;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, sub, 0, KEY_READ, &h) != 0)
        return false;
    DWORD typ;
    DWORD cb = cast(DWORD) (cap * wchar.sizeof);
    int rc = RegQueryValueExW(h, name, null, &typ, cast(ubyte*) dest, &cb);
    RegCloseKey(h);
    if (rc != 0 || (typ != 1 && typ != 2))
        return false;
    return dest[0] != 0;
}

private bool findRepo(const(wchar)* file, wchar* root, int rootCap, wchar* own, int ownCap)
{
    wchar[1024] dir;
    int n = 0;
    int i = 0;
    while (file[i] && n + 1 < 1024)
        dir[n++] = file[i++];
    dir[n] = 0;
    int lastSep = -1;
    for (i = 0; i < n; i++)
        if (dir[i] == '\\' || dir[i] == '/')
            lastSep = i;
    if (lastSep < 0)
        return false;
    dir[lastSep] = 0;
    while (dir[0])
    {
        wchar[1200] candidate;
        if ((joinPath(dir.ptr, ".devcentr\\file-ownership.kdl"w.ptr, candidate.ptr, candidate.length)
                && fileExists(candidate.ptr))
                || (joinPath(dir.ptr, ".devcentr\\file-ownership.sdl"w.ptr, candidate.ptr, candidate.length)
                && fileExists(candidate.ptr)))
        {
            int r = 0;
            while (dir[r] && r + 1 < rootCap)
            {
                root[r] = dir[r];
                r++;
            }
            root[r] = 0;
            int o = 0;
            while (candidate[o] && o + 1 < ownCap)
            {
                own[o] = candidate[o];
                o++;
            }
            own[o] = 0;
            return true;
        }
        lastSep = -1;
        int len = 0;
        while (dir[len])
            len++;
        for (i = 0; i < len; i++)
            if (dir[i] == '\\' || dir[i] == '/')
                lastSep = i;
        if (lastSep <= 0)
            break;
        dir[lastSep] = 0;
    }
    return false;
}

private void relPath(const(wchar)* root, const(wchar)* file, char* dest, int cap)
{
    int rn = 0;
    while (root[rn])
        rn++;
    const(wchar)* rest = file + rn;
    if (*rest == '\\' || *rest == '/')
        rest++;
    int got = WideCharToMultiByte(CP_UTF8, 0, rest, -1, dest, cap, null, null);
    if (got <= 0)
        dest[0] = 0;
    int i = 0;
    while (dest[i])
    {
        if (dest[i] == '\\')
            dest[i] = '/';
        i++;
    }
}

private bool claimMatches(const(char)* pattern, const(char)* rel, const(char)* base)
{
    int slash = 0;
    int i = 0;
    while (pattern[i])
    {
        if (pattern[i] == '/' || pattern[i] == '\\')
            slash = 1;
        i++;
    }
    if (slash)
        return wildCi(pattern, rel);
    return wildCi(pattern, base) || wildCi(pattern, rel);
}

extern (C) int resolveThumbnail(const(wchar)* filePath, const(wchar)* rolesPath, ThumbMatch* dest)
{
    memset(dest, 0, ThumbMatch.sizeof);
    if (!filePath || !filePath[0])
        return 1;

    char[1200] utf;
    int got = WideCharToMultiByte(CP_UTF8, 0, filePath, -1, utf.ptr, utf.length, null, null);
    if (got <= 0)
        return -1;
    char[300] base;
    char[32] ext;
    basenameOf(utf.ptr, base.ptr, base.length);
    extensionOf(base.ptr, ext.ptr, ext.length);

    wchar[1024] root;
    wchar[1200] own;
    root[0] = 0;
    if (findRepo(filePath, root.ptr, root.length, own.ptr, own.length))
    {
        Claim[32] claims;
        int nc = loadClaims(own.ptr, claims.ptr, 32);
        char[600] rel;
        relPath(root.ptr, filePath, rel.ptr, rel.length);
        int c;
        for (c = 0; c < nc; c++)
        {
            if (!claimMatches(claims[c].pattern.ptr, rel.ptr, base.ptr))
                continue;
            dest.hit = 1;
            int g;
            for (g = 0; g < 32; g++)
                dest.glyph[g] = claims[c].glyph[g];
            if (claims[c].icon[0])
            {
                if (claims[c].icon[0] == '\\' || (claims[c].icon[0] && claims[c].icon[1] == ':'))
                {
                    for (g = 0; g < 1024; g++)
                        dest.icon[g] = claims[c].icon[g];
                }
                else
                    joinPath(root.ptr, claims[c].icon.ptr, dest.icon.ptr, dest.icon.length);
                if (!fileExists(dest.icon.ptr))
                    dest.icon[0] = 0;
            }
            toWide("owned", dest.role.ptr, dest.role.length);
            return 0;
        }
    }

    wchar[1024] roles;
    roles[0] = 0;
    if (rolesPath && rolesPath[0])
    {
        int r = 0;
        while (rolesPath[r] && r + 1 < 1024)
        {
            roles[r] = rolesPath[r];
            r++;
        }
        roles[r] = 0;
    }
    else if (!rolesPathFromEnvOrReg(roles.ptr, roles.length))
        return 1;

    Role[24] roleBuf;
    int nr = loadRoles(roles.ptr, roleBuf.ptr, 24);
    char[600] relFull;
    relFull[0] = 0;
    if (root[0])
        relPath(root.ptr, filePath, relFull.ptr, relFull.length);
    int ri;
    for (ri = 0; ri < nr; ri++)
    {
        Role* role = &roleBuf[ri];
        int matched = 0;
        int k;
        for (k = 0; k < role.nameCount; k++)
        {
            if (wildCi(role.names[k].ptr, base.ptr))
                matched = 1;
        }
        for (k = 0; k < role.extCount; k++)
        {
            if (eqCi(role.exts[k].ptr, ext.ptr))
                matched = 1;
        }
        for (k = 0; k < role.pathCount; k++)
        {
            if (relFull[0] && wildCi(role.paths[k].ptr, relFull.ptr))
                matched = 1;
        }
        if (!matched)
            continue;
        dest.hit = 1;
        int g;
        for (g = 0; g < 32; g++)
            dest.glyph[g] = role.glyph[g];
        int w = 0;
        while (role.glyph[w] && w + 1 < dest.role.length)
        {
            dest.role[w] = role.glyph[w];
            w++;
        }
        dest.role[w] = 0;
        return 0;
    }
    return 1;
}

extern (C) int listInterceptExtensions(const(wchar)* rolesPath, char* dest, int destLen)
{
    if (!dest || destLen < 8)
        return 0;
    dest[0] = 0;
    int used = 0;
    const(char)* banned = ".png\0.jpg\0.jpeg\0.gif\0.webp\0.bmp\0.svg\0.pdf\0.exe\0.dll\0.ico\0";
    const(char)*[12] docs = [".md", ".markdown", ".adoc", ".txt", ".rst", ".json", ".json5", ".kdl", ".sdl", ".toml", ".yaml", ".yml"];
    int di;
    for (di = 0; di < 12; di++)
        used = appendExt(dest, destLen, used, docs[di], banned);
    if (rolesPath && rolesPath[0])
    {
        Role[24] roleBuf;
        int nr = loadRoles(rolesPath, roleBuf.ptr, 24);
        int ri;
        for (ri = 0; ri < nr; ri++)
        {
            int k;
            for (k = 0; k < roleBuf[ri].extCount; k++)
                used = appendExt(dest, destLen, used, roleBuf[ri].exts[k].ptr, banned);
        }
    }
    return used;
}

private int appendExt(char* dest, int destLen, int used, const(char)* ext, const(char)* banned)
{
    char[24] norm;
    int i = 0;
    if (ext[0] != '.')
        norm[i++] = '.';
    int k = 0;
    while (ext[k] && i + 1 < 24)
        norm[i++] = lowerAscii(ext[k++]);
    norm[i] = 0;
    const(char)* b = banned;
    while (*b)
    {
        if (eqCi(norm.ptr, b))
            return used;
        while (*b)
            b++;
        b++;
    }
    const(char)* have = dest;
    while (*have)
    {
        if (eqCi(have, norm.ptr))
            return used;
        while (*have)
            have++;
        have++;
    }
    int n = 0;
    while (norm[n])
        n++;
    if (used + n + 2 >= destLen)
        return used;
    int w;
    for (w = 0; w < n; w++)
        dest[used++] = norm[w];
    dest[used++] = 0;
    dest[used] = 0;
    return used;
}
