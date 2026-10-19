#pragma once

#include <QString>

// The start page's profile card: who is signed in, on what, and how the
// machine is doing.

struct Profile
{
    QString displayName;   // "Oliwer Weber"; the user name when Windows has no display name
    QString userName;      // the logon name ("oliwer.weber")
    QString machine;       // the computer's name
    QString edition;       // "Windows 11 Pro"
    QString version;       // "25H2 (26200.9448)": display version, then build.UBR
    QString picturePath;   // the account picture as an image file; empty: draw initials
};

// Reads the registry and asks the security and shell DLLs. GetUserNameExW
// can take a while on a domain account away from its domain, so call this
// off the UI thread (once at start is enough; the picture can change, so
// again when the card is shown if that matters).
Profile readProfile();

struct Stats
{
    qint64 uptimeMs = 0;
    QString network;            // "Wi-Fi, <SSID>", "Ethernet", "Cellular" or "Offline"
    quint64 memUsed = 0, memTotal = 0;      // bytes, physical memory
    quint64 diskFree = 0, diskTotal = 0;    // bytes, C:
    int battery = -1;           // percent; -1: no battery (desktop)
    bool charging = false;
};

// Cheap enough to call every few seconds on the UI thread (well under a
// millisecond usually). The network is the slow part to ask (about 20 ms),
// so it is kept and asked again only after Windows reports a change or a
// minute has passed; the first call, and one after a change, pay for it.
Stats readStats();
