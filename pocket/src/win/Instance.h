#pragma once

#include <QObject>
#include <QString>
#include <windows.h>

// Pocket as other processes see it: a hidden window that takes commands
// (toggle, show, hide, quit, search <text>) by WM_COPYDATA.
//   PocketApp      the standalone pocket.exe
//   PocketHosted   a Pocket living in a host's process (wintuck)
// A second pocket.exe forwards its command to whichever runs, and a host
// checks for the standalone before starting its own, so two Pockets never
// run at once.
namespace Instance {

constexpr const wchar_t *kAppClass = L"PocketApp";
constexpr const wchar_t *kHostedClass = L"PocketHosted";
constexpr unsigned long kCommandData = 0x706f636b;   // "pock", COPYDATASTRUCT.dwData

bool standaloneRunning();
bool hostedRunning();

// Hands a command to the running Pocket of that class; false if none runs.
// The caller should hold the user's input (a click, a key): the right to
// take the focus is passed on with it.
bool send(const QString &command, const wchar_t *cls = kAppClass);

// The receiving end: a hidden window of the given class. Commands arrive as
// received(), queued, after the sender has had its answer.
class CommandWindow : public QObject
{
    Q_OBJECT

public:
    explicit CommandWindow(const wchar_t *cls, QObject *parent = nullptr);
    ~CommandWindow() override;

signals:
    void received(const QString &command);

private:
    static LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    HWND m_h = nullptr;
};

} // namespace Instance
