// The WinRT headers come first, before any Qt header has defined its keyword
// macros (signals, slots, emit), so nothing in them can be rewritten.
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.Storage.Streams.h>

#include "ClipboardHistory.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QImage>
#include <QImageReader>
#include <QMetaObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QSet>
#include <QUrl>

#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>

namespace {

constexpr qsizetype kTextCap = 64 * 1024;   // characters kept in data "text"
constexpr qsizetype kTitleMax = 200;
// Below this many characters a text's subtitle counts lines, which says more
// about a snippet; above it the character count says how big the thing is.
constexpr qsizetype kCountCharsFrom = 1000;
constexpr int kImageMax = 1600;              // the PNG copy fits in this square
constexpr quint64 kBitmapBytesMax = 256ull * 1024 * 1024;

// 1204 -> "1,204": the same separator whatever the locale, as the subtitles
// are fixed English text.
QString thousands(qint64 n)
{
    QString s = QString::number(n);
    const qsizetype stop = n < 0 ? 1 : 0;
    for (qsizetype i = s.size() - 3; i > stop; i -= 3)
        s.insert(i, QLatin1Char(','));
    return s;
}

qsizetype codePoints(QStringView s)
{
    qsizetype n = 0;
    for (const QChar c : s)
        if (!c.isLowSurrogate()) ++n;
    return n;
}

// Cuts at most `max` UTF-16 units without splitting a surrogate pair.
QString cut(const QString &s, qsizetype max)
{
    if (s.size() <= max) return s;
    qsizetype n = max;
    if (n > 0 && s.at(n - 1).isHighSurrogate()) --n;
    return s.left(n);
}

QString firstLine(const QString &text)
{
    qsizetype from = 0;
    while (from <= text.size()) {
        qsizetype to = text.indexOf(QLatin1Char('\n'), from);
        if (to < 0) to = text.size();
        const QString line = text.mid(from, to - from).trimmed();
        if (!line.isEmpty()) return cut(line, kTitleMax);
        from = to + 1;
    }
    return {};
}

qsizetype lineCount(const QString &text)
{
    QStringView v(text);
    while (!v.isEmpty() && (v.back() == QLatin1Char('\n') || v.back() == QLatin1Char('\r')))
        v.chop(1);
    return v.count(QLatin1Char('\n')) + 1;
}

// One http(s) address and nothing else, the way a copied link looks.
bool asLink(const QString &text, QString *url)
{
    const QString t = text.trimmed();
    if (t.isEmpty() || t.size() > 4096) return false;
    for (const QChar c : t)
        if (c.isSpace()) return false;
    if (!t.startsWith(QStringLiteral("http://"), Qt::CaseInsensitive)
        && !t.startsWith(QStringLiteral("https://"), Qt::CaseInsensitive))
        return false;
    const QUrl u(t, QUrl::StrictMode);
    if (!u.isValid() || u.host().isEmpty()) return false;
    *url = t;
    return true;
}

void fillText(Item &it, const QString &text, const QString &format)
{
    QString url;
    if (asLink(text, &url)) {
        it.title = cut(url, kTitleMax);
        it.subtitle = QCoreApplication::translate("Pocket", "Link");
        it.icon = QStringLiteral("glyph:E71B");
        it.data.insert(QStringLiteral("format"), QStringLiteral("link"));
        it.data.insert(QStringLiteral("text"), url);
        return;
    }
    it.title = firstLine(text);
    const qsizetype chars = codePoints(text);
    if (chars >= kCountCharsFrom) {
        it.subtitle = QCoreApplication::translate("Pocket", "Text · %1 characters").arg(thousands(chars));
    } else {
        const qsizetype lines = lineCount(text);
        it.subtitle = lines == 1 ? QCoreApplication::translate("Pocket", "Text · 1 line")
                                 : QCoreApplication::translate("Pocket", "Text · %1 lines").arg(thousands(lines));
    }
    it.icon = QStringLiteral("glyph:E8C8");
    it.data.insert(QStringLiteral("format"), format);
    it.data.insert(QStringLiteral("text"), cut(text, kTextCap));
}

bool hasVisible(const QString &s)
{
    for (const QChar c : s)
        if (!c.isSpace()) return true;
    return false;
}

} // namespace

Item clipItem(const ClipContent &c)
{
    Item it;
    it.kind = ItemKind::Clip;
    it.key = QStringLiteral("clip:") + c.id;
    it.target = c.id;
    it.data.insert(QStringLiteral("when"), c.when);

    // Files first: Explorer puts nothing else worth showing. Then text, as
    // Win+V does: Word and Excel put a picture of the selection next to it.
    if (!c.files.isEmpty()) {
        it.title = cut(c.files.first(), kTitleMax);
        it.subtitle = c.files.size() == 1 ? QCoreApplication::translate("Pocket", "1 file")
                                          : QCoreApplication::translate("Pocket", "%1 files").arg(thousands(c.files.size()));
        it.icon = QStringLiteral("glyph:E8A5");
        it.data.insert(QStringLiteral("format"), QStringLiteral("files"));
        it.data.insert(QStringLiteral("text"), c.files.join(QLatin1Char('\n')));
    } else if (c.hasText && hasVisible(c.text)) {
        fillText(it, c.text, (c.hasHtml || c.hasRtf) ? QStringLiteral("html") : QStringLiteral("text"));
    } else if (!c.webLink.isEmpty()) {
        fillText(it, c.webLink, QStringLiteral("text"));
    } else if (!c.imagePath.isEmpty()) {
        it.title = QCoreApplication::translate("Pocket", "Image");
        it.subtitle = QStringLiteral("%1 × %2").arg(c.width).arg(c.height);
        it.icon = QUrl::fromLocalFile(c.imagePath).toString();
        it.data.insert(QStringLiteral("format"), QStringLiteral("image"));
        it.data.insert(QStringLiteral("image"), c.imagePath);
        it.data.insert(QStringLiteral("width"), c.width);
        it.data.insert(QStringLiteral("height"), c.height);
    } else if (c.hasHtml && hasVisible(c.htmlText)) {
        fillText(it, c.htmlText, QStringLiteral("html"));
    } else if (c.hasText && !c.text.isEmpty()) {
        // Only blanks: still an entry the user may want back.
        fillText(it, c.text, QStringLiteral("text"));
        it.title = QCoreApplication::translate("Pocket", "Blank text");
    } else {
        return {};
    }
    return it;
}

// ---------------------------------------------------------------------------
// The WinRT side. Everything below runs on the worker thread unless it says
// otherwise.

namespace {

namespace dt = winrt::Windows::ApplicationModel::DataTransfer;
namespace ws = winrt::Windows::Storage::Streams;
using Status = ClipboardHistory::Status;

QString q(const winrt::hstring &h)
{
    return QString::fromWCharArray(h.c_str(), int(h.size()));
}

QDateTime toDateTime(winrt::clock::time_point tp)
{
    // FILETIME counts 100 ns from 1601.
    const qint64 ticks = qint64(winrt::clock::to_file_time(tp).value);
    return QDateTime::fromMSecsSinceEpoch((ticks - 116444736000000000LL) / 10000);
}

// The id as part of a file name: history ids are GUIDs in braces.
QString imageName(const QString &id)
{
    QString safe;
    for (const QChar c : id)
        if (c.isLetterOrNumber() || c == QLatin1Char('-') || c == QLatin1Char('_')) safe += c;
    return QStringLiteral("clip-%1.png").arg(safe);
}

// Strips a fragment of HTML down to its text, for the rare entry that has
// HTML and no plain text. Good enough for a title and a preview, no more.
QString htmlToText(QString html)
{
    static const QRegularExpression dropped(QStringLiteral("<(script|style)\\b[^>]*>.*?</\\1\\s*>"),
                                            QRegularExpression::CaseInsensitiveOption
                                                | QRegularExpression::DotMatchesEverythingOption);
    static const QRegularExpression breaks(QStringLiteral("<(br|/p|/div|/li|/tr|/h[1-6])\\b[^>]*>"),
                                           QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression tags(QStringLiteral("<[^>]*>"));
    static const QRegularExpression numeric(QStringLiteral("&#(x?)([0-9a-fA-F]+);"));
    html.remove(dropped);
    html.replace(QLatin1Char('\n'), QLatin1Char(' '));
    html.replace(breaks, QStringLiteral("\n"));
    html.remove(tags);
    QString out;
    qsizetype last = 0;
    for (auto m = numeric.globalMatch(html); m.hasNext();) {
        const auto match = m.next();
        out += QStringView(html).mid(last, match.capturedStart() - last);
        bool ok = false;
        const uint cp = match.captured(2).toUInt(&ok, match.captured(1).isEmpty() ? 10 : 16);
        if (ok && cp > 0 && cp <= 0x10FFFF) {
            const char32_t c = cp;
            out += QString::fromUcs4(&c, 1);
        }
        last = match.capturedEnd();
    }
    out += QStringView(html).mid(last);
    out.replace(QStringLiteral("&nbsp;"), QStringLiteral(" "));
    out.replace(QStringLiteral("&lt;"), QStringLiteral("<"));
    out.replace(QStringLiteral("&gt;"), QStringLiteral(">"));
    out.replace(QStringLiteral("&quot;"), QStringLiteral("\""));
    out.replace(QStringLiteral("&#39;"), QStringLiteral("'"));
    out.replace(QStringLiteral("&amp;"), QStringLiteral("&"));
    return out.trimmed();
}

// The PNG copy of a bitmap entry. History entries never change, so a copy
// already on disk is reused; its tEXt chunk keeps the original size, as the
// copy itself may be scaled down.
bool readImage(const dt::DataPackageView &view, const QString &path, int *width, int *height)
{
    if (QFileInfo::exists(path)) {
        QImageReader reader(path);
        *width = reader.text(QStringLiteral("PocketWidth")).toInt();
        *height = reader.text(QStringLiteral("PocketHeight")).toInt();
        if (*width <= 0 || *height <= 0) {
            const QSize s = reader.size();
            *width = s.width();
            *height = s.height();
        }
        if (*width > 0 && *height > 0) return true;
        QFile::remove(path);   // unreadable: make it again
    }

    const auto ref = view.GetBitmapAsync().get();
    if (!ref) return false;
    const auto stream = ref.OpenReadAsync().get();
    const quint64 size = stream.Size();
    if (size == 0 || size > kBitmapBytesMax) return false;
    ws::Buffer buffer{ static_cast<uint32_t>(size) };
    const auto filled = stream.ReadAsync(buffer, uint32_t(size), ws::InputStreamOptions::None).get();
    QImage image;
    if (!image.loadFromData(filled.data(), int(filled.Length()))) return false;
    *width = image.width();
    *height = image.height();
    if (image.width() > kImageMax || image.height() > kImageMax)
        image = image.scaled(kImageMax, kImageMax, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    image.setText(QStringLiteral("PocketWidth"), QString::number(*width));
    image.setText(QStringLiteral("PocketHeight"), QString::number(*height));
    // QSaveFile, so a copy cut short by a crash is never taken as finished.
    QSaveFile file(path);
    if (!file.open(QIODevice::WriteOnly) || !image.save(&file, "PNG") || !file.commit()) return false;
    return true;
}

// Each format is read on its own: one that fails (a file since deleted, a
// format the source app no longer renders) leaves the rest of the entry.
template<class F>
void tryRead(F &&f)
{
    try {
        f();
    } catch (...) {
    }
}

ClipContent readEntry(const dt::ClipboardHistoryItem &entry, const QString &cacheDir)
{
    ClipContent c;
    c.id = q(entry.Id());
    c.when = toDateTime(entry.Timestamp());
    const dt::DataPackageView view = entry.Content();

    if (view.Contains(dt::StandardDataFormats::StorageItems()))
        tryRead([&] {
            for (const auto &s : view.GetStorageItemsAsync().get()) c.files.append(q(s.Name()));
        });
    if (view.Contains(dt::StandardDataFormats::Text()))
        tryRead([&] {
            c.text = q(view.GetTextAsync().get());
            c.hasText = true;
        });
    if (view.Contains(dt::StandardDataFormats::WebLink()))
        tryRead([&] {
            if (const auto uri = view.GetWebLinkAsync().get()) c.webLink = q(uri.AbsoluteUri());
        });
    c.hasHtml = view.Contains(dt::StandardDataFormats::Html());
    c.hasRtf = view.Contains(dt::StandardDataFormats::Rtf());

    const bool textWins = !c.files.isEmpty() || (c.hasText && hasVisible(c.text)) || !c.webLink.isEmpty();
    if (!textWins && view.Contains(dt::StandardDataFormats::Bitmap()))
        tryRead([&] {
            const QString path = QDir(cacheDir).filePath(imageName(c.id));
            if (readImage(view, path, &c.width, &c.height)) c.imagePath = QDir::toNativeSeparators(path);
        });
    if (!textWins && c.imagePath.isEmpty() && c.hasHtml)
        tryRead([&] {
            c.htmlText = htmlToText(q(dt::HtmlFormatHelper::GetStaticFragment(view.GetHtmlFormatAsync().get())));
        });
    return c;
}

// Removes the PNG copies of entries that have left the history.
void prune(const QString &cacheDir, const QSet<QString> &keep)
{
    QDir dir(cacheDir);
    for (const QString &name : dir.entryList({ QStringLiteral("clip-*.png") }, QDir::Files))
        if (!keep.contains(name)) dir.remove(name);
}

struct Snapshot
{
    Status status = Status::Unavailable;
    QList<Item> items;
};

Snapshot readHistory(const QString &cacheDir)
{
    Snapshot s;
    try {
        if (!dt::Clipboard::IsHistoryEnabled()) {
            s.status = Status::Disabled;
            prune(cacheDir, {});
            return s;
        }
        const auto result = dt::Clipboard::GetHistoryItemsAsync().get();
        switch (result.Status()) {
        case dt::ClipboardHistoryItemsResultStatus::Success: s.status = Status::Ok; break;
        case dt::ClipboardHistoryItemsResultStatus::AccessDenied: s.status = Status::Denied; return s;
        case dt::ClipboardHistoryItemsResultStatus::ClipboardHistoryDisabled: s.status = Status::Disabled; return s;
        default: s.status = Status::Unavailable; return s;
        }
        QDir().mkpath(cacheDir);
        QSet<QString> keep;
        for (const auto &entry : result.Items()) {
            tryRead([&] {
                const ClipContent c = readEntry(entry, cacheDir);
                if (!c.imagePath.isEmpty()) keep.insert(QFileInfo(c.imagePath).fileName());
                const Item it = clipItem(c);
                if (!it.key.isEmpty()) s.items.append(it);
            });
        }
        std::stable_sort(s.items.begin(), s.items.end(), [](const Item &a, const Item &b) {
            return a.data.value(QStringLiteral("when")).toDateTime() > b.data.value(QStringLiteral("when")).toDateTime();
        });
        prune(cacheDir, keep);
    } catch (...) {
        s.status = Status::Unavailable;
        s.items.clear();
    }
    return s;
}

dt::ClipboardHistoryItem findEntry(const QString &id)
{
    const auto result = dt::Clipboard::GetHistoryItemsAsync().get();
    if (result.Status() != dt::ClipboardHistoryItemsResultStatus::Success) return nullptr;
    for (const auto &entry : result.Items())
        if (q(entry.Id()) == id) return entry;
    return nullptr;
}

// The fallback when SetHistoryItemAsContent refuses: a new package with the
// entry's formats, put on the clipboard and flushed so it stays after we
// let go. OLE's clipboard wants a single-threaded apartment, so this runs on
// a short-lived thread of its own; Flush renders everything before it ends.
bool setContentFrom(const dt::DataPackageView &view)
{
    bool ok = false;
    std::thread sta([&] {
        try {
            winrt::init_apartment(winrt::apartment_type::single_threaded);
        } catch (...) {
            return;
        }
        try {
            dt::DataPackage package;
            bool any = false;
            if (view.Contains(dt::StandardDataFormats::Text())) {
                package.SetText(view.GetTextAsync().get());
                any = true;
            }
            if (view.Contains(dt::StandardDataFormats::Html())) {
                package.SetHtmlFormat(view.GetHtmlFormatAsync().get());
                any = true;
            }
            if (view.Contains(dt::StandardDataFormats::Rtf())) {
                package.SetRtf(view.GetRtfAsync().get());
                any = true;
            }
            if (view.Contains(dt::StandardDataFormats::Bitmap())) {
                package.SetBitmap(view.GetBitmapAsync().get());
                any = true;
            }
            if (view.Contains(dt::StandardDataFormats::StorageItems())) {
                package.SetStorageItems(view.GetStorageItemsAsync().get());
                any = true;
            }
            if (any) {
                dt::Clipboard::SetContent(package);
                dt::Clipboard::Flush();
                ok = true;
            }
        } catch (...) {
        }
        winrt::uninit_apartment();
    });
    sta.join();
    return ok;
}

bool activateEntry(const QString &id)
{
    try {
        const auto entry = findEntry(id);
        if (!entry) return false;
        if (dt::Clipboard::SetHistoryItemAsContent(entry) == dt::SetHistoryItemAsContentStatus::Success)
            return true;
        return setContentFrom(entry.Content());
    } catch (...) {
        return false;
    }
}

void removeEntry(const QString &id)
{
    try {
        if (const auto entry = findEntry(id)) dt::Clipboard::DeleteItemFromHistory(entry);
    } catch (...) {
    }
}

bool sameItems(const QList<Item> &a, const QList<Item> &b)
{
    if (a.size() != b.size()) return false;
    for (qsizetype i = 0; i < a.size(); ++i)
        if (a[i].key != b[i].key || a[i].title != b[i].title || a[i].subtitle != b[i].subtitle
            || a[i].icon != b[i].icon || a[i].data != b[i].data)
            return false;
    return true;
}

// What the UI thread and the worker share. It is reference counted so a
// worker left running at shutdown still has it after the object is gone.
struct Shared
{
    std::mutex mutex;
    std::condition_variable cv;
    std::deque<std::function<void()>> jobs;
    bool stop = false;
    bool done = false;
    QObject *target = nullptr;   // where results go; cleared (under mutex) on destruction

    void post(std::function<void()> job)
    {
        {
            std::lock_guard lock(mutex);
            if (stop) return;
            jobs.push_back(std::move(job));
        }
        cv.notify_all();
    }

    // Queues f to run on the target's thread. Posting under the mutex means
    // the destructor, which clears target under the same mutex, either comes
    // first (nothing is posted) or after (the posted event is dropped with
    // the object, as QObject removes its pending events when it dies).
    template<class F>
    void deliver(F &&f)
    {
        std::lock_guard lock(mutex);
        if (target) QMetaObject::invokeMethod(target, std::forward<F>(f), Qt::QueuedConnection);
    }

    void run()
    {
        try {
            winrt::init_apartment(winrt::apartment_type::multi_threaded);
        } catch (...) {
        }
        for (;;) {
            std::function<void()> job;
            {
                std::unique_lock lock(mutex);
                cv.wait(lock, [this] { return stop || !jobs.empty(); });
                if (stop) break;
                job = std::move(jobs.front());
                jobs.pop_front();
            }
            try {
                job();
            } catch (...) {
            }
        }
        winrt::uninit_apartment();
        {
            std::lock_guard lock(mutex);
            done = true;
        }
        cv.notify_all();
    }
};

} // namespace

struct ClipboardHistory::Impl
{
    QString cacheDir;
    std::shared_ptr<Shared> shared = std::make_shared<Shared>();
    std::thread worker;
    Status status = Status::Unknown;
    QList<Item> items;
    bool refreshing = false;   // a refresh is queued or running; another would read the same
};

ClipboardHistory::ClipboardHistory(const QString &cacheDir, QObject *parent)
    : QObject(parent), d(new Impl)
{
    d->cacheDir = QDir::cleanPath(cacheDir);
    d->shared->target = this;
    d->worker = std::thread([s = d->shared] { s->run(); });
}

ClipboardHistory::~ClipboardHistory()
{
    const std::shared_ptr<Shared> s = d->shared;
    {
        std::lock_guard lock(s->mutex);
        s->target = nullptr;
        s->stop = true;
        s->jobs.clear();
    }
    s->cv.notify_all();
    // A WinRT call in flight can take a while (a source app slow to render
    // its data). Quitting is not held up for it: after a short wait the
    // thread is left to finish on its own, holding only the shared state.
    bool finished;
    {
        std::unique_lock lock(s->mutex);
        finished = s->cv.wait_for(lock, std::chrono::milliseconds(1500), [&] { return s->done; });
    }
    if (finished)
        d->worker.join();
    else
        d->worker.detach();
    delete d;
}

// Jobs run inside Shared::run, so the raw Shared pointer they capture is
// alive for as long as they are. The lambdas they deliver capture `this`;
// Shared::deliver makes sure those only ever run while it exists.

void ClipboardHistory::refresh()
{
    if (d->refreshing) return;
    d->refreshing = true;
    Shared *s = d->shared.get();
    d->shared->post([this, s, cacheDir = d->cacheDir] {
        Snapshot snap = readHistory(cacheDir);
        s->deliver([this, snap = std::move(snap)] {
            d->refreshing = false;
            const bool differ = snap.status != d->status || !sameItems(snap.items, d->items);
            d->status = snap.status;
            d->items = snap.items;
            if (differ) emit changed();
        });
    });
}

ClipboardHistory::Status ClipboardHistory::status() const
{
    return d->status;
}

QList<Item> ClipboardHistory::items() const
{
    return d->items;
}

void ClipboardHistory::activate(const QString &id)
{
    Shared *s = d->shared.get();
    d->shared->post([this, s, id] {
        const bool ok = activateEntry(id);
        s->deliver([this, ok] { emit activated(ok); });
    });
}

void ClipboardHistory::remove(const QString &id)
{
    Shared *s = d->shared.get();
    d->shared->post([this, s, id, cacheDir = d->cacheDir] {
        removeEntry(id);
        Snapshot snap = readHistory(cacheDir);
        s->deliver([this, snap = std::move(snap)] {
            const bool differ = snap.status != d->status || !sameItems(snap.items, d->items);
            d->status = snap.status;
            d->items = snap.items;
            if (differ) emit changed();
        });
    });
}
