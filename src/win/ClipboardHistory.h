#pragma once

#include "core/Item.h"

#include <QList>
#include <QObject>
#include <QString>

// Windows' own clipboard history (the Win+V list), through
// Windows.ApplicationModel.DataTransfer.Clipboard: GetHistoryItemsAsync,
// SetHistoryItemAsContent, DeleteItemFromHistory. Every WinRT call runs on a
// worker thread (multithreaded apartment); results come back to the UI
// thread with queued signals.
class ClipboardHistory : public QObject
{
    Q_OBJECT
public:
    enum class Status {
        Unknown,      // not read yet
        Ok,
        Disabled,     // clipboard history is off in Settings (ms-settings:clipboard)
        Denied,       // Windows refused (AccessDenied)
        Unavailable,  // anything else went wrong
    };

    // cacheDir: where image entries are written as PNG (clip-<id>.png),
    // cleared of entries no longer in the history on each refresh.
    explicit ClipboardHistory(const QString &cacheDir, QObject *parent = nullptr);
    ~ClipboardHistory() override;

    // Async: reads the history again, then emits changed().
    void refresh();
    Status status() const;

    // Newest first. kind Clip, key "clip:<id>", target the id.
    //   text:  title the first non-empty line, trimmed, at most 200 chars;
    //          subtitle "Text · 1,204 characters" (or "1 line"/"12 lines"
    //          when shorter); icon "glyph:E8C8"; data "text" (capped at 64 KB).
    //   link:  text that is one URL: format "link", subtitle "Link", icon "glyph:E71B".
    //   image: title "Image", subtitle "1920 × 1080", icon the PNG's file URL,
    //          data "image" (PNG path), "width", "height".
    //   html / rtf with text: as text, format "html".
    //   files (StorageItems): title the first name, subtitle "3 files", icon "glyph:E8A5".
    // Every entry: data "when" (the history item's timestamp), "format".
    QList<Item> items() const;

    // Async: makes the entry the clipboard's content. Emits activated(ok).
    void activate(const QString &id);
    // Async: removes the entry from the history, then refreshes.
    void remove(const QString &id);

signals:
    void changed();
    void activated(bool ok);

private:
    struct Impl;
    Impl *d;
};
