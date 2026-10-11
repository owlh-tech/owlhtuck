#include "Brightness.h"

#include <windows.h>
#include <wbemidl.h>
#include <algorithm>

namespace {

struct Bstr
{
    BSTR s;
    explicit Bstr(const wchar_t *v) : s(SysAllocString(v)) {}
    ~Bstr() { SysFreeString(s); }
    operator BSTR() const { return s; }
};

template<class T> void release(T *&p) { if (p) { p->Release(); p = nullptr; } }

// The first active instance of a WMI class, or null.
IWbemClassObject *first(IWbemServices *svc, const wchar_t *query)
{
    IEnumWbemClassObject *e = nullptr;
    if (FAILED(svc->ExecQuery(Bstr(L"WQL"), Bstr(query), WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY,
                              nullptr, &e)))
        return nullptr;
    IWbemClassObject *o = nullptr;
    ULONG n = 0;
    e->Next(2000, 1, &o, &n);
    e->Release();
    return n ? o : nullptr;
}

int read(IWbemServices *svc)
{
    IWbemClassObject *o = first(svc, L"SELECT CurrentBrightness FROM WmiMonitorBrightness WHERE Active=TRUE");
    if (!o) return -1;
    VARIANT v;
    VariantInit(&v);
    int out = -1;
    if (SUCCEEDED(o->Get(L"CurrentBrightness", 0, &v, nullptr, nullptr)) && v.vt == VT_UI1) out = v.bVal;
    VariantClear(&v);
    o->Release();
    return out;
}

void write(IWbemServices *svc, int percent)
{
    IWbemClassObject *inst = first(svc, L"SELECT * FROM WmiMonitorBrightnessMethods WHERE Active=TRUE");
    if (!inst) return;
    IWbemClassObject *cls = nullptr, *sig = nullptr, *args = nullptr;
    VARIANT path;
    VariantInit(&path);
    if (SUCCEEDED(inst->Get(L"__PATH", 0, &path, nullptr, nullptr))
        && SUCCEEDED(svc->GetObject(Bstr(L"WmiMonitorBrightnessMethods"), 0, nullptr, &cls, nullptr))
        && SUCCEEDED(cls->GetMethod(L"WmiSetBrightness", 0, &sig, nullptr))
        && SUCCEEDED(sig->SpawnInstance(0, &args))) {
        VARIANT v;
        v.vt = VT_I4; v.lVal = 0;                       // Timeout (uint32 travels as VT_I4)
        args->Put(L"Timeout", 0, &v, 0);
        v.vt = VT_UI1; v.bVal = BYTE(percent);
        args->Put(L"Brightness", 0, &v, 0);
        svc->ExecMethod(path.bstrVal, Bstr(L"WmiSetBrightness"), 0, nullptr, args, nullptr, nullptr);
    }
    VariantClear(&path);
    release(args); release(sig); release(cls);
    inst->Release();
}

} // namespace

Brightness::Brightness(std::function<void(int)> onRead) : m_onRead(std::move(onRead))
{
    m_thread = std::thread([this] { run(); });
}

Brightness::~Brightness()
{
    { std::lock_guard g(m_lock); m_stop = true; }
    m_wake.notify_one();
    m_thread.join();
}

void Brightness::refresh()
{
    { std::lock_guard g(m_lock); m_refresh = true; }
    m_wake.notify_one();
}

void Brightness::set(int percent)
{
    { std::lock_guard g(m_lock); m_pending = std::max(0, std::min(100, percent)); }
    m_wake.notify_one();
}

void Brightness::run()
{
    CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    IWbemLocator *loc = nullptr;
    IWbemServices *svc = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_WbemLocator, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&loc)))
        && SUCCEEDED(loc->ConnectServer(Bstr(L"ROOT\\WMI"), nullptr, nullptr, nullptr, 0, nullptr, nullptr, &svc)))
        CoSetProxyBlanket(svc, RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE, nullptr, RPC_C_AUTHN_LEVEL_CALL,
                          RPC_C_IMP_LEVEL_IMPERSONATE, nullptr, EOAC_NONE);
    bool none = !svc;
    for (;;) {
        int target;
        {
            std::unique_lock g(m_lock);
            m_wake.wait(g, [this] { return m_stop || m_refresh || m_pending >= 0; });
            if (m_stop) break;
            target = m_pending;
            m_pending = -1; m_refresh = false;
        }
        if (none) { m_onRead(-1); continue; }
        if (target >= 0) write(svc, target);
        // After a set, the panel's own value (it may round to its steps).
        m_onRead(read(svc));
    }
    release(svc);
    release(loc);
    CoUninitialize();
}
