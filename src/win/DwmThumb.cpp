#include "DwmThumb.h"

#include <QGuiApplication>
#include <QTimer>

namespace {

constexpr const wchar_t *kOverlayClass = L"PocketPreviewOverlay";
// Pocket's dark solid layer, what the pane is drawn on.
constexpr COLORREF kBackground = RGB(0x20, 0x20, 0x20);
// A job for the overlay's own thread, posted by OverlayWindow::post.
constexpr UINT kRun = WM_APP + 0x50;

struct OverlayData
{
    std::function<void(QSize)> onSize;
};

LRESULT CALLBACK overlayProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg) {
    case WM_NCCREATE: {
        auto *cs = reinterpret_cast<CREATESTRUCTW *>(lp);
        SetWindowLongPtrW(h, GWLP_USERDATA, LONG_PTR(cs->lpCreateParams));
        break;
    }
    case WM_NCDESTROY:
        delete reinterpret_cast<OverlayData *>(GetWindowLongPtrW(h, GWLP_USERDATA));
        SetWindowLongPtrW(h, GWLP_USERDATA, 0);
        break;
    case WM_SIZE: {
        auto *d = reinterpret_cast<OverlayData *>(GetWindowLongPtrW(h, GWLP_USERDATA));
        if (d && d->onSize) d->onSize(QSize(LOWORD(lp), HIWORD(lp)));
        return 0;
    }
    case kRun: {
        auto *fn = reinterpret_cast<std::function<void()> *>(lp);
        if (fn) (*fn)();
        delete fn;
        return 0;
    }
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(h, &ps);
        HBRUSH b = CreateSolidBrush(kBackground);
        FillRect(dc, &ps.rcPaint, b);
        DeleteObject(b);
        EndPaint(h, &ps);
        return 0;
    }
    // A click in a preview (scrolling a document, say) must not take the
    // activation from Pocket's window, or Pocket would close on focus loss.
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    }
    return DefWindowProcW(h, msg, wp, lp);
}

} // namespace

HWND OverlayWindow::create(HWND owner, std::function<void(QSize)> onSize)
{
    HINSTANCE inst = GetModuleHandleW(nullptr);
    // Registering twice (or from two threads) fails harmlessly with
    // ERROR_CLASS_ALREADY_EXISTS; the class is the same each time.
    WNDCLASSW c{};
    c.lpfnWndProc = overlayProc;
    c.hInstance = inst;
    c.lpszClassName = kOverlayClass;
    c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&c);
    // Topmost like Pocket's window, a tool window so it stays off the taskbar
    // and Alt+Tab, and never activated. The owner may be null (see
    // PreviewHost for why its window has none). WS_CLIPCHILDREN so the background paint
    // never draws over a preview handler's child window.
    HWND h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST, kOverlayClass, L"pocket preview",
                             WS_POPUP | WS_CLIPCHILDREN, 0, 0, 1, 1, owner, nullptr, inst,
                             new OverlayData{ std::move(onSize) });
    if (!h) return nullptr;
    BOOL yes = TRUE;
    DwmSetWindowAttribute(h, DWMWA_USE_IMMERSIVE_DARK_MODE, &yes, sizeof(yes));
    DwmSetWindowAttribute(h, DWMWA_TRANSITIONS_FORCEDISABLED, &yes, sizeof(yes));
    DwmSetWindowAttribute(h, DWMWA_EXCLUDED_FROM_PEEK, &yes, sizeof(yes));
    // Square: the pane is an inner rectangle, not a window of its own.
    int corner = 1;   // DWMWCP_DONOTROUND
    DwmSetWindowAttribute(h, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
    return h;
}

void OverlayWindow::destroy(HWND h)
{
    if (h) DestroyWindow(h);
}

bool OverlayWindow::post(HWND h, std::function<void()> fn)
{
    auto *job = new std::function<void()>(std::move(fn));
    if (h && PostMessageW(h, kRun, 0, LPARAM(job))) return true;
    delete job;
    return false;
}

OverlayWindow::OverlayWindow(QWindow *owner, HWND overlay, QObject *parent)
    : QObject(parent), m_owner(owner), m_h(overlay)
{
    if (!owner) return;
    m_o = HWND(owner->winId());
    m_owned = m_h && GetWindow(m_h, GW_OWNER) == m_o;
    qApp->installNativeEventFilter(this);
    for (auto sig : { &QWindow::xChanged, &QWindow::yChanged, &QWindow::widthChanged, &QWindow::heightChanged })
        connect(owner, sig, this, [this] { follow(); });
    connect(owner, &QWindow::visibleChanged, this, [this] { follow(); });
    connect(owner, &QWindow::opacityChanged, this, [this] { follow(); });
}

OverlayWindow::~OverlayWindow()
{
    qApp->removeNativeEventFilter(this);
}

void OverlayWindow::setRect(const QRect &rectInOwner)
{
    if (rectInOwner == m_rect) return;
    m_rect = rectInOwner;
    follow();
}

void OverlayWindow::setWanted(bool on)
{
    if (on == m_wanted) return;
    m_wanted = on;
    follow();
}

void OverlayWindow::follow(bool raise)
{
    if (!m_h) return;
    // Shown only over a settled window: during the open and close fades the
    // owner is partly transparent and an opaque rectangle over it would
    // stand out, so the overlay waits (or leaves first).
    const bool show = m_wanted && m_owner && m_owner->isVisible() && IsWindowVisible(m_o)
                      && m_owner->opacity() >= 0.999 && !m_rect.isEmpty();
    // Asynchronous forms throughout: the overlay's thread may be busy in a
    // slow preview handler, and the UI must not wait for it.
    if (!show) {
        if (m_shown) SetWindowPos(m_h, nullptr, 0, 0, 0, 0,
                                  SWP_HIDEWINDOW | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
        m_shown = false;
        return;
    }
    POINT p{ m_rect.x(), m_rect.y() };
    ClientToScreen(m_o, &p);
    // An owned overlay stays above its owner by itself; HWND_TOP when it
    // appears puts it at the top of that group. An unowned one (another
    // thread's) goes to the top of the topmost band whenever it appears or
    // the owner moves in the z-order, which puts it right over the owner,
    // the foreground window while Pocket is open.
    UINT flags = SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS | SWP_SHOWWINDOW;
    if (m_shown && !raise) flags |= SWP_NOZORDER;
    SetWindowPos(m_h, m_owned ? HWND_TOP : HWND_TOPMOST, p.x, p.y, m_rect.width(), m_rect.height(), flags);
    m_shown = true;
}

// Moves of the owner that Qt does not report as geometry changes (a
// SetWindowPos from outside, the z-order) still bring the overlay along.
bool OverlayWindow::nativeEventFilter(const QByteArray &type, void *message, qintptr *)
{
    if (type != "windows_generic_MSG" || !m_o) return false;
    auto *m = static_cast<MSG *>(message);
    if (m->hwnd == m_o && m->message == WM_WINDOWPOSCHANGED)
        follow(!(reinterpret_cast<WINDOWPOS *>(m->lParam)->flags & SWP_NOZORDER));
    return false;
}

// ── DwmThumb ─────────────────────────────────────────────────────────

DwmThumb::DwmThumb(QWindow *dest, QObject *parent) : QObject(parent), m_dest(dest)
{
    if (dest) {
        dest->winId();
        // In the window itself the thumbnail fades with it.
        connect(dest, &QWindow::opacityChanged, this, [this] {
            if (isDirect()) place();
        });
    }
    // The source can close, resize or move between monitors at any time and
    // DWM says nothing; a light poll while shown notices.
    m_poll = new QTimer(this);
    m_poll->setInterval(250);
    connect(m_poll, &QTimer::timeout, this, &DwmThumb::check);
}

DwmThumb::~DwmThumb()
{
    hide();
    if (m_overlay) {
        HWND h = m_overlay->hwnd();
        delete m_overlay;
        OverlayWindow::destroy(h);
    }
}

HWND DwmThumb::overlay() const
{
    return m_overlay ? m_overlay->hwnd() : nullptr;
}

QRect DwmThumb::fit(const QSize &src, const QRect &box)
{
    if (src.isEmpty() || box.isEmpty()) return box;
    const double s = qMin(1.0, qMin(double(box.width()) / src.width(), double(box.height()) / src.height()));
    const int w = qMax(1, int(src.width() * s + 0.5)), h = qMax(1, int(src.height() * s + 0.5));
    return QRect(box.x() + (box.width() - w) / 2, box.y() + (box.height() - h) / 2, w, h);
}

namespace {

// The source's client area: SOURCECLIENTAREAONLY draws just that, so the
// fit uses its size. A minimized window reports an empty client; its
// restored size stands in, and DWM shows its last picture.
QSize sourceSize(HWND source, HTHUMBNAIL thumb)
{
    RECT r{};
    if (!IsIconic(source) && GetClientRect(source, &r) && r.right > 0 && r.bottom > 0)
        return QSize(r.right, r.bottom);
    WINDOWPLACEMENT wp{ sizeof(wp) };
    if (GetWindowPlacement(source, &wp)) {
        const RECT &n = wp.rcNormalPosition;
        if (n.right > n.left && n.bottom > n.top) return QSize(n.right - n.left, n.bottom - n.top);
    }
    SIZE s{};
    if (thumb && SUCCEEDED(DwmQueryThumbnailSourceSize(thumb, &s)) && s.cx > 0 && s.cy > 0) return QSize(s.cx, s.cy);
    return {};
}

} // namespace

bool DwmThumb::registerInto(HWND target)
{
    HTHUMBNAIL t = nullptr;
    if (!target || FAILED(DwmRegisterThumbnail(target, m_source, &t)) || !t) return false;
    m_thumb = t;
    return true;
}

void DwmThumb::show(HWND source, const QRect &rectInDest)
{
    if (!m_dest || !source || !IsWindow(source)) {
        hide();
        return;
    }
    if (source != m_source || !m_thumb) {
        hide();
        m_source = source;
        const HWND dest = HWND(m_dest->winId());
        if (m_preferOverlay || !registerInto(dest)) {
            if (!m_overlay) m_overlay = new OverlayWindow(m_dest, OverlayWindow::create(dest), this);
            m_inOverlay = registerInto(m_overlay->hwnd());
        }
        if (!m_thumb) {
            qWarning() << "pocket: no DWM thumbnail for window" << Qt::hex << quintptr(source);
            m_source = nullptr;
            return;
        }
        m_sourceSize = {};
    }
    m_box = rectInDest;
    place();
    if (m_inOverlay) m_overlay->setWanted(true);
    m_poll->start();
}

void DwmThumb::hide()
{
    m_poll->stop();
    if (m_overlay) m_overlay->setWanted(false);
    if (m_thumb) DwmUnregisterThumbnail(m_thumb);
    m_thumb = nullptr;
    m_source = nullptr;
    m_inOverlay = false;
    m_fitted = {};
}

void DwmThumb::place()
{
    if (!m_thumb) return;
    m_sourceSize = sourceSize(m_source, m_thumb);
    m_fitted = fit(m_sourceSize, m_box);
    // In the overlay the thumbnail fills it, and the overlay hides during
    // fades; in the window it sits at the fitted rect and fades along.
    const QRect r = m_inOverlay ? QRect(QPoint(0, 0), m_fitted.size()) : m_fitted;
    DWM_THUMBNAIL_PROPERTIES p{};
    p.dwFlags = DWM_TNP_RECTDESTINATION | DWM_TNP_VISIBLE | DWM_TNP_OPACITY | DWM_TNP_SOURCECLIENTAREAONLY;
    p.rcDestination = { r.left(), r.top(), r.left() + r.width(), r.top() + r.height() };
    p.fVisible = TRUE;
    p.opacity = m_inOverlay ? 255 : BYTE(qBound(0.0, m_dest ? m_dest->opacity() : 1.0, 1.0) * 255 + 0.5);
    p.fSourceClientAreaOnly = TRUE;
    DwmUpdateThumbnailProperties(m_thumb, &p);
    if (m_inOverlay) m_overlay->setRect(m_fitted);
}

void DwmThumb::check()
{
    if (!m_thumb) {
        m_poll->stop();
        return;
    }
    if (!IsWindow(m_source)) {
        hide();
        emit sourceClosed();
        return;
    }
    if (sourceSize(m_source, m_thumb) != m_sourceSize) place();
}
