#include "Status.h"
#include "Brightness.h"
#include "Radios.h"
#include "Surface.h"

#include <windows.h>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <netlistmgr.h>
#include <wlanapi.h>
#include <initguid.h>
#include <functiondiscoverykeys_devpkey.h>
#include <algorithm>
#include <cmath>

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

// The power mode slider's overlays, set through powrprof's undocumented
// (but what Settings itself calls) overlay functions.
constexpr GUID kEfficiency  = { 0x961cc777, 0x2547, 0x4f9d, { 0x81, 0x74, 0x7d, 0x86, 0x18, 0x1b, 0x8a, 0x7a } };
constexpr GUID kBalanced    = {};
constexpr GUID kPerformance = { 0xded574b5, 0x45a0, 0x4f42, { 0x87, 0x37, 0x46, 0x34, 0x5c, 0x09, 0xc2, 0x38 } };
using GetOverlay = DWORD(WINAPI *)(GUID *);
using SetOverlay = DWORD(WINAPI *)(GUID);

FARPROC powrprof(const char *name)
{
    static HMODULE m = LoadLibraryW(L"powrprof.dll");
    return m ? GetProcAddress(m, name) : nullptr;
}

QString escapeXml(QString s)
{
    return s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;").replace('\'', "&apos;");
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

} // namespace

// Core Audio calls back on its own threads; everything is handed to the Qt
// thread before Status is touched.
class VolumeEvents : public IAudioEndpointVolumeCallback, public IMMNotificationClient
{
public:
    explicit VolumeEvents(Status *s) : m_status(s) {}

    ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&m_ref); }
    ULONG STDMETHODCALLTYPE Release() override
    {
        ULONG r = InterlockedDecrement(&m_ref);
        if (!r) delete this;
        return r;
    }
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
        int v = int(std::lround(d->fMasterVolume * 100));
        bool m = d->bMuted;
        Status *s = m_status;
        QMetaObject::invokeMethod(s, [s, v, m] {
            if (s->m_volume == v && s->m_muted == m) return;
            s->m_volume = v; s->m_muted = m;
            emit s->changed();
        }, Qt::QueuedConnection);
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE OnDefaultDeviceChanged(EDataFlow flow, ERole role, LPCWSTR) override
    {
        if (flow == eRender && role == eConsole) {
            Status *s = m_status;
            QMetaObject::invokeMethod(s, [s] { s->bindAudio(); s->refreshOutputs(); }, Qt::QueuedConnection);
        }
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE OnDeviceStateChanged(LPCWSTR, DWORD) override { outputs(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceAdded(LPCWSTR) override { outputs(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnDeviceRemoved(LPCWSTR) override { outputs(); return S_OK; }
    HRESULT STDMETHODCALLTYPE OnPropertyValueChanged(LPCWSTR, const PROPERTYKEY) override { return S_OK; }

private:
    void outputs()
    {
        Status *s = m_status;
        QMetaObject::invokeMethod(s, [s] { s->refreshOutputs(); }, Qt::QueuedConnection);
    }

    LONG m_ref = 1;
    Status *m_status;
};

Status::Status(QObject *parent) : QObject(parent)
{
    m_events = new VolumeEvents(this);
    if (SUCCEEDED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&m_enum)))) {
        m_enum->RegisterEndpointNotificationCallback(m_events);
        bindAudio();
        refreshOutputs();
    }
    HANDLE wlan = nullptr;
    DWORD ver = 0;
    if (WlanOpenHandle(2, nullptr, &ver, &wlan) == ERROR_SUCCESS) {
        m_wlan = wlan;
        WlanRegisterNotification(wlan, WLAN_NOTIFICATION_SOURCE_ACM, TRUE,
                                 reinterpret_cast<WLAN_NOTIFICATION_CALLBACK>(&Status::wlanCallback), this, nullptr, nullptr);
    }

    m_radios = std::make_unique<Radios>([this](Radios::State st) {
        QMetaObject::invokeMethod(this, [this, st] {
            if (st.wifi == m_wifiRadio && st.bluetooth == m_bluetooth) return;
            m_wifiRadio = st.wifi; m_bluetooth = st.bluetooth;
            emit changed();
            refreshNetwork();
        }, Qt::QueuedConnection);
    });
    m_bright = std::make_unique<Brightness>([this](int v) {
        QMetaObject::invokeMethod(this, [this, v] {
            if (v == m_brightness) return;
            m_brightness = v;
            emit changed();
        }, Qt::QueuedConnection);
    });

    refreshPower();
    refreshPowerMode();
    refreshTheme();
    refreshNetwork();
    m_netTimer.setInterval(4000);
    connect(&m_netTimer, &QTimer::timeout, this, &Status::refreshNetwork);
    // The battery has its own notification (AppBars); this catches any it misses.
    connect(&m_netTimer, &QTimer::timeout, this, &Status::refreshPower);
    m_netTimer.start();
}

Status::~Status()
{
    // Closing the handle waits out a callback in flight.
    if (m_wlan) WlanCloseHandle(m_wlan, nullptr);
    m_radios.reset();
    m_bright.reset();
    releaseAudio();
    if (m_enum) {
        m_enum->UnregisterEndpointNotificationCallback(m_events);
        m_enum->Release();
    }
    m_events->Release();
}

void Status::refreshPanel()
{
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
        dev->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_ALL, nullptr, reinterpret_cast<void **>(&m_vol));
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
    emit changed();
}

void Status::setVolume(int percent)
{
    if (!m_vol) return;
    percent = std::clamp(percent, 0, 100);
    m_vol->SetMasterVolumeLevelScalar(percent / 100.0f, nullptr);
    if (m_muted && percent > 0) m_vol->SetMute(FALSE, nullptr);
}

void Status::toggleMute()
{
    if (m_vol) m_vol->SetMute(!m_muted, nullptr);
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
    emit changed();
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
    bool present = !(p.BatteryFlag & 128) && p.BatteryFlag != 255;
    int pct = p.BatteryLifePercent <= 100 ? p.BatteryLifePercent : -1;
    int minutes = p.BatteryLifeTime != DWORD(-1) ? int(p.BatteryLifeTime / 60) : -1;
    bool plugged = p.ACLineStatus == 1, charging = (p.BatteryFlag & 8) != 0;
    if (present == m_batteryPresent && pct == m_batteryPercent && minutes == m_batteryMinutes
        && plugged == m_pluggedIn && charging == m_charging)
        return;
    m_batteryPresent = present; m_batteryPercent = pct; m_batteryMinutes = minutes;
    m_pluggedIn = plugged; m_charging = charging;
    emit changed();
    refreshPowerMode();   // each power source keeps its own mode
}

void Status::refreshPowerMode()
{
    QString mode;
    GUID g;
    if (auto get = reinterpret_cast<GetOverlay>(powrprof("PowerGetEffectiveOverlayScheme")); get && !get(&g))
        mode = g == kEfficiency ? "efficiency" : g == kPerformance ? "performance" : g == kBalanced ? "balanced" : "";
    if (mode == m_powerMode) return;
    m_powerMode = mode;
    emit changed();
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
    bool t = Surface::transparencyOn();
    if (accent == m_accent && t == m_transparency) return;
    m_accent = accent;
    m_transparency = t;
    emit changed();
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
                    const auto &s = a->wlanAssociationAttributes.dot11Ssid;
                    ssid = QString::fromUtf8(reinterpret_cast<const char *>(s.ucSSID), int(s.uSSIDLength));
                    signal = int(a->wlanAssociationAttributes.wlanSignalQuality);
                    kind = "wifi";
                    WlanFreeMemory(a);
                }
            }
            WlanFreeMemory(list);
        }
    }
    if (kind == "none") {
        INetworkListManager *nlm = nullptr;
        if (SUCCEEDED(CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&nlm)))) {
            NLM_CONNECTIVITY c = NLM_CONNECTIVITY_DISCONNECTED;
            if (SUCCEEDED(nlm->GetConnectivity(&c))
                && (c & (NLM_CONNECTIVITY_IPV4_INTERNET | NLM_CONNECTIVITY_IPV6_INTERNET)))
                kind = "ethernet";
            nlm->Release();
        }
    }
    if (kind == m_network && ssid == m_ssid && signal == m_wifiSignal) return;
    m_network = kind; m_ssid = ssid; m_wifiSignal = signal;
    emit changed();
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
            QString ssid = QString::fromUtf8(reinterpret_cast<const char *>(n.dot11Ssid.ucSSID), int(n.dot11Ssid.uSSIDLength));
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
    emit changed();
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
            .arg(escapeXml(ssid), QString::fromLatin1(ssid.toUtf8().toHex().toUpper()), auth, cipher, key);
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
    emit changed();
    if (WlanConnect(m_wlan, &itf, &p, nullptr) != ERROR_SUCCESS)
        wlanEvent(wlan_notification_acm_connection_attempt_fail, ssid, false);
}

void Status::disconnectWifi()
{
    GUID itf;
    if (firstInterface(m_wlan, &itf)) WlanDisconnect(m_wlan, &itf, nullptr);
}

void __stdcall Status::wlanCallback(void *data, void *context)
{
    auto *d = static_cast<WLAN_NOTIFICATION_DATA *>(data);
    auto *self = static_cast<Status *>(context);
    if (d->NotificationSource != WLAN_NOTIFICATION_SOURCE_ACM) return;
    int code = int(d->NotificationCode);
    QString ssid;
    bool ok = false;
    if ((code == wlan_notification_acm_connection_complete || code == wlan_notification_acm_connection_attempt_fail)
        && d->dwDataSize >= sizeof(WLAN_CONNECTION_NOTIFICATION_DATA)) {
        auto *c = static_cast<WLAN_CONNECTION_NOTIFICATION_DATA *>(d->pData);
        ssid = QString::fromUtf8(reinterpret_cast<const char *>(c->dot11Ssid.ucSSID), int(c->dot11Ssid.uSSIDLength));
        ok = c->wlanReasonCode == WLAN_REASON_CODE_SUCCESS;
    }
    QMetaObject::invokeMethod(self, [self, code, ssid, ok] { self->wlanEvent(code, ssid, ok); }, Qt::QueuedConnection);
}

void Status::wlanEvent(int code, const QString &ssid, bool ok)
{
    switch (code) {
    case wlan_notification_acm_scan_complete:
    case wlan_notification_acm_scan_fail:
    case wlan_notification_acm_scan_list_refresh:
        refreshNetworks();
        break;
    case wlan_notification_acm_connection_complete:
    case wlan_notification_acm_connection_attempt_fail:
        if (ssid.isEmpty() || ssid != m_connecting) { refreshNetwork(); refreshNetworks(); break; }
        // A new profile that failed (a wrong password, most likely) is not
        // kept, so the next try asks again.
        if (!ok && m_newProfile == ssid) {
            GUID itf;
            if (firstInterface(m_wlan, &itf))
                WlanDeleteProfile(m_wlan, &itf, reinterpret_cast<const wchar_t *>(ssid.utf16()), nullptr);
        }
        m_newProfile.clear();
        m_connecting.clear();
        emit changed();
        emit wifiResult(ssid, ok);
        refreshNetwork();
        refreshNetworks();
        break;
    case wlan_notification_acm_disconnected:
    case wlan_notification_acm_connection_start:
        refreshNetwork();
        refreshNetworks();
        break;
    }
}
