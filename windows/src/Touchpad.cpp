#include "Touchpad.h"
#include "SwipeRecognizer.h"

#include <QStringList>
#include <winternl.h>   // NTSTATUS, for hidpi.h
#include <hidusage.h>
#include <hidpi.h>
#include <cmath>
#include <map>
#include <vector>

// NEXTRAWINPUTBLOCK needs it; the SDK only declares it for drivers.
typedef unsigned __int64 QWORD;

namespace {

const wchar_t kKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\PrecisionTouchPad";

// Digitizer usages (HID Usage Tables, page 0x0D).
constexpr USAGE kTouchPad = 0x05, kTip = 0x42, kConfidence = 0x47, kContactId = 0x51, kContactCount = 0x54;

struct Axis {
    LONG lmin = 0;
    double mm = 1;   // millimetres per logical unit
};

// One touchpad as its report descriptor lays it out, and the frame being
// put together: a hybrid device spreads one frame over several reports, and
// only the first says how many contacts it holds.
struct Device {
    std::vector<BYTE> pp;
    PHIDP_PREPARSED_DATA p() { return reinterpret_cast<PHIDP_PREPARSED_DATA>(pp.data()); }
    std::map<USHORT, Axis> x, y;      // by link collection
    std::map<USHORT, bool> hasConf;   // finger collections that report confidence
    std::vector<USHORT> fingers;      // link collections with X, Y and a contact id
    USHORT countLc = 0;
    ULONG maxUsages = 0;
    bool ok = false;
    std::vector<SwipeRecognizer::Finger> frame;
    ULONG expected = 0, contacts = 0;
};

// Millimetres per logical unit from the descriptor's physical extent (units
// cm or inch, with an exponent); 0 when it has none.
double unitMm(const HIDP_VALUE_CAPS &c)
{
    LONG lr = c.LogicalMax - c.LogicalMin, pr = c.PhysicalMax - c.PhysicalMin;
    ULONG sys = c.Units & 0xF, len = (c.Units >> 4) & 0xF;
    int e = c.UnitsExp & 0xF;
    if (e >= 8) e -= 16;
    double unit = sys == 1 ? 10.0 : sys == 3 ? 25.4 : 0;
    return lr > 0 && pr > 0 && len == 1 && unit ? pr * std::pow(10.0, e) * unit / lr : 0;
}

bool parse(HANDLE h, Device &d, const std::function<void(const QString &)> &log)
{
    UINT n = 0;
    GetRawInputDeviceInfoW(h, RIDI_PREPARSEDDATA, nullptr, &n);
    if (!n) return false;
    d.pp.resize(n);
    if (GetRawInputDeviceInfoW(h, RIDI_PREPARSEDDATA, d.pp.data(), &n) == UINT(-1)) return false;
    HIDP_CAPS caps;
    if (HidP_GetCaps(d.p(), &caps) != HIDP_STATUS_SUCCESS) return false;

    USHORT vn = caps.NumberInputValueCaps;
    std::vector<HIDP_VALUE_CAPS> vc(vn);
    HidP_GetValueCaps(HidP_Input, vc.data(), &vn, d.p());
    std::map<USHORT, bool> hasId;
    bool hasCount = false, physical = true;
    for (USHORT i = 0; i < vn; i++) {
        const HIDP_VALUE_CAPS &c = vc[i];
        USAGE u = c.IsRange ? c.Range.UsageMin : c.NotRange.Usage;
        if (c.UsagePage == HID_USAGE_PAGE_GENERIC && (u == HID_USAGE_GENERIC_X || u == HID_USAGE_GENERIC_Y)) {
            double mm = unitMm(c);
            if (!mm) physical = false;
            (u == HID_USAGE_GENERIC_X ? d.x : d.y)[c.LinkCollection] = { c.LogicalMin, mm ? mm : 1 };
        } else if (c.UsagePage == HID_USAGE_PAGE_DIGITIZER && u == kContactId) {
            hasId[c.LinkCollection] = true;
        } else if (c.UsagePage == HID_USAGE_PAGE_DIGITIZER && u == kContactCount) {
            hasCount = true;
            d.countLc = c.LinkCollection;
        }
    }
    USHORT bn = caps.NumberInputButtonCaps;
    std::vector<HIDP_BUTTON_CAPS> bc(bn);
    HidP_GetButtonCaps(HidP_Input, bc.data(), &bn, d.p());
    for (USHORT i = 0; i < bn; i++) {
        const HIDP_BUTTON_CAPS &c = bc[i];
        USAGE lo = c.IsRange ? c.Range.UsageMin : c.NotRange.Usage;
        USAGE hi = c.IsRange ? c.Range.UsageMax : c.NotRange.Usage;
        if (c.UsagePage == HID_USAGE_PAGE_DIGITIZER && lo <= kConfidence && kConfidence <= hi)
            d.hasConf[c.LinkCollection] = true;
    }
    for (auto &kv : d.x)
        if (d.y.count(kv.first) && hasId.count(kv.first)) d.fingers.push_back(kv.first);
    d.maxUsages = HidP_MaxUsageListLength(HidP_Input, HID_USAGE_PAGE_DIGITIZER, d.p());
    if (d.fingers.empty() || !hasCount) return false;
    if (!physical && log) log(QStringLiteral("touchpad: no physical size in its descriptor, swipe angles are in raw units"));
    return true;
}

// One input report: its contacts go into the frame, and a full frame goes to
// the recognizer as the fingers down (tip on, and not a palm).
std::optional<SwipeRecognizer::Swipe> report(Device &d, SwipeRecognizer &rec, PCHAR r, ULONG len)
{
    ULONG count = 0;
    HidP_GetUsageValue(HidP_Input, HID_USAGE_PAGE_DIGITIZER, d.countLc, kContactCount, &count, d.p(), r, len);
    if (count > 0) {
        d.expected = count;
        d.contacts = 0;
        d.frame.clear();
    }
    if (!d.expected) return std::nullopt;
    std::vector<USAGE> us(d.maxUsages ? d.maxUsages : 1);
    for (USHORT lc : d.fingers) {
        if (d.contacts >= d.expected) break;
        ULONG id = 0, x = 0, y = 0;
        if (HidP_GetUsageValue(HidP_Input, HID_USAGE_PAGE_DIGITIZER, lc, kContactId, &id, d.p(), r, len)
            != HIDP_STATUS_SUCCESS)
            continue;
        HidP_GetUsageValue(HidP_Input, HID_USAGE_PAGE_GENERIC, lc, HID_USAGE_GENERIC_X, &x, d.p(), r, len);
        HidP_GetUsageValue(HidP_Input, HID_USAGE_PAGE_GENERIC, lc, HID_USAGE_GENERIC_Y, &y, d.p(), r, len);
        bool tip = false, conf = !d.hasConf.count(lc);
        ULONG n = ULONG(us.size());
        if (HidP_GetUsages(HidP_Input, HID_USAGE_PAGE_DIGITIZER, lc, us.data(), &n, d.p(), r, len) == HIDP_STATUS_SUCCESS)
            for (ULONG i = 0; i < n; i++) {
                if (us[i] == kTip) tip = true;
                if (us[i] == kConfidence) conf = true;
            }
        d.contacts++;
        if (!tip || !conf) continue;
        const Axis &ax = d.x[lc], &ay = d.y[lc];
        d.frame.push_back({ unsigned(id), (LONG(x) - ax.lmin) * ax.mm, (LONG(y) - ay.lmin) * ay.mm });
    }
    if (d.contacts < d.expected) return std::nullopt;
    d.expected = 0;
    return rec.feed(d.frame, (long long)GetTickCount64());
}

struct Thread {
    Touchpad::Events *ev;
    std::map<HANDLE, Device> devices;
    SwipeRecognizer rec;
    bool seen = false;
    std::vector<BYTE> buf;

    bool bulk = false;            // TUCK_TOUCHPAD=buffer
    std::vector<BYTE> bulkBuf;

    void input(HRAWINPUT h)
    {
        UINT size = 0;
        GetRawInputData(h, RID_INPUT, nullptr, &size, sizeof(RAWINPUTHEADER));
        buf.resize(size);
        if (!size || GetRawInputData(h, RID_INPUT, buf.data(), &size, sizeof(RAWINPUTHEADER)) == UINT(-1)) return;
        one(reinterpret_cast<RAWINPUT *>(buf.data()));
        if (bulk) drain();
    }

    // Everything else waiting in the queue, in one go.
    void drain()
    {
        if (bulkBuf.empty()) bulkBuf.resize(64 * 1024);
        for (;;) {
            UINT size = UINT(bulkBuf.size());
            UINT n = GetRawInputBuffer(reinterpret_cast<RAWINPUT *>(bulkBuf.data()), &size, sizeof(RAWINPUTHEADER));
            if (n == 0 || n == UINT(-1)) return;
            auto *ri = reinterpret_cast<RAWINPUT *>(bulkBuf.data());
            for (UINT i = 0; i < n; i++) {
                one(ri);
                ri = NEXTRAWINPUTBLOCK(ri);
            }
        }
    }

    void one(RAWINPUT *ri)
    {
        if (ri->header.dwType != RIM_TYPEHID) return;
        auto it = devices.find(ri->header.hDevice);
        if (it == devices.end()) {
            it = devices.emplace(ri->header.hDevice, Device{}).first;
            it->second.ok = parse(ri->header.hDevice, it->second, ev->log);
        }
        Device &d = it->second;
        if (!d.ok) return;
        if (!seen) {
            seen = true;
            if (ev->seen) ev->seen();
        }
        const RAWHID &hid = ri->data.hid;
        for (DWORD i = 0; i < hid.dwCount; i++) {
            auto s = report(d, rec, reinterpret_cast<PCHAR>(const_cast<BYTE *>(hid.bRawData)) + i * hid.dwSizeHid,
                            hid.dwSizeHid);
            // Windows acted on this one too: say nothing.
            if (s && Touchpad::threeFingerFree() && ev->swipe) ev->swipe(s->left, s->dx, s->dy);
        }
    }
};

LRESULT CALLBACK wndProc(HWND h, UINT msg, WPARAM w, LPARAM l)
{
    if (msg == WM_INPUT)
        if (auto *t = reinterpret_cast<Thread *>(GetWindowLongPtrW(h, GWLP_USERDATA))) t->input(HRAWINPUT(l));
    return DefWindowProcW(h, msg, w, l);
}

} // namespace

Touchpad::~Touchpad() { stop(); }

void Touchpad::start(Events ev)
{
    m_ev = std::move(ev);
    std::atomic<bool> ready{ false };
    m_thread = std::thread([this, &ready] {
        MSG msg;
        PeekMessageW(&msg, nullptr, WM_USER, WM_USER, PM_NOREMOVE);   // create the queue
        m_tid = GetCurrentThreadId();
        ready = true;
        run();
    });
    while (!ready) std::this_thread::yield();
}

void Touchpad::stop()
{
    if (!m_thread.joinable()) return;
    PostThreadMessageW(m_tid, WM_QUIT, 0, 0);
    m_thread.join();
}

// TUCK_TOUCHPAD (a comma list, read at start; for the pointer jumps that
// come with touchpad clicks while Windows' hover activation is on): how the
// listener registers. Unset is the plain way: RIDEV_INPUTSINK on a
// message-only window.
//   window  a real top-level window, never shown, in place of message-only
//   ex      RIDEV_EXINPUTSINK: only what the app in front doesn't take itself
//   nosink  no sink at all: reports only while tuck has the keyboard (so
//           practically no swipes; tells whether listening in the
//           background is what matters)
//   buffer  the reports waiting are read in bulk (GetRawInputBuffer)
//   high    the listener's thread at high priority
void Touchpad::run()
{
    const QStringList mode = qEnvironmentVariable("TUCK_TOUCHPAD").split(QLatin1Char(','), Qt::SkipEmptyParts);
    const bool asWindow = mode.contains(QLatin1String("window"));
    DWORD flags = mode.contains(QLatin1String("nosink")) ? 0
                : mode.contains(QLatin1String("ex"))     ? RIDEV_EXINPUTSINK
                                                         : RIDEV_INPUTSINK;
    if (mode.contains(QLatin1String("high"))) SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    if (!mode.isEmpty() && m_ev.log) m_ev.log(QStringLiteral("touchpad: TUCK_TOUCHPAD=%1").arg(mode.join(QLatin1Char(','))));

    WNDCLASSW wc{};
    wc.lpfnWndProc = wndProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"TuckWinTouchpad";
    RegisterClassW(&wc);
    HWND hwnd = asWindow
        ? CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, wc.lpszClassName, L"", WS_POPUP, 0, 0, 0, 0,
                          nullptr, nullptr, wc.hInstance, nullptr)
        : CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, wc.hInstance, nullptr);
    Thread t{ &m_ev };
    t.bulk = mode.contains(QLatin1String("buffer"));
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, LONG_PTR(&t));
    RAWINPUTDEVICE rid{ HID_USAGE_PAGE_DIGITIZER, kTouchPad, flags, hwnd };
    if (!RegisterRawInputDevices(&rid, 1, sizeof rid) && m_ev.log)
        m_ev.log(QStringLiteral("touchpad: RegisterRawInputDevices failed: %1").arg(GetLastError()));

    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) DispatchMessageW(&msg);

    rid.dwFlags = RIDEV_REMOVE;
    rid.hwndTarget = nullptr;
    RegisterRawInputDevices(&rid, 1, sizeof rid);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
    DestroyWindow(hwnd);
}

bool Touchpad::threeFingerFree()
{
    DWORD v = 1, size = sizeof v;
    if (RegGetValueW(HKEY_CURRENT_USER, kKey, L"ThreeFingerSlideEnabled", RRF_RT_REG_DWORD, nullptr, &v, &size)
        != ERROR_SUCCESS)
        return false;
    return v == 0;
}

bool Touchpad::present()
{
    HKEY k;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kKey, 0, KEY_READ, &k) != ERROR_SUCCESS) return false;
    RegCloseKey(k);
    return true;
}
