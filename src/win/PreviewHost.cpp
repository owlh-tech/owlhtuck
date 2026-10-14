#include "PreviewHost.h"

#include "DwmThumb.h"

#include <QDateTime>
#include <QDir>
#include <QElapsedTimer>
#include <QFileInfo>
#include <QMutex>
#include <QTimer>
#include <atomic>
#include <iterator>
#include <thread>
#include <vector>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>

namespace {

// The shell extension key under which a type names its preview handler.
constexpr const wchar_t *kPreviewHandlerKey = L"{8895b1c6-b41f-4c1c-a562-0d564250836f}";
constexpr COLORREF kBackground = RGB(0x20, 0x20, 0x20);
constexpr COLORREF kText = RGB(0xff, 0xff, 0xff);

const wchar_t *wc(const QString &s)
{
    return reinterpret_cast<const wchar_t *>(s.utf16());
}

// Waits for ev on the UI thread without deadlocking a thread that sends
// this one a message meanwhile (creating or destroying a window can):
// sent messages are let through, nothing else.
bool waitLettingSentMessagesIn(HANDLE ev, DWORD ms)
{
    QElapsedTimer t;
    t.start();
    for (;;) {
        const qint64 left = qint64(ms) - t.elapsed();
        if (left <= 0) return WaitForSingleObject(ev, 0) == WAIT_OBJECT_0;
        const DWORD r = MsgWaitForMultipleObjects(1, &ev, FALSE, DWORD(left), QS_SENDMESSAGE);
        if (r == WAIT_OBJECT_0) return true;
        if (r != WAIT_OBJECT_0 + 1) return false;
        MSG m;
        PeekMessageW(&m, nullptr, 0, 0, PM_NOREMOVE | PM_QS_SENDMESSAGE);
    }
}

} // namespace

// What the UI thread and the handler's thread share. The handler's thread
// keeps it alive for as long as it runs, so an abandoned thread that comes
// back late still finds it.
struct PreviewWorker
{
    // Set once before the UI reads them.
    HWND host = nullptr;
    DWORD threadId = 0;
    HANDLE created = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    HANDLE exited = CreateEventW(nullptr, TRUE, FALSE, nullptr);

    // Written by the UI: the newest load. A load whose number is no longer
    // the newest is stale and is unloaded as soon as it returns.
    std::atomic<int> latest = 0;
    // Written by the handler's thread: inside a call into a handler, since when.
    std::atomic<bool> busy = false;
    std::atomic<qint64> busySince = 0;

    QMutex mx;
    PreviewHost *ui = nullptr;   // under mx; null once the UI let go

    // The handler's thread only.
    IPreviewHandler *handler = nullptr;
    bool inCall = false;
    std::vector<std::function<void()>> deferred;
    QSize size;
    bool sizeDirty = false;

    ~PreviewWorker()
    {
        CloseHandle(created);
        CloseHandle(exited);
    }

    // Runs fn on the handler's thread. A call into an out-of-process handler
    // pumps messages while it waits, so a job can arrive in the middle of
    // one; it waits until that call is over rather than pull the handler
    // out from under it.
    bool post(std::function<void()> fn)
    {
        return OverlayWindow::post(host, [this, fn = std::move(fn)] {
            if (inCall) {
                deferred.push_back(fn);
                return;
            }
            fn();
            while (!deferred.empty() && !inCall) {
                auto jobs = std::move(deferred);
                deferred.clear();
                for (auto &j : jobs) {
                    if (inCall) deferred.push_back(j);
                    else j();
                }
            }
        });
    }

    template<typename F> auto call(F f)
    {
        busySince = QDateTime::currentMSecsSinceEpoch();
        busy = true;
        inCall = true;
        auto r = f();
        inCall = false;
        busy = false;
        return r;
    }

    void report(int gen, bool ok)
    {
        QMutexLocker l(&mx);
        if (PreviewHost *p = ui)
            QMetaObject::invokeMethod(p, [p, gen, ok] { p->finished(gen, ok); }, Qt::QueuedConnection);
    }

    void applySize()
    {
        sizeDirty = false;
        if (!handler) return;
        RECT r{ 0, 0, size.width(), size.height() };
        call([&] { return handler->SetRect(&r); });
    }

    void resized(const QSize &s)
    {
        size = s;
        if (inCall) sizeDirty = true;
        else applySize();
    }

    void unload()
    {
        IPreviewHandler *h = handler;
        handler = nullptr;
        if (!h) return;
        call([h] {
            h->Unload();
            return h->Release();
        });
    }

    HRESULT open(const QString &path, QString &how);
    void load(int gen, const QString &path, const QSize &size);
};

HRESULT PreviewWorker::open(const QString &path, QString &how)
{
    const QString clsidText = PreviewHost::handlerClsid(path);
    CLSID clsid{};
    if (clsidText.isEmpty() || FAILED(CLSIDFromString(wc(clsidText), &clsid))) return E_FAIL;

    // Out of process first: most handlers are registered to run in
    // prevhost.exe (or another surrogate), which is what Explorer does and
    // what keeps a crashing handler from taking Pocket with it. Asking for
    // both at once would get the in-process one, since COM prefers it.
    IPreviewHandler *ph = nullptr;
    HRESULT hr = CoCreateInstance(clsid, nullptr, CLSCTX_LOCAL_SERVER, IID_PPV_ARGS(&ph));
    how = QStringLiteral("out of process");
    if (FAILED(hr)) {
        hr = CoCreateInstance(clsid, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&ph));
        how = QStringLiteral("in process");
    }
    if (FAILED(hr)) return hr;
    handler = ph;

    // A stream first (it works across the process boundary and is what most
    // handlers implement), then a shell item, then a plain path.
    const QString native = QDir::toNativeSeparators(path);
    bool done = false;
    IInitializeWithStream *ws = nullptr;
    if (!done && SUCCEEDED(ph->QueryInterface(IID_PPV_ARGS(&ws)))) {
        IStream *stream = nullptr;
        hr = SHCreateStreamOnFileEx(wc(native), STGM_READ | STGM_SHARE_DENY_NONE, FILE_ATTRIBUTE_NORMAL, FALSE, nullptr, &stream);
        if (SUCCEEDED(hr)) {
            hr = ws->Initialize(stream, STGM_READ);
            stream->Release();
        }
        ws->Release();
        done = SUCCEEDED(hr);
        if (done) how += QStringLiteral(", stream");
    }
    IInitializeWithItem *wi = nullptr;
    if (!done && SUCCEEDED(ph->QueryInterface(IID_PPV_ARGS(&wi)))) {
        IShellItem *item = nullptr;
        hr = SHCreateItemFromParsingName(wc(native), nullptr, IID_PPV_ARGS(&item));
        if (SUCCEEDED(hr)) {
            hr = wi->Initialize(item, STGM_READ);
            item->Release();
        }
        wi->Release();
        done = SUCCEEDED(hr);
        if (done) how += QStringLiteral(", item");
    }
    IInitializeWithFile *wf = nullptr;
    if (!done && SUCCEEDED(ph->QueryInterface(IID_PPV_ARGS(&wf)))) {
        hr = wf->Initialize(wc(native), STGM_READ);
        wf->Release();
        done = SUCCEEDED(hr);
        if (done) how += QStringLiteral(", file");
    }
    if (!done) return FAILED(hr) ? hr : E_NOINTERFACE;

    // Pocket's colours where the handler takes them (the text and
    // Markdown handlers do; Office and PDF ones draw their own page).
    IPreviewHandlerVisuals *v = nullptr;
    if (SUCCEEDED(ph->QueryInterface(IID_PPV_ARGS(&v)))) {
        v->SetBackgroundColor(kBackground);
        v->SetTextColor(kText);
        v->Release();
    }

    RECT r{ 0, 0, qMax(1, size.width()), qMax(1, size.height()) };
    hr = ph->SetWindow(host, &r);
    if (FAILED(hr)) return hr;
    return ph->DoPreview();
}

void PreviewWorker::load(int gen, const QString &path, const QSize &sz)
{
    if (gen != latest) return;
    unload();
    if (gen != latest) return;
    size = sz;
    sizeDirty = false;
    QElapsedTimer t;
    t.start();
    QString how;
    const HRESULT hr = call([&] { return open(path, how); });
    const bool stale = gen != latest;
    qInfo().noquote() << QStringLiteral("pocket: preview handler %1 for %2: %3 (%4), %5 ms%6")
                             .arg(PreviewHost::handlerClsid(path), QFileInfo(path).fileName(),
                                  SUCCEEDED(hr) ? QStringLiteral("ok") : QStringLiteral("hr 0x%1").arg(quint32(hr), 8, 16, QLatin1Char('0')),
                                  how, QString::number(t.elapsed()), stale ? QStringLiteral(", no longer wanted") : QString());
    if (FAILED(hr) || stale) unload();
    else if (sizeDirty) applySize();
    if (!stale) report(gen, SUCCEEDED(hr));
}

namespace {

void runWorker(std::shared_ptr<PreviewWorker> w)
{
    const HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    PreviewWorker *raw = w.get();
    // No owner, on purpose: a cross-thread owner (or parent) relationship
    // attaches the two threads' input queues, and a hung handler here could
    // then stall input on Pocket's UI thread. OverlayWindow keeps it above
    // Pocket's window instead.
    raw->host = OverlayWindow::create(nullptr, [raw](QSize s) { raw->resized(s); });
    raw->threadId = GetCurrentThreadId();
    SetEvent(raw->created);
    if (raw->host) {
        MSG m;
        while (GetMessageW(&m, nullptr, 0, 0) > 0) {
            TranslateMessage(&m);
            DispatchMessageW(&m);
        }
    }
    raw->unload();
    OverlayWindow::destroy(raw->host);
    if (SUCCEEDED(co)) CoUninitialize();
    SetEvent(raw->exited);
}

} // namespace

PreviewHost::PreviewHost(QWindow *owner, QObject *parent) : QObject(parent), m_owner(owner)
{
    m_o = owner ? HWND(owner->winId()) : nullptr;
    m_timer = new QTimer(this);
    m_timer->setSingleShot(true);
    connect(m_timer, &QTimer::timeout, this, &PreviewHost::timedOut);
    startWorker();
}

PreviewHost::~PreviewHost()
{
    m_timer->stop();
    stopWorker(true);
}

QString PreviewHost::handlerClsid(const QString &path)
{
    // By the name alone, no disk access: the pane asks this for every
    // selected file on the UI thread.
    const QString ext = QFileInfo(path).suffix();
    if (ext.isEmpty()) return {};
    const QString dotted = QLatin1Char('.') + ext;
    wchar_t buf[64];
    DWORD n = DWORD(std::size(buf));
    if (FAILED(AssocQueryStringW(ASSOCF_NONE, ASSOCSTR_SHELLEXTENSION, wc(dotted), kPreviewHandlerKey, buf, &n))) return {};
    return QString::fromWCharArray(buf).trimmed();
}

bool PreviewHost::hasHandler(const QString &path)
{
    return !handlerClsid(path).isEmpty();
}

HWND PreviewHost::hostWindow() const
{
    return m_worker ? m_worker->host : nullptr;
}

void PreviewHost::startWorker()
{
    auto w = std::make_shared<PreviewWorker>();
    w->ui = this;
    std::thread([w] { runWorker(w); }).detach();
    if (!waitLettingSentMessagesIn(w->created, 5000) || !w->host) qWarning() << "pocket: the preview handler thread did not start";
    m_worker = w;
    m_overlay = new OverlayWindow(m_owner, w->host, this);
}

// Lets the thread go: it unloads its handler and ends when it is next free.
// A thread stuck in a handler cannot be stopped from outside; it is left to
// finish (or not) on its own, with nothing pointing back at this object.
void PreviewHost::stopWorker(bool wait)
{
    std::shared_ptr<PreviewWorker> w = std::move(m_worker);
    if (!w) return;
    {
        QMutexLocker l(&w->mx);
        w->ui = nullptr;
    }
    w->latest = -1;
    m_overlay->setWanted(false);
    delete m_overlay;
    m_overlay = nullptr;
    PreviewWorker *raw = w.get();
    if (!w->post([raw] {
            raw->unload();
            PostQuitMessage(0);
        }))
        PostThreadMessageW(w->threadId, WM_QUIT, 0, 0);
    if (wait && !waitLettingSentMessagesIn(w->exited, 2000))
        qWarning() << "pocket: a preview handler did not let go; leaving its thread behind";
}

void PreviewHost::show(const QString &path, const QRect &rectInOwner)
{
    if (path == m_path && m_state == Ready) {
        m_overlay->setRect(rectInOwner);
        return;
    }
    if (path == m_path && m_state == Loading) {
        m_overlay->setRect(rectInOwner);
        return;
    }
    // A thread still inside a load that already timed out is stuck: start
    // over on a fresh one.
    if (m_worker && m_worker->busy && QDateTime::currentMSecsSinceEpoch() - m_worker->busySince > m_timeoutMs) {
        qWarning() << "pocket: a preview handler hangs; starting a new thread for the next one";
        stopWorker(false);
        startWorker();
    }
    m_timer->stop();
    const int gen = ++m_gen;
    if (m_worker) m_worker->latest = gen;
    m_path = path;
    m_overlay->setWanted(false);
    m_overlay->setRect(rectInOwner);

    PreviewWorker *raw = m_worker.get();
    const QSize size = rectInOwner.size();
    if (!hasHandler(path) || !raw || !raw->host || !raw->post([raw, gen, path, size] { raw->load(gen, path, size); })) {
        // The previous file's handler is let go all the same.
        if (raw) raw->post([raw, gen] {
            if (gen == raw->latest) raw->unload();
        });
        m_state = Failed;
        QMetaObject::invokeMethod(this, [this, gen] { if (gen == m_gen) emit failed(); }, Qt::QueuedConnection);
        return;
    }
    m_state = Loading;
    m_timer->start(m_timeoutMs);
}

void PreviewHost::hide()
{
    m_timer->stop();
    const int gen = ++m_gen;
    m_state = Idle;
    m_path.clear();
    if (!m_worker) return;
    m_worker->latest = gen;
    m_overlay->setWanted(false);
    PreviewWorker *raw = m_worker.get();
    raw->post([raw, gen] {
        if (gen == raw->latest) raw->unload();
    });
}

void PreviewHost::finished(int gen, bool ok)
{
    if (gen != m_gen || m_state != Loading) return;
    m_timer->stop();
    if (ok) {
        m_state = Ready;
        m_overlay->setWanted(true);
        emit ready();
    } else {
        m_state = Failed;
        emit failed();
    }
}

// Too slow: the pane falls back now. Moving the newest load number on makes
// the load stale, so the handler's thread unloads it as soon as it returns.
void PreviewHost::timedOut()
{
    if (m_state != Loading) return;
    qWarning().noquote() << QStringLiteral("pocket: preview handler for %1 took over %2 ms; falling back")
                                .arg(QFileInfo(m_path).fileName())
                                .arg(m_timeoutMs);
    m_state = Failed;
    const int gen = ++m_gen;
    if (m_worker) m_worker->latest = gen;
    m_overlay->setWanted(false);
    emit failed();
}
