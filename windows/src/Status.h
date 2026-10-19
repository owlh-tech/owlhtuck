#pragma once

#include <QByteArray>
#include <QColor>
#include <QHash>
#include <QObject>
#include <QTimer>
#include <QVariant>
#include <memory>

struct IMMDeviceEnumerator;
struct IAudioEndpointVolume;
struct INetworkListManager;
struct IConnectionPoint;
class VolumeEvents;
class NetworkEvents;
class Radios;
class Brightness;

// What the rail shows on the right and what its status panel controls:
// power, sound, network, the radios and brightness, plus the system look it
// follows (accent, transparency effects, light or dark). Read from Win32 and
// kept current by events, not polling: power and theme from broadcasts
// (AppBars' host window), the power mode from its own notification, volume
// and output devices from Core Audio, the radios from theirs, Wi-Fi from
// WLAN's notifications and wired connectivity from the Network List Manager.
// A slow poll of the network covers anything those miss. Brightness is read
// again whenever the panel opens (`refreshPanel`).
//
// Each group of properties has its own signal, so a turn of the volume
// wheel re-evaluates the bindings on the volume and nothing else.
class Status : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool batteryPresent MEMBER m_batteryPresent NOTIFY powerChanged)
    Q_PROPERTY(int batteryPercent MEMBER m_batteryPercent NOTIFY powerChanged)
    Q_PROPERTY(int batteryMinutes MEMBER m_batteryMinutes NOTIFY powerChanged)   // left on battery, -1: unknown
    Q_PROPERTY(bool charging MEMBER m_charging NOTIFY powerChanged)
    Q_PROPERTY(bool pluggedIn MEMBER m_pluggedIn NOTIFY powerChanged)
    Q_PROPERTY(QString powerMode MEMBER m_powerMode NOTIFY powerModeChanged)    // efficiency | balanced | performance | ""
    Q_PROPERTY(int volume MEMBER m_volume NOTIFY volumeChanged)          // 0..100, -1: no output device
    Q_PROPERTY(bool muted MEMBER m_muted NOTIFY volumeChanged)
    // [{ id, name, current }], the active playback devices.
    Q_PROPERTY(QVariantList outputs MEMBER m_outputs NOTIFY outputsChanged)
    Q_PROPERTY(int brightness MEMBER m_brightness NOTIFY brightnessChanged)  // 0..100, -1: no built-in panel
    Q_PROPERTY(QString network MEMBER m_network NOTIFY networkChanged)    // wifi | ethernet | none
    Q_PROPERTY(int wifiSignal MEMBER m_wifiSignal NOTIFY networkChanged)  // 0..100
    Q_PROPERTY(QString ssid MEMBER m_ssid NOTIFY networkChanged)
    Q_PROPERTY(int wifiRadio MEMBER m_wifiRadio NOTIFY radiosChanged)    // -1: none, 0: off, 1: on
    Q_PROPERTY(int bluetooth MEMBER m_bluetooth NOTIFY radiosChanged)    // -1: none, 0: off, 1: on
    // [{ ssid, signal, secure, known, connected, joinable }], best first.
    // `joinable`: open or a personal (password) network we can set up here.
    Q_PROPERTY(QVariantList networks MEMBER m_networks NOTIFY networksChanged)
    Q_PROPERTY(QString connecting MEMBER m_connecting NOTIFY connectingChanged)  // the SSID being joined
    Q_PROPERTY(QColor accent MEMBER m_accent NOTIFY themeChanged)
    Q_PROPERTY(bool transparency MEMBER m_transparency NOTIFY themeChanged)
    // Windows mode (taskbar, Start, shell flyouts) and App mode (apps such as
    // Settings): the rail and its panels follow the first, the settings
    // window the second.
    Q_PROPERTY(bool lightSystem MEMBER m_lightSystem NOTIFY themeChanged)
    Q_PROPERTY(bool lightApps MEMBER m_lightApps NOTIFY themeChanged)
    // The accent shades Fluent uses on each: a light one on dark surfaces,
    // a dark one on light surfaces.
    Q_PROPERTY(QColor accentDarkMode MEMBER m_accentDarkMode NOTIFY themeChanged)
    Q_PROPERTY(QColor accentLightMode MEMBER m_accentLightMode NOTIFY themeChanged)
    // Windows' "Animation effects": the settings window animates only with
    // them on.
    Q_PROPERTY(bool animations MEMBER m_animations NOTIFY themeChanged)

public:
    explicit Status(QObject *parent = nullptr);
    ~Status() override;

    Q_INVOKABLE void setVolume(int percent);
    Q_INVOKABLE void toggleMute();
    Q_INVOKABLE void setOutput(const QString &id);
    Q_INVOKABLE void setBrightness(int percent);
    Q_INVOKABLE void setPowerMode(const QString &mode);
    Q_INVOKABLE void setWifiRadio(bool on);
    Q_INVOKABLE void setBluetooth(bool on);
    // Joins a network: a known one by its profile, a new one with
    // `password` (ignored for open networks). The outcome comes as
    // wifiResult.
    Q_INVOKABLE void connectWifi(const QString &ssid, const QString &password = QString());
    Q_INVOKABLE void disconnectWifi();
    // The panel opened: brightness, power, and a fresh Wi-Fi scan.
    Q_INVOKABLE void refreshPanel();

    void refreshPower();
    void refreshTheme();

    class Mailbox;

signals:
    void powerChanged();
    void powerModeChanged();
    void volumeChanged();
    void outputsChanged();
    void brightnessChanged();
    void networkChanged();
    void radiosChanged();
    void networksChanged();
    void connectingChanged();
    void themeChanged();
    void wifiResult(const QString &ssid, bool ok);

private:
    friend class VolumeEvents;
    friend class NetworkEvents;
    struct Net { QString profile; QByteArray raw; int auth = 0, cipher = 0; bool secure = false; };

    void bindAudio();
    void releaseAudio();
    void readVolume();
    void refreshOutputs();
    void refreshNetwork();
    void refreshNetworks();
    void refreshPowerMode();
    void networkLater(bool list);
    void wlanEvent(int source, int code, const QString &ssid, bool ok);
    static void __stdcall wlanCallback(void *data, void *context);

    std::shared_ptr<Mailbox> m_mail;

    bool m_batteryPresent = false, m_charging = false, m_pluggedIn = true, m_muted = false, m_transparency = false;
    int m_batteryPercent = -1, m_batteryMinutes = -1, m_volume = -1, m_wifiSignal = 0, m_brightness = -1;
    int m_wifiRadio = -1, m_bluetooth = -1;
    QString m_network = "none", m_ssid, m_powerMode, m_connecting, m_newProfile;
    QVariantList m_outputs, m_networks;
    QHash<QString, Net> m_nets;
    QColor m_accent = QColor(0x4c, 0xc2, 0xff);
    QColor m_accentDarkMode = QColor(0x60, 0xcd, 0xff), m_accentLightMode = QColor(0x00, 0x5f, 0xb8);
    bool m_lightSystem = false, m_lightApps = false, m_animations = true;

    IMMDeviceEnumerator *m_enum = nullptr;
    IAudioEndpointVolume *m_vol = nullptr;
    VolumeEvents *m_events = nullptr;
    INetworkListManager *m_nlm = nullptr;
    IConnectionPoint *m_nlmPoint = nullptr;
    NetworkEvents *m_nlmEvents = nullptr;
    unsigned long m_nlmCookie = 0;
    void *m_wlan = nullptr;
    void *m_powerModeNotify = nullptr;
    QTimer m_outputsTimer, m_netTimer, m_netPoll;
    bool m_netListDirty = false;
    std::unique_ptr<Radios> m_radios;
    std::unique_ptr<Brightness> m_bright;
};
