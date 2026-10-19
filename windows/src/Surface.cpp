#include "Surface.h"

#include <QGuiApplication>
#include <QWindow>
#include <dwmapi.h>

QList<Surface *> Surface::s_all;

namespace {

constexpr const wchar_t *kClass = L"TuckWinSurface";
// Windows 11's solid layer (what acrylic falls back to with transparency
// effects off), and the tint laid over the blur with them on: dark and light.
constexpr COLORREF kSolid = RGB(0x20, 0x20, 0x20);
constexpr DWORD kTint = 0xB8202020;   // AABBGGRR
constexpr COLORREF kSolidLight = RGB(0xf9, 0xf9, 0xf9);
constexpr DWORD kTintLight = 0xB8F9F9F9;

// Undocumented but long stable (TranslucentTB, RetroBar): the only acrylic
// that keeps showing on a window that is never active. The documented system
// backdrops fall back to solid whenever their window loses activation.
struct AccentPolicy { int state, flags; DWORD gradient; int animation; };
struct CompositionData { int attribute; void *data; SIZE_T size; };
using SetWca = BOOL(WINAPI *)(HWND, CompositionData *);

void setAccent(HWND h, bool acrylic, bool light)
{
    static auto fn = reinterpret_cast<SetWca>(GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetWindowCompositionAttribute"));
    if (!fn) return;
    AccentPolicy a{ acrylic ? 4 : 0, 2, light ? kTintLight : kTint, 0 };   // 4: ACCENT_ENABLE_ACRYLICBLURBEHIND
    CompositionData d{ 19, &a, sizeof(a) };           // 19: WCA_ACCENT_POLICY
    fn(h, &d);
}

} // namespace

bool Surface::transparencyOn()
{
    DWORD v = 1, size = sizeof(v);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &v, &size);
    return v != 0;
}

// Windows mode: what the taskbar, Start and the shell's flyouts follow.
bool Surface::lightOn()
{
    DWORD v = 0, size = sizeof(v);   // missing: dark
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &v, &size);
    return v != 0;
}

Surface::Surface(QWindow *content) : QObject(content), m_content(content)
{
    static bool registered = false;
    HINSTANCE inst = GetModuleHandleW(nullptr);
    if (!registered) {
        WNDCLASSW c{};
        c.lpfnWndProc = proc;
        c.hInstance = inst;
        c.lpszClassName = kClass;
        c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        RegisterClassW(&c);
        registered = true;
    }
    m_h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST, kClass, L"tuck-win surface", WS_POPUP,
                          0, 0, 1, 1, nullptr, nullptr, inst, nullptr);
    SetWindowLongPtrW(m_h, GWLP_USERDATA, LONG_PTR(this));
    int corner = 2;                                  // DWMWCP_ROUND
    DwmSetWindowAttribute(m_h, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
    BOOL yes = TRUE;
    DwmSetWindowAttribute(m_h, DWMWA_TRANSITIONS_FORCEDISABLED, &yes, sizeof(yes));
    DwmSetWindowAttribute(m_h, DWMWA_EXCLUDED_FROM_PEEK, &yes, sizeof(yes));

    m_c = HWND(content->winId());
    qApp->installNativeEventFilter(this);
    for (auto sig : { &QWindow::xChanged, &QWindow::yChanged, &QWindow::widthChanged, &QWindow::heightChanged })
        connect(content, sig, this, [this] { follow(); });
    connect(content, &QWindow::visibleChanged, this, [this] { follow(); });
    s_all.append(this);
    refresh();
    follow();
}

Surface::~Surface()
{
    qApp->removeNativeEventFilter(this);
    s_all.removeAll(this);
    DestroyWindow(m_h);
}

void Surface::refreshAll()
{
    for (Surface *s : std::as_const(s_all)) s->refresh();
}

void Surface::refresh()
{
    m_acrylic = transparencyOn();
    m_light = lightOn();
    // Dark mode darkens the DWM border and shadow; light keeps Windows' own.
    BOOL dark = !m_light;
    DwmSetWindowAttribute(m_h, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
    setAccent(m_h, m_acrylic, m_light);
    InvalidateRect(m_h, nullptr, TRUE);
}

void Surface::follow()
{
    if (!m_content->isVisible() || !IsWindowVisible(m_c)) { ShowWindow(m_h, SW_HIDE); return; }
    QRect g = m_content->geometry();
    // Inserted after the content: directly behind it, in its (topmost) band.
    SetWindowPos(m_h, m_c, g.x(), g.y(), g.width(), g.height(), SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

// Whenever the content window moves in the z-order (Qt raises it when it is
// shown), the surface goes straight back behind it.
bool Surface::nativeEventFilter(const QByteArray &type, void *message, qintptr *)
{
    if (type != "windows_generic_MSG") return false;
    auto *m = static_cast<MSG *>(message);
    if (m->hwnd == m_c && m->message == WM_WINDOWPOSCHANGED) {
        auto *wp = reinterpret_cast<WINDOWPOS *>(m->lParam);
        if (!(wp->flags & SWP_NOZORDER) || (wp->flags & (SWP_SHOWWINDOW | SWP_HIDEWINDOW))) follow();
    }
    return false;
}

LRESULT CALLBACK Surface::proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    auto *self = reinterpret_cast<Surface *>(GetWindowLongPtrW(h, GWLP_USERDATA));
    switch (msg) {
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(h, &ps);
        // Under acrylic the client must be clear (black reads as alpha 0).
        HBRUSH b = CreateSolidBrush(self && self->m_acrylic ? RGB(0, 0, 0)
                                       : self && self->m_light ? kSolidLight : kSolid);
        FillRect(dc, &ps.rcPaint, b);
        DeleteObject(b);
        EndPaint(h, &ps);
        return 0;
    }
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    }
    return DefWindowProcW(h, msg, wp, lp);
}
