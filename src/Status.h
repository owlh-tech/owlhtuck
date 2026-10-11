#pragma once

#include <QColor>
#include <QHash>
#include <QObject>
#include <QTimer>
#include <QVariant>
#include <memory>

struct IMMDeviceEnumerator;
struct IAudioEndpointVolume;
class VolumeEvents;
class Radios;
class Brightness;

// What the rail shows on the right and what its status panel controls:
// power, sound, network, the radios and brightness, plus the two system
// colours it follows (accent, transparency effects). Read from Win32 and
// kept current: power and theme from broadcasts (AppBars' host window),
// volume and output devices from Core Audio's callbacks, the radios from
// their own events, Wi-Fi from WLAN's notifications plus a light poll (one
// query every few seconds). Brightness and the power mode are read again
// whenever the panel opens (`refreshPanel`).
class Status : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool batteryPresent MEMBER m_batteryPresent NOTIFY changed)
    Q_PROPERTY(int batteryPercent MEMBER m_batteryPercent NOTIFY changed)
    Q_PROPERTY(int batteryMinutes MEMBER m_batteryMinutes NOTIFY changed)   // left on battery, -1: unknown
    Q_PROPERTY(bool charging MEMBER m_charging NOTIFY changed)
    Q_PROPERTY(bool pluggedIn MEMBER m_pluggedIn NOTIFY changed)
    Q_PROPERTY(QString powerMode MEMBER m_powerMode NOTIFY changed)        // efficiency | balanced | performance | ""
    Q_PROPERTY(int volume MEMBER m_volume NOTIFY changed)          // 0..100, -1: no output device
    Q_PROPERTY(bool muted MEMBER m_muted NOTIFY changed)
    // [{ id, name, current }], the active playback devices.
    Q_PROPERTY(QVariantList outputs MEMBER m_outputs NOTIFY changed)
    Q_PROPERTY(int brightness MEMBER m_brightness NOTIFY changed)  // 0..100, -1: no built-in panel
    Q_PROPERTY(QString network MEMBER m_network NOTIFY changed)    // wifi | ethernet | none
    Q_PROPERTY(int wifiSignal MEMBER m_wifiSignal NOTIFY changed)  // 0..100
    Q_PROPERTY(QString ssid MEMBER m_ssid NOTIFY changed)
    Q_PROPERTY(int wifiRadio MEMBER m_wifiRadio NOTIFY changed)    // -1: none, 0: off, 1: on
    Q_PROPERTY(int bluetooth MEMBER m_bluetooth NOTIFY changed)    // -1: none, 0: off, 1: on
    // [{ ssid, signal, secure, known, connected, joinable }], best first.
    // `joinable`: open or a personal (password) network we can set up here.
    Q_PROPERTY(QVariantList networks MEMBER m_networks NOTIFY changed)
    Q_PROPERTY(QString connecting MEMBER m_connecting NOTIFY changed)  // the SSID being joined
    Q_PROPERTY(QColor accent MEMBER m_accent NOTIFY changed)
    Q_PROPERTY(bool transparency MEMBER m_transparency NOTIFY changed)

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
    // The panel opened: brightness, power mode, and a fresh Wi-Fi scan.
    Q_INVOKABLE void refreshPanel();

    void refreshPower();
    void refreshTheme();

signals:
    void changed();
    void wifiResult(const QString &ssid, bool ok);

private:
    friend class VolumeEvents;
    struct Net { QString profile; int auth = 0, cipher = 0; bool secure = false; };

    void bindAudio();
    void releaseAudio();
    void readVolume();
    void refreshOutputs();
    void refreshNetwork();
    void refreshNetworks();
    void refreshPowerMode();
    void wlanEvent(int code, const QString &ssid, bool ok);
    static void __stdcall wlanCallback(void *data, void *context);

    bool m_batteryPresent = false, m_charging = false, m_pluggedIn = true, m_muted = false, m_transparency = false;
    int m_batteryPercent = -1, m_batteryMinutes = -1, m_volume = -1, m_wifiSignal = 0, m_brightness = -1;
    int m_wifiRadio = -1, m_bluetooth = -1;
    QString m_network = "none", m_ssid, m_powerMode, m_connecting, m_newProfile;
    QVariantList m_outputs, m_networks;
    QHash<QString, Net> m_nets;
    QColor m_accent = QColor(0x4c, 0xc2, 0xff);

    IMMDeviceEnumerator *m_enum = nullptr;
    IAudioEndpointVolume *m_vol = nullptr;
    VolumeEvents *m_events = nullptr;
    void *m_wlan = nullptr;
    QTimer m_netTimer;
    std::unique_ptr<Radios> m_radios;
    std::unique_ptr<Brightness> m_bright;
};
