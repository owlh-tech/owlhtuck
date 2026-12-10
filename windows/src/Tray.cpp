#include "Tray.h"
#include "AppIcons.h"
#include "Windows.h"

#include <shellapi.h>

Tray *Tray::s_self = nullptr;

namespace {

constexpr wchar_t kClass[] = L"Shell_TrayWnd";
constexpr ULONG_PTR kTrayData = 1;          // COPYDATASTRUCT.dwData of a Shell_NotifyIcon call
constexpr DWORD kSignature = 0x34753423;

// NOTIFYICONDATAW as it travels to the tray: its handles cut to 32 bits, so
// 32- and 64-bit apps send the same thing. An app built for an older
// Windows sends a shorter one; what it leaves out reads as zero.
struct NotifyData {
    DWORD cbSize;
    DWORD hWnd;
    UINT uID;
    UINT uFlags;
    UINT uCallbackMessage;
    DWORD hIcon;
    WCHAR szTip[128];
    DWORD dwState;
    DWORD dwStateMask;
    WCHAR szInfo[256];
    UINT uVersion;
    WCHAR szInfoTitle[64];
    DWORD dwInfoFlags;
    GUID guidItem;
    DWORD hBalloonIcon;
};
struct TrayData {
    DWORD signature;
    DWORD message;                          // NIM_*
    NotifyData nid;
};

template<class T> T handle(DWORD v) { return T(LongToHandle(LONG(v))); }

QString keyOf(HWND hwnd, UINT id, const GUID *guid)
{
    if (guid) return QStringLiteral("g") + QByteArray(reinterpret_cast<const char *>(guid), sizeof(GUID)).toHex();
    return Windows::hex(hwnd) + QLatin1Char('-') + QString::number(id, 16);
}

} // namespace

Tray::Tray(QObject *parent) : QAbstractListModel(parent)
{
    s_self = this;
    m_taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    m_guard.setInterval(500);
    connect(&m_guard, &QTimer::timeout, this, &Tray::claim);
}

Tray::~Tray()
{
    setActive(false);
    s_self = nullptr;
}

void Tray::setActive(bool on)
{
    if (on == active()) return;
    if (on) {
        static bool registered = false;
        if (!registered) {
            WNDCLASSW wc{};
            wc.lpfnWndProc = proc;
            wc.hInstance = GetModuleHandleW(nullptr);
            wc.lpszClassName = kClass;
            registered = RegisterClassW(&wc) != 0;
        }
        // Never shown, and no size: it only has to be found.
        m_h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_TOPMOST, kClass, nullptr, WS_POPUP, 0, 0, 0, 0,
                              nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!m_h) return;
        // Apps running at a lower integrity level reach Explorer's tray; ours too.
        ChangeWindowMessageFilterEx(m_h, WM_COPYDATA, MSGFLT_ALLOW, nullptr);
        m_explorer = nullptr;               // so the first claim asks every app
        m_asideUntil = 0;
        claim();
        m_guard.start();
    } else {
        m_guard.stop();
        DestroyWindow(m_h);
        m_h = nullptr;
        clear();
    }
    emit activeChanged();
}

// Our window has to be the first Shell_TrayWnd an app finds, which is the
// one highest in the z-order; Explorer puts its own back on top now and then
// (its taskbar showing, or being clicked), and this puts ours back. While
// it is out of place, apps reach Explorer's alone and Explorer still has
// everything; only a change made in that moment waits for the app's next.
// Every app is asked to hand its icons over afresh only when Explorer's
// taskbar is a new one (Explorer started again, and has them all), or this
// one just started: each ask makes every app with an icon send it again.
void Tray::claim()
{
    if (!m_h) return;
    if (m_asideUntil) {
        if (GetTickCount64() < m_asideUntil) return;
        m_asideUntil = 0;
        m_explorer = nullptr;               // ask every app again, below
    }
    if (FindWindowW(kClass, nullptr) != m_h)
        SetWindowPos(m_h, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_NOOWNERZORDER);
    HWND ex = Windows::explorerTray();
    if (ex == m_explorer) return;
    m_explorer = ex;
    clear();
    PostMessageW(HWND_BROADCAST, m_taskbarCreated, 0, 0);
}

LRESULT CALLBACK Tray::proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    Tray *t = s_self;
    if (!t || h != t->m_h) return DefWindowProcW(h, msg, wp, lp);
    if (msg == WM_COPYDATA) return t->onCopyData(HWND(wp), reinterpret_cast<const COPYDATASTRUCT *>(lp));
    // Explorer started again (it has put its new taskbar on top), or this is
    // our own ask: the guard sorts out which.
    if (msg == t->m_taskbarCreated) return 0;
    // Anything else meant for the taskbar's own private messages (Settings
    // telling it to move to another edge, say) finds ours too, being the
    // first Shell_TrayWnd: it goes on to Explorer's, sent if it was sent to
    // us, else posted. Without this Settings shows the new edge while the
    // taskbar stays where it was (and keeps its space reserved). Pointers
    // can't cross processes in these anyway, so the values travel as they came.
    if (msg >= WM_USER) return t->relay(msg, wp, lp);
    return DefWindowProcW(h, msg, wp, lp);
}

LRESULT Tray::relay(UINT msg, WPARAM wp, LPARAM lp)
{
    const HWND ex = Windows::explorerTray();
    if (qEnvironmentVariableIsSet("TUCK_DEBUG"))
        qWarning("[tray] relaying 0x%04x (%s) to Explorer", msg, InSendMessage() ? "sent" : "posted");
    if (!ex) return 0;
    if (!InSendMessage()) {
        PostMessageW(ex, msg, wp, lp);
        return 0;
    }
    DWORD_PTR r = 0;
    SendMessageTimeoutW(ex, msg, wp, lp, SMTO_ABORTIFHUNG, 1000, &r);
    return LRESULT(r);
}

// Every WM_COPYDATA goes on to Explorer's tray as it came: tray icons, and
// SHAppBarMessage's AppBar calls (an answer that is a rect Explorer writes
// straight into the caller, by the pointer and process id in the call). A
// tray icon call is also kept here first, while its icon handle is still
// sure to be alive: apps often destroy it as soon as the call returns.
//
// Explorer answers an AppBar call that comes this way, but takes a bar's
// place into the work area only while its own tray is the one found; our
// own bars step aside for theirs (stepAside). Another app's bar can't, and
// keeps its old place until the next change made while Explorer's is found.
LRESULT Tray::onCopyData(HWND from, const COPYDATASTRUCT *cd)
{
    if (!cd) return FALSE;
    const bool ours = cd->dwData == kTrayData && cd->lpData && notify(cd->lpData, cd->cbData);
    DWORD_PTR r = 0;
    bool forwarded = false;
    // With TUCK_DEBUG, a relay Explorer was slow to take: this thread waits
    // for it, up to the 2 s.
    const ULONGLONG t0 = GetTickCount64();
    if (HWND ex = Windows::explorerTray())
        forwarded = SendMessageTimeoutW(ex, WM_COPYDATA, WPARAM(from), LPARAM(cd), SMTO_ABORTIFHUNG, 2000, &r) != 0;
    if (const ULONGLONG ms = GetTickCount64() - t0; ms > 100 && qEnvironmentVariableIsSet("TUCK_DEBUG"))
        qWarning("[slow] tray relay to Explorer %llu ms%s", ms, forwarded ? "" : " (not taken)");
    if (ours) return TRUE;
    return forwarded ? LRESULT(r) : FALSE;
}

bool Tray::notify(const void *data, size_t size)
{
    if (size < offsetof(TrayData, nid) + offsetof(NotifyData, szTip)) return false;
    TrayData d{};
    memcpy(&d, data, std::min(size, sizeof(d)));
    if (d.signature != kSignature) return false;
    const NotifyData &n = d.nid;
    const HWND hwnd = handle<HWND>(n.hWnd);
    const GUID *guid = (n.uFlags & NIF_GUID) ? &n.guidItem : nullptr;
    const int row = find(hwnd, n.uID, guid);

    switch (d.message) {
    case NIM_ADD:
    case NIM_MODIFY: {
        // A modify of an icon we don't have was meant for Explorer alone
        // (sent while it was the one found); TaskbarCreated brings it here.
        if (row < 0 && d.message == NIM_MODIFY) return false;
        Icon ic = row >= 0 ? m_icons[row] : Icon{};
        if (row < 0) {
            ic.key = keyOf(hwnd, n.uID, guid);
            ic.id = n.uID;
            ic.hasGuid = guid != nullptr;
            if (guid) ic.guid = *guid;
        }
        if (hwnd) ic.hwnd = hwnd;
        if (n.uFlags & NIF_MESSAGE) ic.callback = n.uCallbackMessage;
        if (n.uFlags & NIF_ICON) {
            QImage img = AppIcons::readIcon(handle<HICON>(n.hIcon));
            if (!img.isNull()) { ic.image = img; ++ic.serial; }
        }
        if (n.uFlags & NIF_TIP) ic.tip = QString::fromWCharArray(n.szTip, int(wcsnlen(n.szTip, 128))).trimmed();
        if ((n.uFlags & NIF_STATE) && (n.dwStateMask & NIS_HIDDEN)) ic.hidden = n.dwState & NIS_HIDDEN;
        if (row < 0) {
            beginInsertRows({}, int(m_icons.size()), int(m_icons.size()));
            m_icons.append(ic);
            endInsertRows();
        } else {
            m_icons[row] = ic;
            emit dataChanged(index(row), index(row));
        }
        countMaybeChanged();
        return true;
    }
    case NIM_DELETE:
        if (row < 0) return false;
        remove(row);
        return true;
    case NIM_SETVERSION:
        if (row < 0) return false;
        m_icons[row].version = n.uVersion;
        return true;
    default:
        return false;                       // NIM_SETFOCUS: Explorer's to answer
    }
}

int Tray::find(HWND hwnd, UINT id, const GUID *guid) const
{
    for (int i = 0; i < m_icons.size(); ++i) {
        const Icon &ic = m_icons[i];
        if (guid ? (ic.hasGuid && IsEqualGUID(ic.guid, *guid)) : (ic.hwnd == hwnd && ic.id == id)) return i;
    }
    return -1;
}

void Tray::remove(int row)
{
    beginRemoveRows({}, row, row);
    m_icons.removeAt(row);
    endRemoveRows();
    countMaybeChanged();
}

void Tray::clear()
{
    if (m_icons.isEmpty()) return;
    beginResetModel();
    m_icons.clear();
    endResetModel();
    countMaybeChanged();
}

void Tray::countMaybeChanged()
{
    int n = 0;
    for (const Icon &ic : m_icons) n += !ic.hidden;
    if (n == m_count) return;
    m_count = n;
    emit countChanged();
}

void Tray::prune()
{
    for (int i = int(m_icons.size()) - 1; i >= 0; --i)
        if (!IsWindow(m_icons[i].hwnd)) remove(i);
}

void Tray::click(const QString &key, const QString &button)
{
    int row = -1;
    for (int i = 0; i < m_icons.size() && row < 0; ++i) if (m_icons[i].key == key) row = i;
    if (row < 0) return;
    const Icon ic = m_icons[row];
    if (!IsWindow(ic.hwnd)) { remove(row); return; }
    if (!ic.callback) return;
    // The click was ours, so the right to come to the front is ours to pass
    // on: an app's menu or window opens in front, and a menu closes again on
    // a click elsewhere.
    DWORD pid = 0;
    GetWindowThreadProcessId(ic.hwnd, &pid);
    AllowSetForegroundWindow(pid);
    POINT p{};
    GetCursorPos(&p);
    const bool v4 = ic.version >= NOTIFYICON_VERSION_4;
    auto send = [&](UINT m) {
        if (v4) PostMessageW(ic.hwnd, ic.callback, MAKEWPARAM(p.x, p.y), MAKELPARAM(m, ic.id));
        else PostMessageW(ic.hwnd, ic.callback, WPARAM(ic.id), LPARAM(m));
    };
    if (button == QLatin1String("right")) {
        send(WM_RBUTTONDOWN);
        send(WM_RBUTTONUP);
        if (v4) send(WM_CONTEXTMENU);
    } else if (button == QLatin1String("double")) {
        send(WM_LBUTTONDBLCLK);
        send(WM_LBUTTONUP);
    } else {
        send(WM_LBUTTONDOWN);
        send(WM_LBUTTONUP);
        if (v4) send(NIN_SELECT);
    }
}

void Tray::stepAside()
{
    const HWND h = s_self ? s_self->m_h.load() : nullptr;
    if (!h) return;
    if (!s_self->m_asideUntil)
        SetWindowPos(h, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE);
    s_self->m_asideUntil = GetTickCount64() + 1000;
}

QImage Tray::image(const QString &key) const
{
    for (const Icon &ic : m_icons) if (ic.key == key) return ic.image;
    return {};
}

int Tray::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_icons.size());
}

QVariant Tray::data(const QModelIndex &index, int role) const
{
    if (!index.isValid() || index.row() >= m_icons.size()) return {};
    const Icon &ic = m_icons[index.row()];
    switch (role) {
    case KeyRole: return ic.key;
    case TipRole: return ic.tip;
    case SerialRole: return ic.serial;
    case ShownRole: return !ic.hidden && !ic.image.isNull();
    }
    return {};
}

QHash<int, QByteArray> Tray::roleNames() const
{
    return { { KeyRole, "key" }, { TipRole, "tip" }, { SerialRole, "serial" }, { ShownRole, "shown" } };
}

QImage TrayIcons::requestImage(const QString &id, QSize *size, const QSize &requested)
{
    QImage img = m_tray->image(id.section('/', 0, 0));
    if (requested.width() > 0) img = AppIcons::fitTo(img, requested.width());
    if (size) *size = img.size();
    return img;
}
