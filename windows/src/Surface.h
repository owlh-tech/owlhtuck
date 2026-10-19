#pragma once

#include <QAbstractNativeEventFilter>
#include <QList>
#include <QObject>
#include <windows.h>

class QWindow;

// The material under a rail or a popover. Qt draws the content in a
// transparent layered window; Windows draws the backdrop in this native
// window just beneath it in the z-order, with Windows 11's rounded corners
// and shadow. With transparency effects on, the backdrop is acrylic; with
// them off it is the solid colour Windows itself falls back to, so the
// surface looks native either way. Both follow Windows mode (light or dark).
// It follows the content window: its geometry, its visibility, and its
// place in the z-order (always directly behind it).
class Surface : public QObject, public QAbstractNativeEventFilter
{
public:
    explicit Surface(QWindow *content);
    ~Surface() override;

    // Transparency effects or colours changed: every surface repaints.
    static void refreshAll();
    static bool transparencyOn();
    static bool lightOn();   // Windows mode is light

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

private:
    static LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    void follow();
    void refresh();

    QWindow *m_content;
    HWND m_c = nullptr;
    HWND m_h = nullptr;
    bool m_acrylic = false;
    bool m_light = false;
    static QList<Surface *> s_all;
};
