#include "Status.h"
#include "Brightness.h"
#include "Radios.h"
#include "Surface.h"

#include <windows.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <netlistmgr.h>
#include <ocidl.h>
#include <wlanapi.h>
#include <initguid.h>
#include <functiondiscoverykeys_devpkey.h>
#include <algorithm>
#include <cmath>
#include <mutex>
#include <utility>

// Windows calls back on its own threads (Core Audio, WLAN, the radios, the
// power mode, the brightness worker). Every callback reaches Status through
// this, on the Qt thread, and none does once Status is going: the sources
// are torn down in ~Status, but one already under way when that happens
// would otherwise land on a deleted object.
class Status::Mailbox
{
public:
    explicit Mailbox(Status *s) : m_status(s) {}

    template<class F> void post(F f)
    {
        std::lock_guard g(m_lock);
        if (Status *s = m_status)
            QMetaObject::invokeMethod(s, [s, f = std::move(f)] { f(s); }, Qt::QueuedConnection);
    }
    void close()
    {
        std::lock_guard g(m_lock);
        m_status = nullptr;
    }

private:
    std::mutex m_lock;
    Status *m_status;
};

namespace {

// Undocumented but long stable (EarTrumpet, SoundSwitch): the interface the
// Sound control panel sets the default device with.
struct DECLSPEC_UUID("f8679f50-850a-41cf-9c72-430f290290c8") IPolicyConfig : public IUnknown
{
    virtual HRESULT STDMETHODCALLTYPE GetMixFormat(PCWSTR, void **) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetDeviceFormat(PCWSTR, INT, void **) = 0;
    virtual HRESULT STDMETHODCALLTYPE ResetDeviceFormat(PCWSTR) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetDeviceFormat(PCWSTR, void *, void *) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetProcessingPeriod(PCWSTR, INT, PINT64, PINT64) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetProcessingPeriod(PCWSTR, PINT64) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetShareMode(PCWSTR, void *) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetShareMode(PCWSTR, void *) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetPropertyValue(PCWSTR, const PROPERTYKEY &, PROPVARIANT *) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetPropertyValue(PCWSTR, const PROPERTYKEY &, PROPVARIANT *) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetDefaultEndpoint(PCWSTR, ERole) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetEndpointVisibility(PCWSTR, INT) = 0;
};
constexpr GUID kPolicyConfigClient = { 0x870af99c, 0x171d, 0x4f9e, { 0xaf, 0x0d, 0xe6, 0x3d, 0xf4, 0x0c, 0x2b, 0xc9 } };

// Tags our own volume and mute changes, so their echo from Core Audio is
// not mistaken for news (it would arrive after the next wheel step and set
// the level back by one).
constexpr GUID kOwnChange = { 0x2f1c7a3e, 0x5b4d, 0x4c61, { 0x9a, 0x2e, 0x74, 0x0b, 0x1d, 0x8e, 0x63, 0xc5 } };

// The power mode slider's overlays, set through powrprof's undocumented
// (but what Settings itself calls) overlay functions.
constexpr GUID kEfficiency  = { 0x961cc777, 0x2547, 0x4f9d, { 0x81, 0x74, 0x7d, 0x86, 0x18, 0x1b, 0x8a, 0x7a } };
constexpr GUID kBalanced    = {};
constexpr GUID kPerformance = { 0xded574b5, 0x45a0, 0x4f42, { 0x87, 0x37, 0x46, 0x34, 0x5c, 0x09, 0xc2, 0x38 } };
using GetOverlay = DWORD(WINAPI *)(GUID *);
using SetOverlay = DWORD(WINAPI *)(GUID);
// Documented, but newer than the SDK level Qt builds against, so looked up
// like the overlay functions.
using PowerModeCallback = void(WINAPI *)(int mode, void *context);
using RegisterPowerMode = HRESULT(WINAPI *)(ULONG version, PowerModeCallback cb, void *context, void **handle);
using UnregisterPowerMode = HRESULT(WINAPI *)(void *handle);
constexpr ULONG kEffectivePowerModeV2 = 2;

FARPROC powrprof(const char *name)
{
    static HMODULE m = LoadLibraryW(L"powrprof.dll");
    return m ? GetProcAddress(m, name) : nullptr;
}

QString escapeXml(QString s)
{
    return s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;").replace('\'', "&apos;");
}

// An SSID is up to 32 bytes, not text; shown as UTF-8, but a profile names
// it by its bytes.
QByteArray ssidBytes(const DOT11_SSID &s)
{
    return QByteArray(reinterpret_cast<const char *>(s.ucSSID), int(std::min<ULONG>(s.uSSIDLength, DOT11_SSID_MAX_LENGTH)));
}

QString ssidText(const DOT11_SSID &s)
{
    return QString::fromUtf8(ssidBytes(s));
}

// The first wireless interface.
bool firstInterface(HANDLE wlan, GUID *out)
{
    WLAN_INTERFACE_INFO_LIST *list = nullptr;
    if (!wlan || WlanEnumInterfaces(wlan, nullptr, &list) != ERROR_SUCCESS) return false;
    bool ok = list->dwNumberOfItems > 0;
    if (ok) *out = list->InterfaceInfo[0].InterfaceGuid;
    WlanFreeMemory(list);
    return ok;
}

// A COM object's reference count, for the two sinks below.
template<class Self> class RefCounted
{
public:
    ULONG STDMETHODCALLTYPE AddRef() { return InterlockedIncrement(&m_ref); }
    ULONG STDMETHODCALLTYPE Release()
    {
        ULONG r = InterlockedDecrement(&m_ref);
        if (!r) delete static_cast<Self *>(this);
        return r;
    }

private:
    LONG m_ref = 1;
};

} // namespace

// Core Audio's callbacks: the default device's volume, and the set of
// playback devices.
class VolumeEvents : public IAudioEndpointVolumeCallback, public IMMNotificationClient, public RefCounted<VolumeEvents>
{
public:
    explicit VolumeEvents(std::shared_ptr<Status::Mailbox> mail) : m_mail(std::move(mail)) {}
    virtual ~VolumeEvents() = default;

    ULONG STDMETHODCALLTYPE AddRef() override { return RefCounted::AddRef(); }
    ULONG STDMETHODCALLTYPE Release() override { return RefCounted::Release(); }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override
    {
        if (iid == __uuidof(IUnknown) || iid == __uuidof(IAudioEndpointVolumeCallback))
            *out = static_cast<IAudioEndpointVolumeCallback *>(this);
        else if (iid == __uuidof(IMMNotificationClient))
            *out = static_cast<IMMNotificationClient *>(this);
        else { *out = nullptr; return E_NOINTERFACE; }
        AddRef();
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE OnNotify(PAUDIO_VOLUME_NOTIFICATION_DATA d) override
    {
        if (d->guidEventContext == kOwnChange) return S_OK;
        int v = int(std::lround(d->fMasterVolume * 100));
        bool m = d->bMuted;
        m_mail->post([v, m](Status *s) {
            if (s->m_volume == v && s->m_muted == m) return;
            s->m_volume = v; s->m_muted = m;
            emit s->volumeChanged();
        });
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR) override
    {
        if (flow == eRender && role == eConsole)
            m_mail->post([](Status *s) { s->bindAudio(); s->m_outputsTimer.start(); });
        return S_OK;
    }
    // A device plugged in or out comes as a burst of these (and for
    // microphones too); the list is read once it settles.
    HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { outputs(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { outputs(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { outputs(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY) override { return S_OK; }

private:
    void outputs() { m_mail->post([](Status *s) { s->m_outputsTimer.start(); }); }

    std::shared_ptr<Status::Mailbox> m_mail;
};

// The Network List Manager's word that internet connectivity came or went
// (a cable, a VPN, a captive portal let through).
class NetworkEvents : public INetworkListManagerEvents, public RefCounted<NetworkEvents>
{
public:
    explicit NetworkEvents(std::shared_ptr<Status::Mailbox> mail) : m_mail(std::move(mail)) {}
    virtual ~NetworkEvents() = default;

    ULONG STDMETHODCALLTYPE AddRef() override { return RefCounted::AddRef(); }
    ULONG STDMETHODCALLTYPE Release() override { return RefCounted::Release(); }
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override
    {
        if (iid == __uuidof(IUnknown) || iid == __uuidof(INetworkListManagerEvents)) {
            *out = static_cast<INetworkListManagerEvents *>(this);
            AddRef();
            return S_OK;
        }
        *out = nullptr;
        return E_NOINTERFACE;
    }
    HRESULT STDMETHODCALLTYPE ConnectivityChanged(NLM_CONNECTIVITY) override
    {
        m_mail->post([](Status *s) { s->networkLater(false); });
        return S_OK;
    }

private:
    std::shared_ptr<Status::Mailbox> m_mail;
};

Status::Status(QObject *parent) : QObject(parent), m_mail(std::make_shared<Mailbox>(this))
{
    m_outputsTimer.setSingleShot(true);
    m_outputsTimer.setInterval(150);
    connect(&m_outputsTimer, &QTimer::timeout, this, &Status::refreshOutputs);
    // WLAN reports a join or a scan as a run of notifications; they are
    // read once the run is over.
    m_netTimer.setSingleShot(true);
    m_netTimer.setInterval(200);
    connect(&m_netTimer, &QTimer::timeout, this, [this] {
        refreshNetwork();
        if (std::exchange(m_netListDirty, false)) refreshNetworks();
    });

    m_events = new VolumeEvents(m_mail);
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&m_enum)))) {
        m_enum->RegisterEndpointNotificationCallback(m_events);
        bindAudio();
        refreshOutputs();
    }

    HANDLE wlan = nullptr;
    DWORD ver = 0;
    if (WlanOpenHandle(2, nullptr, &ver, &wlan) == ERROR_SUCCESS) {
        m_wlan = wlan;
        WlanRegisterNotification(wlan, WLAN_NOTIFICATION_SOURCE_ACM | WLAN_NOTIFICATION_SOURCE_MSM, TRUE,
                                 reinterpret_cast<WLAN_NOTIFICATION_CALLBACK>(&Status::wlanCallback), m_mail.get(),
                                 nullptr, nullptr);
    }
    if (SUCCEEDED(CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&m_nlm)))) {
        IConnectionPointContainer *points = nullptr;
        if (SUCCEEDED(m_nlm->QueryInterface(IID_PPV_ARGS(&points)))) {
            if (SUCCEEDED(points->FindConnectionPoint(__uuidof(INetworkListManagerEvents), &m_nlmPoint))) {
                m_nlmEvents = new NetworkEvents(m_mail);
                if (FAILED(m_nlmPoint->Advise(m_nlmEvents, &m_nlmCookie))) {
                    m_nlmPoint->Release();
                    m_nlmPoint = nullptr;
                }
            }
            points->Release();
        }
    }

    // The effective power mode moves with the slider (ours or Settings'),
    // the power source and battery saver. The context is a reference of its
    // own that is never given back: a callback may still be under way when
    // unregistering returns, and it is a few bytes, once.
    if (auto reg = reinterpret_cast<RegisterPowerMode>(powrprof("PowerRegisterForEffectivePowerModeNotifications"))) {
        auto *keep = new std::shared_ptr<Mailbox>(m_mail);
        PowerModeCallback cb = [](int, void *context) {
            (*static_cast<std::shared_ptr<Mailbox> *>(context))->post([](Status *s) { s->refreshPowerMode(); });
        };
        if (FAILED(reg(kEffectivePowerModeV2, cb, keep, &m_powerModeNotify))) {
            m_powerModeNotify = nullptr;
            delete keep;
        }
    }

    m_radios = std::make_unique<Radios>([mail = m_mail](Radios::State st) {
        mail->post([st](Status *s) {
            if (st.wifi == s->m_wifiRadio && st.bluetooth == s->m_bluetooth) return;
            s->m_wifiRadio = st.wifi; s->m_bluetooth = st.bluetooth;
            emit s->radiosChanged();
            s->networkLater(true);   // off: no networks; on: the first scan's
        });
    });
    m_bright = std::make_unique<Brightness>([mail = m_mail](int v) {
        mail->post([v](Status *s) {
            if (v == s->m_brightness) return;
            s->m_brightness = v;
            emit s->brightnessChanged();
        });
    });

    refreshPower();
    refreshPowerMode();
    refreshTheme();
    refreshNetwork();
    // Signal strength and connectivity all come as events; this only puts
    // right whatever one of them missed.
    m_netPoll.setInterval(30000);
    connect(&m_netPoll, &QTimer::timeout, this, &Status::refreshNetwork);
    m_netPoll.start();
}

Status::~Status()
{
    m_mail->close();
    // Closing the handle waits out a callback in flight.
    if (m_wlan) WlanCloseHandle(m_wlan, nullptr);
    if (m_powerModeNotify)
        if (auto unreg = reinterpret_cast<UnregisterPowerMode>(powrprof("PowerUnregisterFromEffectivePowerModeNotifications")))
            unreg(m_powerModeNotify);
    m_radios.reset();
    m_bright.reset();
    if (m_nlmPoint) {
        m_nlmPoint->Unadvise(m_nlmCookie);
        m_nlmPoint->Release();
    }
    if (m_nlmEvents) m_nlmEvents->Release();
    if (m_nlm) m_nlm->Release();
    releaseAudio();
    if (m_enum) {
        m_enum->UnregisterEndpointNotificationCallback(m_events);
        m_enum->Release();
    }
    m_events->Release();
}

void Status::refreshPanel()
{
    refreshPower();         // the time left moves without a notification
    refreshPowerMode();
    m_bright->refresh();
    refreshNetwork();
    refreshNetworks();
    GUID itf;
    if (m_wifiRadio == 1 && firstInterface(m_wlan, &itf)) WlanScan(m_wlan, &itf, nullptr, nullptr, nullptr);
}

// ── Sound ──────────────────────────────────────────────────────────────

void Status::releaseAudio()
{
    if (!m_vol) return;
    m_vol->UnregisterControlChangeNotify(m_events);
    m_vol->Release();
    m_vol = nullptr;
}

void Status::bindAudio()
{
    releaseAudio();
    IMMDevice *dev = nullptr;
    if (m_enum && SUCCEEDED(m_enum->GetDefaultAudioEndpoint(eRender, eConsole, &dev))) {
        if (FAILED(dev->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, reinterpret_cast<void **>(&m_vol))))
            m_vol = nullptr;
        dev->Release();
    }
    if (m_vol) m_vol->RegisterControlChangeNotify(m_events);
    readVolume();
}

void Status::readVolume()
{
    float v = 0;
    BOOL m = FALSE;
    int vol = -1;
    if (m_vol && SUCCEEDED(m_vol->GetMasterVolumeLevelScalar(&v))) {
        vol = int(std::lround(v * 100));
        m_vol->GetMute(&m);
    }
    if (vol == m_volume && bool(m) == m_muted) return;
    m_volume = vol;
    m_muted = m;
    emit volumeChanged();
}

// Both take effect here at once rather than when Core Audio's echo comes
// back, so wheel steps in quick succession each build on the last.
void Status::setVolume(int percent)
{
    if (!m_vol) return;
    percent = std::clamp(percent, 0, 100);
    if (FAILED(m_vol->SetMasterVolumeLevelScalar(percent / 100.0f, &kOwnChange))) return;
    bool muted = m_muted;
    if (muted && percent > 0 && SUCCEEDED(m_vol->SetMute(FALSE, &kOwnChange))) muted = false;
    if (percent == m_volume && muted == m_muted) return;
    m_volume = percent;
    m_muted = muted;
    emit volumeChanged();
}

void Status::toggleMute()
{
    if (!m_vol || FAILED(m_vol->SetMute(!m_muted, &kOwnChange))) return;
    m_muted = !m_muted;
    emit volumeChanged();
}

void Status::refreshOutputs()
{
    QVariantList out;
    QString current;
    IMMDevice *dev = nullptr;
    if (m_enum && SUCCEEDED(m_enum->GetDefaultAudioEndpoint(eRender, eConsole, &dev))) {
        LPWSTR id = nullptr;
        if (SUCCEEDED(dev->GetId(&id))) { current = QString::fromWCharArray(id); CoTaskMemFree(id); }
        dev->Release();
    }
    IMMDeviceCollection *all = nullptr;
    if (m_enum && SUCCEEDED(m_enum->EnumAudioEndpoints(eRender, DEVICE_STATE_ACTIVE, &all))) {
        UINT n = 0;
        all->GetCount(&n);
        for (UINT i = 0; i < n; ++i) {
            if (FAILED(all->Item(i, &dev))) continue;
            LPWSTR id = nullptr;
            QString sid, name;
            if (SUCCEEDED(dev->GetId(&id))) { sid = QString::fromWCharArray(id); CoTaskMemFree(id); }
            IPropertyStore *props = nullptr;
            if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &props))) {
                PROPVARIANT v;
                PropVariantInit(&v);
                if (SUCCEEDED(props->GetValue(PKEY_Device_FriendlyName, &v)) && v.vt == VT_LPWSTR)
                    name = QString::fromWCharArray(v.pwszVal);
                PropVariantClear(&v);
                props->Release();
            }
            dev->Release();
            out.append(QVariantMap{ { "id", sid }, { "name", name }, { "current", sid == current } });
        }
        all->Release();
    }
    if (out == m_outputs) return;
    m_outputs = out;
    emit outputsChanged();
}

void Status::setOutput(const QString &id)
{
    IPolicyConfig *pc = nullptr;
    if (FAILED(CoCreateInstance(kPolicyConfigClient, nullptr, CLSCTX_ALL, __uuidof(IPolicyConfig),
                                reinterpret_cast<void **>(&pc))))
        return;
    auto wid = reinterpret_cast<const wchar_t *>(id.utf16());
    for (ERole role : { eConsole, eMultimedia, eCommunications }) pc->SetDefaultEndpoint(wid, role);
    pc->Release();
}

// ── Display ────────────────────────────────────────────────────────────

void Status::setBrightness(int percent)
{
    m_bright->set(percent);
}

// ── Power ──────────────────────────────────────────────────────────────

void Status::refreshPower()
{
    SYSTEM_POWER_STATUS p{};
    if (!GetSystemPowerStatus(&p)) return;
    bool present = !(p.BatteryFlag & BATTERY_FLAG_NO_BATTERY) && p.BatteryFlag != BATTERY_FLAG_UNKNOWN;
    int pct = p.BatteryLifePercent <= 100 ? p.BatteryLifePercent : -1;
    int minutes = p.BatteryLifeTime != DWORD(-1) ? int(p.BatteryLifeTime / 60) : -1;
    bool plugged = p.ACLineStatus == AC_LINE_ONLINE, charging = (p.BatteryFlag & BATTERY_FLAG_CHARGING) != 0;
    if (present == m_batteryPresent && pct == m_batteryPercent && minutes == m_batteryMinutes
        && plugged == m_pluggedIn && charging == m_charging)
        return;
    m_batteryPresent = present; m_batteryPercent = pct; m_batteryMinutes = minutes;
    bool source = plugged != m_pluggedIn;
    m_pluggedIn = plugged; m_charging = charging;
    emit powerChanged();
    if (source) refreshPowerMode();   // each power source keeps its own mode
}

void Status::refreshPowerMode()
{
    QString mode;
    GUID g;
    if (auto get = reinterpret_cast<GetOverlay>(powrprof("PowerGetEffectiveOverlayScheme")); get && !get(&g))
        mode = g == kEfficiency ? "efficiency" : g == kPerformance ? "performance" : g == kBalanced ? "balanced" : "";
    if (mode == m_powerMode) return;
    m_powerMode = mode;
    emit powerModeChanged();
}

void Status::setPowerMode(const QString &mode)
{
    auto set = reinterpret_cast<SetOverlay>(powrprof("PowerSetActiveOverlayScheme"));
    if (!set) return;
    set(mode == "efficiency" ? kEfficiency : mode == "performance" ? kPerformance : kBalanced);
    refreshPowerMode();
}

// ── Theme ──────────────────────────────────────────────────────────────

void Status::refreshTheme()
{
    DWORD abgr = 0, size = sizeof(abgr);
    QColor accent = m_accent;
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\DWM", L"AccentColor", RRF_RT_REG_DWORD,
                     nullptr, &abgr, &size) == ERROR_SUCCESS)
        accent = QColor(abgr & 0xff, (abgr >> 8) & 0xff, (abgr >> 16) & 0xff);
    // AccentPalette: eight RGBA entries from lightest to darkest. Entry 1 is
    // Fluent's accent on dark surfaces, entry 4 its accent on light ones.
    QColor onDark(0x60, 0xcd, 0xff), onLight(0x00, 0x5f, 0xb8);
    BYTE pal[32];
    size = sizeof(pal);
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Accent",
                     L"AccentPalette", RRF_RT_REG_BINARY, nullptr, pal, &size) == ERROR_SUCCESS && size == sizeof(pal)) {
        onDark = QColor(pal[4], pal[5], pal[6]);
        onLight = QColor(pal[16], pal[17], pal[18]);
    }
    bool t = Surface::transparencyOn();
    bool ls = Surface::lightOn();
    DWORD apps = 0;
    size = sizeof(apps);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &apps, &size);   // missing: dark
    bool la = apps != 0;
    BOOL anim = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &anim, 0);
    if (accent == m_accent && t == m_transparency && ls == m_lightSystem && la == m_lightApps
        && onDark == m_accentDarkMode && onLight == m_accentLightMode && bool(anim) == m_animations)
        return;
    m_animations = anim;
    m_accent = accent;
    m_transparency = t;
    m_lightSystem = ls;
    m_lightApps = la;
    m_accentDarkMode = onDark;
    m_accentLightMode = onLight;
    emit themeChanged();
}

// ── Radios ─────────────────────────────────────────────────────────────

void Status::setWifiRadio(bool on)
{
    m_radios->set(false, on);
}

void Status::setBluetooth(bool on)
{
    m_radios->set(true, on);
}

// ── Network ────────────────────────────────────────────────────────────
// A connected Wi-Fi interface wins (its name and signal); otherwise any
// internet connection reads as wired.

void Status::networkLater(bool list)
{
    m_netListDirty = m_netListDirty || list;
    if (!m_netTimer.isActive()) m_netTimer.start();
}

void Status::refreshNetwork()
{
    QString kind = "none", ssid;
    int signal = 0;
    if (m_wlan) {
        WLAN_INTERFACE_INFO_LIST *list = nullptr;
        if (WlanEnumInterfaces(m_wlan, nullptr, &list) == ERROR_SUCCESS) {
            for (DWORD i = 0; i < list->dwNumberOfItems && kind == "none"; ++i) {
                const auto &info = list->InterfaceInfo[i];
                if (info.isState != wlan_interface_state_connected) continue;
                DWORD n = 0;
                WLAN_CONNECTION_ATTRIBUTES *a = nullptr;
                if (WlanQueryInterface(m_wlan, &info.InterfaceGuid, wlan_intf_opcode_current_connection, nullptr,
                                       &n, reinterpret_cast<void **>(&a), nullptr) == ERROR_SUCCESS) {
                    ssid = ssidText(a->wlanAssociationAttributes.dot11Ssid);
                    signal = int(a->wlanAssociationAttributes.wlanSignalQuality);
                    kind = "wifi";
                    WlanFreeMemory(a);
                }
            }
            WlanFreeMemory(list);
        }
    }
    NLM_CONNECTIVITY c = NLM_CONNECTIVITY_DISCONNECTED;
    if (kind == "none" && m_nlm && SUCCEEDED(m_nlm->GetConnectivity(&c))
        && (c & (NLM_CONNECTIVITY_IPV4_INTERNET | NLM_CONNECTIVITY_IPV6_INTERNET)))
        kind = "ethernet";
    if (kind == m_network && ssid == m_ssid && signal == m_wifiSignal) return;
    m_network = kind; m_ssid = ssid; m_wifiSignal = signal;
    emit networkChanged();
}

// The networks in range, one row per name: the best signal of its access
// points, and whether we hold a profile for it.
void Status::refreshNetworks()
{
    QVariantList out;
    QHash<QString, Net> nets;
    GUID itf;
    WLAN_AVAILABLE_NETWORK_LIST *list = nullptr;
    if (m_wifiRadio != 0 && firstInterface(m_wlan, &itf)
        && WlanGetAvailableNetworkList(m_wlan, &itf, 0, nullptr, &list) == ERROR_SUCCESS) {
        struct Row { QString ssid; int signal = 0; bool secure = false, known = false, connected = false, joinable = false; };
        QList<Row> rows;
        for (DWORD i = 0; i < list->dwNumberOfItems; ++i) {
            const auto &n = list->Network[i];
            if (!n.dot11Ssid.uSSIDLength || n.dot11BssType != dot11_BSS_type_infrastructure) continue;
            QString ssid = ssidText(n.dot11Ssid);
            auto it = std::find_if(rows.begin(), rows.end(), [&](const Row &r) { return r.ssid == ssid; });
            if (it == rows.end()) { rows.append(Row{ ssid }); it = rows.end() - 1; }
            Net &net = nets[ssid];
            it->signal = std::max(it->signal, int(n.wlanSignalQuality));
            it->secure = it->secure || n.bSecurityEnabled;
            it->connected = it->connected || (n.dwFlags & WLAN_AVAILABLE_NETWORK_CONNECTED);
            if (n.dwFlags & WLAN_AVAILABLE_NETWORK_HAS_PROFILE) {
                it->known = true;
                net.profile = QString::fromWCharArray(n.strProfileName);
            }
            net.raw = ssidBytes(n.dot11Ssid);
            net.secure = n.bSecurityEnabled;
            net.auth = n.dot11DefaultAuthAlgorithm;
            net.cipher = n.dot11DefaultCipherAlgorithm;
            bool personal = !n.bSecurityEnabled || n.dot11DefaultAuthAlgorithm == DOT11_AUTH_ALGO_RSNA_PSK
                         || n.dot11DefaultAuthAlgorithm == DOT11_AUTH_ALGO_WPA3_SAE;
            it->joinable = it->joinable || it->known || personal;
        }
        WlanFreeMemory(list);
        std::sort(rows.begin(), rows.end(), [](const Row &a, const Row &b) {
            return a.connected != b.connected ? a.connected : a.signal > b.signal;
        });
        for (const Row &r : rows.mid(0, 8))
            out.append(QVariantMap{ { "ssid", r.ssid }, { "signal", r.signal }, { "secure", r.secure },
                                    { "known", r.known }, { "connected", r.connected }, { "joinable", r.joinable } });
    }
    m_nets = nets;
    if (out == m_networks) return;
    m_networks = out;
    emit networksChanged();
}

void Status::connectWifi(const QString &ssid, const QString &password)
{
    GUID itf;
    if (!m_nets.contains(ssid) || !firstInterface(m_wlan, &itf)) return;
    Net net = m_nets.value(ssid);
    m_newProfile.clear();
    if (net.profile.isEmpty()) {
        // A new network: a profile like the one Windows writes when you join
        // from Quick Settings (connect automatically, the key in the clear;
        // WLAN encrypts it when it stores the profile).
        QString auth, cipher = net.cipher == DOT11_CIPHER_ALGO_CCMP ? "AES" : "TKIP", key;
        if (!net.secure) { auth = "open"; cipher = "none"; }
        else if (net.auth == DOT11_AUTH_ALGO_RSNA_PSK) auth = "WPA2PSK";
        else if (net.auth == DOT11_AUTH_ALGO_WPA3_SAE) { auth = "WPA3SAE"; cipher = "AES"; }
        else return;
        if (net.secure) {
            if (password.isEmpty()) return;
            key = QString("<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>%1</keyMaterial></sharedKey>")
                      .arg(escapeXml(password));
        }
        QString xml = QString(
            "<?xml version=\"1.0\"?>"
            "<WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\">"
            "<name>%1</name>"
            "<SSIDConfig><SSID><hex>%2</hex></SSID></SSIDConfig>"
            "<connectionType>ESS</connectionType><connectionMode>auto</connectionMode>"
            "<MSM><security><authEncryption><authentication>%3</authentication><encryption>%4</encryption>"
            "<useOneX>false</useOneX></authEncryption>%5</security></MSM>"
            "</WLANProfile>")
            .arg(escapeXml(ssid), QString::fromLatin1(net.raw.toHex().toUpper()), auth, cipher, key);
        DWORD reason = 0;
        if (WlanSetProfile(m_wlan, &itf, 0, reinterpret_cast<const wchar_t *>(xml.utf16()), nullptr, TRUE, nullptr,
                           &reason) != ERROR_SUCCESS) {
            emit wifiResult(ssid, false);
            return;
        }
        net.profile = ssid;
        m_newProfile = ssid;
    }
    WLAN_CONNECTION_PARAMETERS p{};
    p.wlanConnectionMode = wlan_connection_mode_profile;
    p.strProfile = reinterpret_cast<const wchar_t *>(net.profile.utf16());
    p.dot11BssType = dot11_BSS_type_any;
    m_connecting = ssid;
    emit connectingChanged();
    if (WlanConnect(m_wlan, &itf, &p, nullptr) != ERROR_SUCCESS)
        wlanEvent(WLAN_NOTIFICATION_SOURCE_ACM, wlan_notification_acm_connection_attempt_fail, ssid, false);
}

void Status::disconnectWifi()
{
    GUID itf;
    if (firstInterface(m_wlan, &itf)) WlanDisconnect(m_wlan, &itf, nullptr);
}

// WLAN's thread: only what the Qt thread acts on is handed over.
void __stdcall Status::wlanCallback(void *data, void *context)
{
    auto *d = static_cast<WLAN_NOTIFICATION_DATA *>(data);
    int source = int(d->NotificationSource), code = int(d->NotificationCode);
    QString ssid;
    bool ok = false;
    if (source == WLAN_NOTIFICATION_SOURCE_ACM) {
        switch (code) {
        case wlan_notification_acm_connection_complete:
        case wlan_notification_acm_connection_attempt_fail:
            if (d->pData && d->dwDataSize >= sizeof(WLAN_CONNECTION_NOTIFICATION_DATA)) {
                auto *c = static_cast<WLAN_CONNECTION_NOTIFICATION_DATA *>(d->pData);
                ssid = ssidText(c->dot11Ssid);
                ok = c->wlanReasonCode == WLAN_REASON_CODE_SUCCESS;
            }
            break;
        case wlan_notification_acm_scan_complete:
        case wlan_notification_acm_scan_fail:
        case wlan_notification_acm_scan_list_refresh:
        case wlan_notification_acm_connection_start:
        case wlan_notification_acm_disconnected:
        case wlan_notification_acm_interface_arrival:
        case wlan_notification_acm_interface_removal:
            break;
        default:
            return;
        }
    } else if (source == WLAN_NOTIFICATION_SOURCE_MSM) {
        switch (code) {
        case wlan_notification_msm_connected:
        case wlan_notification_msm_disconnected:
        case wlan_notification_msm_roaming_end:
        case wlan_notification_msm_signal_quality_change:
            break;
        default:
            return;
        }
    } else {
        return;
    }
    static_cast<Mailbox *>(context)->post([source, code, ssid, ok](Status *s) { s->wlanEvent(source, code, ssid, ok); });
}

void Status::wlanEvent(int source, int code, const QString &ssid, bool ok)
{
    // From the radio's side (MSM): the connection itself and its signal.
    if (source == WLAN_NOTIFICATION_SOURCE_MSM) { networkLater(false); return; }
    bool attempt = code == wlan_notification_acm_connection_complete
                || code == wlan_notification_acm_connection_attempt_fail;
    if (attempt && !ssid.isEmpty() && ssid == m_connecting) {
        // A new profile that failed (a wrong password, most likely) is not
        // kept, so the next try asks again.
        if (!ok && m_newProfile == ssid) {
            GUID itf;
            if (firstInterface(m_wlan, &itf))
                WlanDeleteProfile(m_wlan, &itf, reinterpret_cast<const wchar_t *>(ssid.utf16()), nullptr);
        }
        m_newProfile.clear();
        m_connecting.clear();
        emit connectingChanged();
        emit wifiResult(ssid, ok);
    }
    // Scans only change the list; connecting and disconnecting both.
    networkLater(true);
}
