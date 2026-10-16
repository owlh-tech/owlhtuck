#pragma once

#include "core/Hotkey.h"

#include <QObject>
#include <windows.h>

// One global hotkey (RegisterHotKey), received by a message-only window of
// its own so it works the same standalone and inside a host's process.
class HotkeyWin : public QObject
{
    Q_OBJECT

public:
    explicit HotkeyWin(QObject *parent = nullptr);
    ~HotkeyWin() override;

    // Replaces the current hotkey. False if Windows refused it (another app
    // owns it); then there is none until the next successful set.
    bool set(const HotkeySpec &spec);
    void clear();

signals:
    void pressed();

private:
    static LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp);

    HWND m_h = nullptr;
    bool m_registered = false;
};
