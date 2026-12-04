#include "TaskbarBadges.h"
#include "BadgeText.h"

#include <QStringList>
#include <QVariantMap>
#include <algorithm>
#include <ole2.h>               // before UIAutomation.h, which WIN32_LEAN_AND_MEAN leaves without it
#include <UIAutomation.h>

namespace {

// A COM pointer that releases what it holds (WRL's ComPtr drags in the
// WinRT headers, whose namespace Windows clashes with our class).
template <class T> class ComPtr
{
public:
    ComPtr() = default;
    ~ComPtr() { Reset(); }
    ComPtr(const ComPtr &) = delete;
    ComPtr &operator=(const ComPtr &) = delete;
    template <class U> ComPtr &operator=(const ComPtr<U> &o)
    {
        T *p = o.Get();
        if (p) p->AddRef();
        Reset();
        m_p = p;
        return *this;
    }
    T *Get() const { return m_p; }
    T *operator->() const { return m_p; }
    T **operator&() { Reset(); return &m_p; }
    explicit operator bool() const { return m_p != nullptr; }
    void Reset() { if (m_p) { m_p->Release(); m_p = nullptr; } }

private:
    T *m_p = nullptr;
};

constexpr DWORD kPollMs = 2000;
// How long one call into the taskbar may take before it gives up: a busy
// or restarting Explorer costs a skipped read, never a thread held up.
constexpr DWORD kTimeoutMs = 1500;

bool debugOn() { return qEnvironmentVariableIsSet("TUCK_DEBUG"); }

QString bstrText(IUIAutomationElement *e, HRESULT (STDMETHODCALLTYPE IUIAutomationElement::*get)(BSTR *))
{
    BSTR b = nullptr;
    if (FAILED((e->*get)(&b)) || !b) return {};
    const QString s = QString::fromWCharArray(b, int(SysStringLen(b)));
    SysFreeString(b);
    return s;
}

// Explorer's taskbars: Shell_TrayWnd and one Shell_SecondaryTrayWnd per
// other monitor. Not our own Shell_TrayWnd (Tray.h).
std::vector<HWND> taskbars()
{
    std::vector<HWND> out;
    const DWORD self = GetCurrentProcessId();
    for (const wchar_t *cls : { L"Shell_TrayWnd", L"Shell_SecondaryTrayWnd" }) {
        HWND h = nullptr;
        while ((h = FindWindowExW(nullptr, h, cls, nullptr))) {
            DWORD pid = 0;
            GetWindowThreadProcessId(h, &pid);
            if (pid != self) out.push_back(h);
        }
    }
    return out;
}

// Every button on every taskbar, one per app (an app shown on several
// taskbars has a badge if any of its buttons has). False: the taskbar
// didn't answer (or isn't there), and nothing was read.
bool readButtons(IUIAutomation *uia, IUIAutomationCacheRequest *cache, IUIAutomationCondition *isButton,
                 std::vector<TaskbarBadges::Button> &out)
{
    const std::vector<HWND> bars = taskbars();
    if (bars.empty()) return false;
    for (HWND bar : bars) {
        ComPtr<IUIAutomationElement> root;
        if (FAILED(uia->ElementFromHandle(bar, &root)) || !root) return false;
        ComPtr<IUIAutomationElementArray> found;
        if (FAILED(root->FindAllBuildCache(TreeScope_Descendants, isButton, cache, &found)) || !found) return false;
        int n = 0;
        found->get_Length(&n);
        for (int i = 0; i < n; i++) {
            ComPtr<IUIAutomationElement> e;
            if (FAILED(found->GetElement(i, &e)) || !e) continue;
            TaskbarBadges::Button b;
            b.appId = BadgeText::appId(bstrText(e.Get(), &IUIAutomationElement::get_CachedAutomationId));
            b.name = BadgeText::app(bstrText(e.Get(), &IUIAutomationElement::get_CachedName));
            b.badge = BadgeText::count(bstrText(e.Get(), &IUIAutomationElement::get_CachedHelpText));
            if (b.appId.isEmpty() && b.name.isEmpty()) continue;
            auto same = std::find_if(out.begin(), out.end(), [&](const TaskbarBadges::Button &o) {
                return !b.appId.isEmpty() ? o.appId == b.appId : o.name == b.name;
            });
            if (same == out.end()) out.push_back(b);
            else if (same->badge.isEmpty()) same->badge = b.badge;
        }
    }
    return true;
}

} // namespace

TaskbarBadges::TaskbarBadges(std::function<void(const QVariantList &)> changed)
    : m_changed(std::move(changed))
{
    m_wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    m_thread = std::thread([this] { loop(); });
}

TaskbarBadges::~TaskbarBadges()
{
    m_stop = true;
    SetEvent(m_wake);
    m_thread.join();
    CloseHandle(m_wake);
}

void TaskbarBadges::setOn(bool on)
{
    if (on) m_fresh = true;
    m_on = on;
    SetEvent(m_wake);
}

void TaskbarBadges::loop()
{
    const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    {
        ComPtr<IUIAutomation> uia;
        ComPtr<IUIAutomationCacheRequest> cache;
        ComPtr<IUIAutomationCondition> isButton;
        bool broken = false;        // the last read failed (logged once)
        bool warned = false;        // UI Automation could not be had at all
        std::vector<Button> last;
        while (!m_stop) {
            DWORD wait = INFINITE;
            if (m_on) {
                wait = kPollMs;
                if (!uia) {
                    ComPtr<IUIAutomation2> uia2;
                    if (SUCCEEDED(CoCreateInstance(__uuidof(CUIAutomation8), nullptr, CLSCTX_INPROC_SERVER,
                                                   IID_PPV_ARGS(&uia2)))) {
                        uia2->put_ConnectionTimeout(kTimeoutMs);
                        uia2->put_TransactionTimeout(kTimeoutMs);
                        uia = uia2;
                    } else {
                        CoCreateInstance(__uuidof(CUIAutomation), nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&uia));
                    }
                    if (uia) {
                        VARIANT v;
                        VariantInit(&v);
                        v.vt = VT_BSTR;
                        v.bstrVal = SysAllocString(L"Taskbar.TaskListButtonAutomationPeer");
                        uia->CreatePropertyCondition(UIA_ClassNamePropertyId, v, &isButton);
                        VariantClear(&v);
                        uia->CreateCacheRequest(&cache);
                        if (cache) {
                            cache->AddProperty(UIA_AutomationIdPropertyId);
                            cache->AddProperty(UIA_NamePropertyId);
                            cache->AddProperty(UIA_HelpTextPropertyId);
                        }
                    }
                    if (!uia || !isButton || !cache) {
                        uia.Reset(); cache.Reset(); isButton.Reset();
                        if (!warned) qWarning("[badges] UI Automation is not available; no badges from the taskbar");
                        warned = true;
                    }
                }
                std::vector<Button> now;
                const bool fresh = m_fresh.exchange(false);
                if (uia && readButtons(uia.Get(), cache.Get(), isButton.Get(), now)) {
                    if (broken && debugOn()) qWarning("[badges] the taskbar answers again");
                    broken = false;
                    if (fresh || now != last) {
                        if (debugOn()) {
                            QStringList said;
                            for (const Button &b : now) if (!b.badge.isEmpty()) said << b.appId + QStringLiteral(": ") + b.badge;
                            qWarning("[badges] %d buttons; badges: %s", int(now.size()),
                                     said.isEmpty() ? "none" : qPrintable(said.join(QStringLiteral(", "))));
                        }
                        last = now;
                        QVariantList list;
                        for (const Button &b : now) {
                            QVariantMap m;
                            m.insert(QStringLiteral("appId"), b.appId);
                            m.insert(QStringLiteral("name"), b.name);
                            m.insert(QStringLiteral("badge"), b.badge);
                            list.append(m);
                        }
                        m_changed(list);
                    }
                } else {
                    if (fresh) m_fresh = true;      // still owed once it answers
                    if (uia && !broken && debugOn()) qWarning("[badges] the taskbar did not answer; trying again");
                    broken = bool(uia);
                }
            } else {
                last.clear();
            }
            WaitForSingleObject(m_wake, wait);
        }
    }
    if (SUCCEEDED(com)) CoUninitialize();
}
