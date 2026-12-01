module thumbdll;

import catalog;
import thumbdraw;
import core.atomic : atomicFetchAdd, atomicFetchSub;
import core.stdc.stdlib : free, malloc;
import core.stdc.string : memcpy, memset;

extern (Windows)
{
    alias HANDLE = void*;
    alias HINSTANCE = void*;
    alias HBITMAP = void*;
    alias HRESULT = int;
    alias DWORD = uint;
    alias BOOL = int;

    void* CoTaskMemAlloc(size_t);
    int CoCreateInstance(const(ubyte)*, void*, uint, const(ubyte)*, void**);
    int RegOpenKeyExW(void*, const(wchar)*, DWORD, DWORD, void**);
    int RegQueryValueExW(void*, const(wchar)*, DWORD*, DWORD*, ubyte*, DWORD*);
    int RegCloseKey(void*);
    DWORD GetModuleFileNameW(HINSTANCE, wchar*, DWORD);
    int RegCreateKeyExW(void*, const(wchar)*, DWORD, wchar*, DWORD, DWORD, void*, void**, DWORD*);
    int RegSetValueExW(void*, const(wchar)*, DWORD, DWORD, const(ubyte)*, DWORD);
    int DisableThreadLibraryCalls(HINSTANCE);
}

enum HRESULT S_OK = 0;
enum HRESULT E_NOINTERFACE = cast(HRESULT) 0x80004002;
enum HRESULT E_INVALIDARG = cast(HRESULT) 0x80070057;
enum HRESULT E_FAIL = cast(HRESULT) 0x80004005;
enum HRESULT CLASS_E_CLASSNOTAVAILABLE = cast(HRESULT) 0x80040111;
enum HRESULT CLASS_E_NOAGGREGATION = cast(HRESULT) 0x80040110;
enum HRESULT WTS_E_FAILEDEXTRACTION = cast(HRESULT) 0x8004B200;
enum int WTSAT_RGB = 1;
enum void* HKEY_CURRENT_USER = cast(void*) 0x80000001;
enum DWORD KEY_READ = 0x20019;

struct Side
{
    void* vtbl;
    Object* obj;
}

struct Object
{
    uint refs;
    wchar* path;
    Side initSide;
    Side thumbSide;
}

struct Factory
{
    void* vtbl;
    uint refs;
}

extern (Windows)
{
    alias FnQI = HRESULT function(void*, const(ubyte)*, void**);
    alias FnAR = uint function(void*);
    alias FnREL = uint function(void*);
    alias FnInit = HRESULT function(void*, const(wchar)*, DWORD);
    alias FnThumb = HRESULT function(void*, uint, HBITMAP*, int*);
    alias FnCreate = HRESULT function(void*, void*, const(ubyte)*, void**);
    alias FnLock = HRESULT function(void*, int);
}

struct InitVtbl
{
    FnQI qi;
    FnAR add;
    FnREL rel;
    FnInit init;
}

struct ThumbVtbl
{
    FnQI qi;
    FnAR add;
    FnREL rel;
    FnThumb get;
}

struct FactoryVtbl
{
    FnQI qi;
    FnAR add;
    FnREL rel;
    FnCreate create;
    FnLock lock;
}

__gshared HINSTANCE g_inst;
__gshared InitVtbl g_initVtbl;
__gshared ThumbVtbl g_thumbVtbl;
__gshared FactoryVtbl g_factoryVtbl;
__gshared int g_vtblReady;

private void ensureVtbl()
{
    if (g_vtblReady)
        return;
    g_initVtbl.qi = &qi;
    g_initVtbl.add = &addRef;
    g_initVtbl.rel = &release;
    g_initVtbl.init = &initialize;
    g_thumbVtbl.qi = &qi;
    g_thumbVtbl.add = &addRef;
    g_thumbVtbl.rel = &release;
    g_thumbVtbl.get = &getThumbnail;
    g_factoryVtbl.qi = &factoryQI;
    g_factoryVtbl.add = &factoryAdd;
    g_factoryVtbl.rel = &factoryRelease;
    g_factoryVtbl.create = &factoryCreate;
    g_factoryVtbl.lock = &factoryLock;
    g_vtblReady = 1;
}

private bool guidEq(const(ubyte)* a, const(ubyte)* b)
{
    int i;
    for (i = 0; i < 16; i++)
        if (a[i] != b[i])
            return false;
    return true;
}

private void writeGuid(ubyte* dest, uint d1, ushort d2, ushort d3, ubyte[8] d4)
{
    memcpy(dest, &d1, 4);
    memcpy(dest + 4, &d2, 2);
    memcpy(dest + 6, &d3, 2);
    memcpy(dest + 8, d4.ptr, 8);
}

private void iidUnknown(ubyte* d)
{
    writeGuid(d, 0, 0, 0, [0xC0, 0, 0, 0, 0, 0, 0, 0x46]);
}

private void iidClassFactory(ubyte* d)
{
    writeGuid(d, 1, 0, 0, [0xC0, 0, 0, 0, 0, 0, 0, 0x46]);
}

private void iidInitFile(ubyte* d)
{
    writeGuid(d, 0xb7d14566, 0x0507, 0x4065, [0x8c, 0x1c, 0x99, 0x6e, 0x9d, 0x9d, 0x1f, 0x8b]);
}

private void iidThumb(ubyte* d)
{
    writeGuid(d, 0xe357fccd, 0xa995, 0x4576, [0xb0, 0x1f, 0x23, 0x46, 0x30, 0x15, 0x4e, 0x96]);
}

extern (Windows) HRESULT qi(void* self, const(ubyte)* riid, void** ppv)
{
    Side* side = cast(Side*) self;
    Object* obj = side.obj;
    ubyte[16] a;
    ubyte[16] b;
    ubyte[16] c;
    iidUnknown(a.ptr);
    iidInitFile(b.ptr);
    iidThumb(c.ptr);
    if (guidEq(riid, a.ptr) || guidEq(riid, b.ptr))
    {
        *ppv = &obj.initSide;
        addRef(&obj.initSide);
        return S_OK;
    }
    if (guidEq(riid, c.ptr))
    {
        *ppv = &obj.thumbSide;
        addRef(&obj.thumbSide);
        return S_OK;
    }
    *ppv = null;
    return E_NOINTERFACE;
}

extern (Windows) uint addRef(void* self)
{
    Object* obj = (cast(Side*) self).obj;
    return atomicFetchAdd(obj.refs, 1u) + 1;
}

extern (Windows) uint release(void* self)
{
    Object* obj = (cast(Side*) self).obj;
    uint n = atomicFetchSub(obj.refs, 1u) - 1;
    if (n == 0)
    {
        free(obj.path);
        free(obj);
    }
    return n;
}

extern (Windows) HRESULT initialize(void* self, const(wchar)* path, DWORD)
{
    Object* obj = (cast(Side*) self).obj;
    if (!path)
        return E_INVALIDARG;
    int n = 0;
    while (path[n])
        n++;
    wchar* copy = cast(wchar*) malloc((n + 1) * wchar.sizeof);
    if (!copy)
        return E_FAIL;
    int i;
    for (i = 0; i < n; i++)
        copy[i] = path[i];
    copy[n] = 0;
    free(obj.path);
    obj.path = copy;
    return S_OK;
}

extern (Windows) HRESULT getThumbnail(void* self, uint cx, HBITMAP* phbmp, int* alpha)
{
    Object* obj = (cast(Side*) self).obj;
    if (!phbmp || !obj.path)
        return E_INVALIDARG;
    HBITMAP bmp;
    int rc = drawThumbnailBitmap(obj.path, null, cx, &bmp);
    if (rc == 0)
    {
        *phbmp = bmp;
        if (alpha)
            *alpha = WTSAT_RGB;
        return S_OK;
    }
    if (rc == 1)
        return forwardThumbnail(obj.path, cx, phbmp, alpha);
    return E_FAIL;
}

private HRESULT forwardThumbnail(const(wchar)* path, uint cx, HBITMAP* phbmp, int* alpha)
{
    wchar[16] ext;
    if (!fileExt(path, ext.ptr, 16))
        return WTS_E_FAILEDEXTRACTION;
    wchar[80] prev;
    if (!readPrevious(ext.ptr, prev.ptr, 80))
        return WTS_E_FAILEDEXTRACTION;
    ubyte[16] got;
    ubyte[16] ours;
    if (!parseGuid(prev.ptr, got.ptr))
        return WTS_E_FAILEDEXTRACTION;
    thumbClsidBytes(ours.ptr);
    if (guidEq(got.ptr, ours.ptr))
        return WTS_E_FAILEDEXTRACTION;
    ubyte[16] unkId;
    iidUnknown(unkId.ptr);
    void* unk;
    if (CoCreateInstance(got.ptr, null, 1, unkId.ptr, &unk) < 0 || !unk)
        return WTS_E_FAILEDEXTRACTION;
    ubyte[16] initId;
    iidInitFile(initId.ptr);
    void* initPtr;
    FnQI prevQI = cast(FnQI)(*cast(void***) unk)[0];
    if (prevQI(unk, initId.ptr, &initPtr) < 0)
    {
        releaseUnknown(unk);
        return WTS_E_FAILEDEXTRACTION;
    }
    FnInit initFn = cast(FnInit)(*cast(void***) initPtr)[3];
    HRESULT hr = initFn(initPtr, path, 0);
    if (hr < 0)
    {
        releaseUnknown(initPtr);
        releaseUnknown(unk);
        return WTS_E_FAILEDEXTRACTION;
    }
    ubyte[16] thumbId;
    iidThumb(thumbId.ptr);
    void* thumbPtr;
    FnQI initQI = cast(FnQI)(*cast(void***) initPtr)[0];
    if (initQI(initPtr, thumbId.ptr, &thumbPtr) < 0)
    {
        releaseUnknown(initPtr);
        releaseUnknown(unk);
        return WTS_E_FAILEDEXTRACTION;
    }
    FnThumb thumbFn = cast(FnThumb)(*cast(void***) thumbPtr)[3];
    hr = thumbFn(thumbPtr, cx, phbmp, alpha);
    releaseUnknown(thumbPtr);
    releaseUnknown(initPtr);
    releaseUnknown(unk);
    return hr;
}

private void releaseUnknown(void* p)
{
    if (!p)
        return;
    FnREL rel = cast(FnREL)(*cast(void***) p)[2];
    rel(p);
}

private bool fileExt(const(wchar)* path, wchar* dest, int cap)
{
    int n = 0;
    while (path[n])
        n++;
    int slash = -1;
    int i;
    for (i = 0; i < n; i++)
        if (path[i] == '\\' || path[i] == '/')
            slash = i;
    int dot = -1;
    for (i = slash + 1; i < n; i++)
        if (path[i] == '.')
            dot = i;
    if (dot <= slash + 1)
        return false;
    int w = 0;
    for (i = dot; i < n && w + 1 < cap; i++)
    {
        wchar c = path[i];
        if (c >= 'A' && c <= 'Z')
            c = cast(wchar) (c + 32);
        dest[w++] = c;
    }
    dest[w] = 0;
    return w > 1;
}

private bool readPrevious(const(wchar)* ext, wchar* dest, int cap)
{
    wchar[160] sub;
    const(wchar)* prefix = "Software\\Dev-Centr\\Switchyard\\ThumbPrevious\\"w.ptr;
    int n = 0;
    int i = 0;
    while (prefix[i] && n + 1 < 160)
        sub[n++] = prefix[i++];
    i = 0;
    while (ext[i] && n + 1 < 160)
        sub[n++] = ext[i++];
    sub[n] = 0;
    void* h;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, sub.ptr, 0, KEY_READ, &h) != 0)
        return false;
    DWORD typ;
    DWORD cb = cast(DWORD) (cap * wchar.sizeof);
    int rc = RegQueryValueExW(h, null, null, &typ, cast(ubyte*) dest, &cb);
    RegCloseKey(h);
    if (rc != 0 || typ != 1 || dest[0] == 0 || dest[0] == '-')
        return false;
    return true;
}

private int hexNibble(wchar c)
{
    if (c >= '0' && c <= '9')
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}

private bool parseGuid(const(wchar)* s, ubyte* dest)
{
    if (s[0] == '{')
        s++;
    int[5] groups = [8, 4, 4, 4, 12];
    wchar[40] hex;
    int n = 0;
    int g;
    for (g = 0; g < 5; g++)
    {
        int k;
        for (k = 0; k < groups[g]; k++)
        {
            if (hexNibble(s[0]) < 0)
                return false;
            hex[n++] = s[0];
            s++;
        }
        if (g < 4)
        {
            if (*s != '-')
                return false;
            s++;
        }
    }
    ubyte[16] raw;
    int i;
    for (i = 0; i < 16; i++)
    {
        int hi = hexNibble(hex[i * 2]);
        int lo = hexNibble(hex[i * 2 + 1]);
        raw[i] = cast(ubyte) ((hi << 4) | lo);
    }
    uint d1 = (cast(uint) raw[0] << 24) | (cast(uint) raw[1] << 16) | (cast(uint) raw[2] << 8) | raw[3];
    ushort d2 = cast(ushort) ((raw[4] << 8) | raw[5]);
    ushort d3 = cast(ushort) ((raw[6] << 8) | raw[7]);
    ubyte[8] d4;
    for (i = 0; i < 8; i++)
        d4[i] = raw[8 + i];
    writeGuid(dest, d1, d2, d3, d4);
    return true;
}

extern (Windows) HRESULT factoryQI(void* self, const(ubyte)* riid, void** ppv)
{
    ubyte[16] a;
    ubyte[16] b;
    iidUnknown(a.ptr);
    iidClassFactory(b.ptr);
    if (guidEq(riid, a.ptr) || guidEq(riid, b.ptr))
    {
        *ppv = self;
        factoryAdd(self);
        return S_OK;
    }
    *ppv = null;
    return E_NOINTERFACE;
}

extern (Windows) uint factoryAdd(void* self)
{
    return atomicFetchAdd((cast(Factory*) self).refs, 1u) + 1;
}

extern (Windows) uint factoryRelease(void* self)
{
    Factory* f = cast(Factory*) self;
    uint n = atomicFetchSub(f.refs, 1u) - 1;
    if (n == 0)
        free(f);
    return n;
}

extern (Windows) HRESULT factoryCreate(void* self, void* outer, const(ubyte)* riid, void** ppv)
{
    if (outer)
        return CLASS_E_NOAGGREGATION;
    ensureVtbl();
    Object* obj = cast(Object*) malloc(Object.sizeof);
    if (!obj)
        return E_FAIL;
    memset(obj, 0, Object.sizeof);
    obj.initSide.vtbl = &g_initVtbl;
    obj.initSide.obj = obj;
    obj.thumbSide.vtbl = &g_thumbVtbl;
    obj.thumbSide.obj = obj;
    HRESULT hr = qi(&obj.initSide, riid, ppv);
    if (hr < 0)
        free(obj);
    return hr;
}

extern (Windows) HRESULT factoryLock(void*, int)
{
    return S_OK;
}

extern (Windows) export BOOL DllMain(HINSTANCE inst, DWORD reason, void*)
{
    if (reason == 1)
    {
        g_inst = inst;
        DisableThreadLibraryCalls(inst);
        ensureVtbl();
    }
    return 1;
}

extern (Windows) export HRESULT DllGetClassObject(const(ubyte)* rclsid, const(ubyte)* riid, void** ppv)
{
    ensureVtbl();
    ubyte[16] ours;
    thumbClsidBytes(ours.ptr);
    if (!guidEq(rclsid, ours.ptr))
        return CLASS_E_CLASSNOTAVAILABLE;
    Factory* f = cast(Factory*) malloc(Factory.sizeof);
    if (!f)
        return E_FAIL;
    memset(f, 0, Factory.sizeof);
    f.vtbl = &g_factoryVtbl;
    f.refs = 0;
    HRESULT hr = factoryQI(f, riid, ppv);
    if (hr < 0)
        free(f);
    return hr;
}

extern (Windows) export HRESULT DllCanUnloadNow()
{
    return 1;
}

extern (Windows) export int SwitchyardRenderFile(const(wchar)* path, uint cx, const(wchar)* bmpPath)
{
    return renderThumbnailFile(path, null, cx, bmpPath);
}
