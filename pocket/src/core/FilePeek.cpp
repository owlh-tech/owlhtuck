#include "FilePeek.h"

#include <QCollator>
#include <QDirListing>
#include <QFile>
#include <QFileInfo>
#include <QImageReader>
#include <QStringDecoder>
#include <algorithm>

namespace {

constexpr int kSniffBytes = 4096;
constexpr int kChildren = 12;

bool isImageExtension(const QString &suffix)
{
    static const QStringList exts = { QStringLiteral("png"), QStringLiteral("jpg"), QStringLiteral("jpeg"),
                                      QStringLiteral("gif"), QStringLiteral("bmp"), QStringLiteral("webp"),
                                      QStringLiteral("ico"), QStringLiteral("tif"), QStringLiteral("tiff"),
                                      QStringLiteral("svg"), QStringLiteral("jfif") };
    return exts.contains(suffix, Qt::CaseInsensitive);
}

bool isMarkdownExtension(const QString &suffix)
{
    return suffix.compare(QStringLiteral("md"), Qt::CaseInsensitive) == 0
           || suffix.compare(QStringLiteral("markdown"), Qt::CaseInsensitive) == 0;
}

enum class Encoding { Binary, Utf8, Latin1, Utf16LE, Utf16BE };

// Decides from the start of a file whether it is text and how to decode it.
Encoding sniff(const QByteArray &head)
{
    if (head.startsWith("\xff\xfe")) return Encoding::Utf16LE;
    if (head.startsWith("\xfe\xff")) return Encoding::Utf16BE;
    int control = 0;
    for (char c : head) {
        const uchar u = uchar(c);
        if (u == 0) return Encoding::Binary;
        // Tab, line feed, form feed, carriage return and escape (ANSI colours
        // in logs) are normal in text; the other C0 controls are not.
        if (u < 0x20 && u != '\t' && u != '\n' && u != '\f' && u != '\r' && u != 0x1b) ++control;
    }
    if (control * 20 > head.size()) return Encoding::Binary;
    // A stateful decoder keeps a multi-byte character cut off at the end of
    // the sniffed block as pending state, not as an error.
    QStringDecoder check(QStringDecoder::Utf8);
    (void)QString(check(head));
    return check.hasError() ? Encoding::Latin1 : Encoding::Utf8;
}

QString decode(const QByteArray &bytes, Encoding enc)
{
    switch (enc) {
    case Encoding::Utf8: {
        QStringDecoder d(QStringDecoder::Utf8);
        return d(bytes);
    }
    case Encoding::Latin1: return QString::fromLatin1(bytes);
    case Encoding::Utf16LE: {
        QStringDecoder d(QStringDecoder::Utf16LE);
        return d(bytes);
    }
    case Encoding::Utf16BE: {
        QStringDecoder d(QStringDecoder::Utf16BE);
        return d(bytes);
    }
    case Encoding::Binary: break;
    }
    return {};
}

void peekFolder(const QString &path, Peek &p)
{
    p.type = Peek::Folder;
    QStringList dirs, files;
    for (const auto &e : QDirListing(path, QDirListing::IteratorFlag::Default))
        (e.isDir() ? dirs : files).append(e.fileName());
    p.childCount = int(dirs.size() + files.size());

    QCollator collator;
    collator.setCaseSensitivity(Qt::CaseInsensitive);
    collator.setNumericMode(true);
    auto take = [&](QStringList &names, int n) {
        n = int(std::min<qsizetype>(n, names.size()));
        std::partial_sort(names.begin(), names.begin() + n, names.end(),
                          [&](const QString &a, const QString &b) { return collator.compare(a, b) < 0; });
        p.children << names.mid(0, n);
    };
    take(dirs, kChildren);
    take(files, kChildren - int(p.children.size()));
}

} // namespace

Peek peekFile(const QString &path, int maxTextBytes)
{
    Peek p;
    QFileInfo fi(path);
    if (!fi.exists()) return p;
    p.modified = fi.lastModified();
    if (fi.isDir()) {
        peekFolder(path, p);
        return p;
    }
    p.size = fi.size();
    p.type = Peek::Other;

    const QString suffix = fi.suffix();
    if (isImageExtension(suffix)) {
        // Only the header is read for the size; a broken or mislabelled file
        // falls through to the text sniff below.
        QImageReader reader(path);
        QSize s = reader.size();
        if (!s.isValid() && reader.canRead()) s = reader.read().size();
        if (s.isValid()) {
            p.type = Peek::Image;
            p.imageSize = s;
            return p;
        }
    }

    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return p;
    const qint64 want = qMax(qint64(kSniffBytes), qint64(qMax(0, maxTextBytes)));
    QByteArray bytes = f.read(want);
    const Encoding enc = sniff(bytes.left(kSniffBytes));
    if (enc == Encoding::Binary) return p;

    bytes.truncate(qMax(0, maxTextBytes));
    if (bytes.size() < p.size) {
        // Cut at the last line break so the pane doesn't end mid-line (and,
        // for UTF-8, never mid-character). In UTF-16 the '\n' unit is two bytes.
        const bool wide = enc == Encoding::Utf16LE || enc == Encoding::Utf16BE;
        qsizetype nl = -1;
        for (qsizetype i = bytes.size() - 1; i >= 0; --i) {
            if (!wide && bytes[i] == '\n') { nl = i + 1; break; }
            if (wide && i % 2 == 0 && i + 1 < bytes.size()
                && ((enc == Encoding::Utf16LE && bytes[i] == '\n' && bytes[i + 1] == 0)
                    || (enc == Encoding::Utf16BE && bytes[i] == 0 && bytes[i + 1] == '\n'))) {
                nl = i + 2;
                break;
            }
        }
        if (nl > 0) bytes.truncate(nl);
        else if (wide) bytes.truncate(bytes.size() & ~qsizetype(1));
    }
    p.text = decode(bytes, enc);
    p.type = isMarkdownExtension(suffix) ? Peek::Markdown : Peek::Text;
    return p;
}
