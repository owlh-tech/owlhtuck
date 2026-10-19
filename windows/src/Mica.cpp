#include "Mica.h"
#include "Surface.h"

#include <QSurfaceFormat>
#include <QWindow>
#include <dwmapi.h>

namespace {

// Spelled out: older SDKs don't name them.
constexpr DWORD kBackdropType = 38;    // DWMWA_SYSTEMBACKDROP_TYPE
constexpr int kBackdropNone = 1;       // DWMSBT_NONE
constexpr int kBackdropMain = 2;       // DWMSBT_MAINWINDOW (Mica)

} // namespace

void Mica::prepare(QWindow *w)
{
    QSurfaceFormat f = w->format();
    f.setAlphaBufferSize(8);
    w->setFormat(f);
}

bool Mica::apply(HWND h, bool dark)
{
    const BOOL darkFlag = dark;
    DwmSetWindowAttribute(h, DWMWA_USE_IMMERSIVE_DARK_MODE, &darkFlag, sizeof(darkFlag));
    // Mica stays asked for with transparency effects off: Windows then draws
    // it flat, and the window covers it with its own solid colour anyway.
    MARGINS margins{ -1, -1, -1, -1 };
    DwmExtendFrameIntoClientArea(h, &margins);
    int backdrop = kBackdropMain;
    const bool ok = SUCCEEDED(DwmSetWindowAttribute(h, kBackdropType, &backdrop, sizeof(backdrop)));
    if (!ok) {
        // No Mica here: no glass behind the client either, or it shows black.
        margins = { 0, 0, 0, 0 };
        DwmExtendFrameIntoClientArea(h, &margins);
        backdrop = kBackdropNone;
        DwmSetWindowAttribute(h, kBackdropType, &backdrop, sizeof(backdrop));
    }
    return ok && Surface::transparencyOn();
}
