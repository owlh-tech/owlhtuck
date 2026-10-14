#pragma once

#include <QDateTime>
#include <QSize>
#include <QString>
#include <QStringList>

// What the preview pane's built-in renderers show for a file or folder. Reads
// the disk, so call it off the UI thread.
struct Peek
{
    enum Type {
        None,       // missing or unreadable
        Image,      // imageSize set
        Text,       // text set: the start of the file, cut at a line break
        Markdown,   // .md / .markdown that is text; text set as for Text
        Folder,     // children: the first few names, folders first; childCount: all of them
        Other,      // a binary file: only size and modified
    } type = None;
    QString text;
    QSize imageSize;
    qint64 size = 0;
    QDateTime modified;
    QStringList children;
    int childCount = 0;
};

// Text is sniffed, not trusted to the extension: the first 4 KB must hold no
// NUL byte (a UTF-16 file with a byte order mark is fine) and few control
// characters. It is decoded as UTF-8 when valid, else as Latin-1.
Peek peekFile(const QString &path, int maxTextBytes = 16 * 1024);
