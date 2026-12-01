module thumbdraw;

import catalog;
import core.stdc.stdlib : malloc, free;
import core.stdc.string : memset;

extern (Windows)
{
    alias HANDLE = void*;
    alias HBITMAP = void*;
    alias HDC = void*;
    alias HGDIOBJ = void*;
    alias HBRUSH = void*;
    alias HFONT = void*;
    alias HICON = void*;
    alias COLORREF = uint;
    alias DWORD = uint;
    alias LONG = int;
    alias WORD = ushort;
    alias BYTE = ubyte;

    struct RECT
    {
        int left, top, right, bottom;
    }

    struct BITMAPINFOHEADER
    {
        DWORD biSize;
        LONG biWidth;
        LONG biHeight;
        WORD biPlanes;
        WORD biBitCount;
        DWORD biCompression;
        DWORD biSizeImage;
        LONG biXPelsPerMeter;
        LONG biYPelsPerMeter;
        DWORD biClrUsed;
        DWORD biClrImportant;
    }

    struct BITMAPINFO
    {
        BITMAPINFOHEADER bmiHeader;
        DWORD[3] bmiColors;
    }

    struct BITMAPFILEHEADER
    {
        WORD bfType;
        DWORD bfSize;
        WORD bfReserved1;
        WORD bfReserved2;
        DWORD bfOffBits;
    }

    HDC CreateCompatibleDC(HDC);
    int DeleteDC(HDC);
    HGDIOBJ SelectObject(HDC, HGDIOBJ);
    int DeleteObject(HGDIOBJ);
    HBITMAP CreateDIBSection(HDC, const(BITMAPINFO)*, uint, void**, HANDLE, DWORD);
    HBRUSH CreateSolidBrush(COLORREF);
    int FillRect(HDC, const(RECT)*, HBRUSH);
    COLORREF SetTextColor(HDC, COLORREF);
    int SetBkMode(HDC, int);
    HFONT CreateFontW(int, int, int, int, int, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, DWORD, const(wchar)*);
    int DrawTextW(HDC, const(wchar)*, int, RECT*, uint);
    HICON LoadImageW(HANDLE, const(wchar)*, uint, int, int, uint);
    int DrawIconEx(HDC, int, int, HICON, int, int, uint, HBRUSH, uint);
    int DestroyIcon(HICON);
    HANDLE CreateFileW(const(wchar)*, DWORD, DWORD, void*, DWORD, DWORD, HANDLE);
    int WriteFile(HANDLE, const(void)*, DWORD, DWORD*, void*);
    int CloseHandle(HANDLE);
}

enum uint DIB_RGB_COLORS = 0;
enum int TRANSPARENT_ = 1;
enum int FW_SEMIBOLD = 600;
enum uint DT_CENTER = 0x01;
enum uint DT_VCENTER = 0x04;
enum uint DT_SINGLELINE = 0x20;
enum uint IMAGE_ICON = 1;
enum uint LR_LOADFROMFILE = 0x0010;
enum uint DI_NORMAL = 0x0003;
enum DWORD GENERIC_WRITE = 0x40000000;
enum DWORD CREATE_ALWAYS = 2;

extern (C) int drawThumbnailBitmap(const(wchar)* filePath, const(wchar)* rolesPath, uint cx, HBITMAP* outBmp)
{
    *outBmp = null;
    if (cx < 16)
        cx = 16;
    if (cx > 1024)
        cx = 1024;
    ThumbMatch match;
    int rc = resolveThumbnail(filePath, rolesPath, &match);
    if (rc != 0)
        return rc;

    BITMAPINFO bi;
    memset(&bi, 0, BITMAPINFO.sizeof);
    bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
    bi.bmiHeader.biWidth = cast(int) cx;
    bi.bmiHeader.biHeight = -cast(int) cx;
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    void* bits;
    HBITMAP dib = CreateDIBSection(null, &bi, DIB_RGB_COLORS, &bits, null, 0);
    if (!dib)
        return -1;

    HDC dc = CreateCompatibleDC(null);
    HGDIOBJ old = SelectObject(dc, dib);
    COLORREF rgb = glyphRgb(match.glyph.ptr);
    HBRUSH brush = CreateSolidBrush(rgb);
    RECT rcFill;
    rcFill.left = 0;
    rcFill.top = 0;
    rcFill.right = cast(int) cx;
    rcFill.bottom = cast(int) cx;
    FillRect(dc, &rcFill, brush);
    DeleteObject(brush);

    int drewIcon = 0;
    if (match.icon[0])
    {
        HICON icon = LoadImageW(null, match.icon.ptr, IMAGE_ICON, cast(int) cx, cast(int) cx, LR_LOADFROMFILE);
        if (icon)
        {
            DrawIconEx(dc, 0, 0, icon, cast(int) cx, cast(int) cx, 0, null, DI_NORMAL);
            DestroyIcon(icon);
            drewIcon = 1;
        }
    }
    if (!drewIcon)
    {
        wchar[2] letter;
        letter[0] = match.glyph[0] ? match.glyph[0] : '?';
        if (letter[0] >= 'a' && letter[0] <= 'z')
            letter[0] = cast(wchar) (letter[0] - 32);
        letter[1] = 0;
        SetBkMode(dc, TRANSPARENT_);
        SetTextColor(dc, 0x00FFFFFF);
        HFONT font = CreateFontW(cast(int) cx / 2, 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, 1, 0, 0, 0, 0, "Segoe UI"w.ptr);
        HGDIOBJ oldFont = SelectObject(dc, font);
        DrawTextW(dc, letter.ptr, 1, &rcFill, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        SelectObject(dc, oldFont);
        DeleteObject(font);
    }
    SelectObject(dc, old);
    DeleteDC(dc);
    *outBmp = dib;
    return 0;
}

private COLORREF glyphRgb(const(wchar)* glyph)
{
    if (eq(glyph, "home"))
        return rgb(47, 111, 78);
    if (eq(glyph, "license"))
        return rgb(90, 70, 130);
    if (eq(glyph, "contributing"))
        return rgb(30, 90, 140);
    if (eq(glyph, "agents"))
        return rgb(140, 80, 40);
    if (eq(glyph, "header"))
        return rgb(60, 90, 120);
    if (eq(glyph, "dlang"))
        return rgb(180, 50, 40);
    if (eq(glyph, "node"))
        return rgb(56, 120, 64);
    if (eq(glyph, "rust"))
        return rgb(160, 70, 30);
    if (eq(glyph, "go"))
        return rgb(0, 125, 156);
    if (eq(glyph, "python"))
        return rgb(40, 80, 140);
    if (eq(glyph, "c"))
        return rgb(70, 70, 150);
    if (eq(glyph, "git"))
        return rgb(200, 80, 40);
    if (eq(glyph, "security"))
        return rgb(140, 40, 40);
    if (eq(glyph, "workflow"))
        return rgb(50, 50, 60);
    return rgb(70, 84, 104);
}

private COLORREF rgb(int r, int g, int b)
{
    return cast(COLORREF) (r | (g << 8) | (b << 16));
}

private bool eq(const(wchar)* a, const(char)* b)
{
    int i = 0;
    while (b[i])
    {
        wchar c = a[i];
        if (c >= 'A' && c <= 'Z')
            c = cast(wchar) (c + 32);
        if (c != b[i])
            return false;
        i++;
    }
    return a[i] == 0;
}

extern (Windows) int GetDIBits(HDC, HBITMAP, uint, uint, void*, BITMAPINFO*, uint);

extern (C) int renderThumbnailFile(const(wchar)* filePath, const(wchar)* rolesPath, uint cx, const(wchar)* bmpPath)
{
    HBITMAP bmp;
    int rc = drawThumbnailBitmap(filePath, rolesPath, cx, &bmp);
    if (rc != 0)
        return rc;
    if (cx < 16)
        cx = 16;
    if (cx > 1024)
        cx = 1024;
    void* bits = malloc(cx * cx * 4);
    if (!bits)
    {
        DeleteObject(bmp);
        return -1;
    }
    BITMAPINFO bi;
    memset(&bi, 0, BITMAPINFO.sizeof);
    bi.bmiHeader.biSize = BITMAPINFOHEADER.sizeof;
    bi.bmiHeader.biWidth = cast(int) cx;
    bi.bmiHeader.biHeight = cast(int) cx;
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    HDC dc = CreateCompatibleDC(null);
    int rows = GetDIBits(dc, bmp, 0, cx, bits, &bi, DIB_RGB_COLORS);
    DeleteDC(dc);
    DeleteObject(bmp);
    if (!rows)
    {
        free(bits);
        return -1;
    }
    HANDLE h = CreateFileW(bmpPath, GENERIC_WRITE, 0, null, CREATE_ALWAYS, 0x80, null);
    if (h == cast(HANDLE) -1)
    {
        free(bits);
        return -1;
    }
    ubyte[54] head;
    memset(head.ptr, 0, 54);
    head[0] = 'B';
    head[1] = 'M';
    uint size = 54 + cx * cx * 4;
    head[2] = cast(ubyte) size;
    head[3] = cast(ubyte) (size >> 8);
    head[4] = cast(ubyte) (size >> 16);
    head[5] = cast(ubyte) (size >> 24);
    head[10] = 54;
    head[14] = 40;
    head[18] = cast(ubyte) cx;
    head[19] = cast(ubyte) (cx >> 8);
    head[22] = cast(ubyte) cx;
    head[23] = cast(ubyte) (cx >> 8);
    head[26] = 1;
    head[28] = 32;
    DWORD wrote;
    WriteFile(h, head.ptr, 54, &wrote, null);
    WriteFile(h, bits, cx * cx * 4, &wrote, null);
    CloseHandle(h);
    free(bits);
    return 0;
}
