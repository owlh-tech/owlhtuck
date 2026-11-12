#pragma once

#include "core/Item.h"
#include "ui/ItemModel.h"

#include <QColor>
#include <QObject>
#include <QRect>
#include <QTimer>
#include <QVariantMap>
#include <optional>
#include <windows.h>

class Apps;
class ClipboardHistory;
class DwmThumb;
class Favicons;
class History;
class HotkeyWin;
namespace Instance { class CommandWindow; }
class ItemModel;
class PageTitles;
class Pins;
class PreviewHost;
class QAbstractNativeEventFilter;
class QQmlEngine;
class QQuickWindow;
class RatesFeed;
class RecentFiles;
class Settings;

// What a host can do for Pocket. Standalone: no host, these actions are hidden.
struct PocketHost
{
    virtual ~PocketHost() = default;
    virtual void showWindow(HWND) = 0;            // bring to the stage
    virtual void stashWindow(HWND, bool left) = 0;
    // Whether stashing can happen right now (wintuck's stash mode is on);
    // Pocket offers Stash left / right only then.
    virtual bool canStash() const { return true; }
    // Which monitor an opening Pocket goes to. `asked` is what the opener
    // named (a host's Start button: that rail's monitor; the hotkey or a
    // command: null, the primary). A host with a setting of its own for
    // this answers differently; null is the primary.
    virtual HMONITOR monitorFor(HMONITOR asked) { return asked; }
};

// Pocket itself: the window, its hotkey, its settings, every source, the
// ranking and what opening does. The standalone app and a host (wintuck)
// both create one of these from the library; the window's QML sees it as its
// `pocket` property. The creator owns it, and the engine must outlive it.
//
// QML names a list by string: "results", "pins", "recent", "apps".
class Pocket : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool open READ isOpen NOTIFY openChanged)
    Q_PROPERTY(qreal scale READ scale NOTIFY placed)
    // The work area of the monitor Pocket opens on (the primary unless a
    // host said otherwise), physical px; `scale` is that monitor's.
    Q_PROPERTY(QRect area READ area NOTIFY placed)
    // Windows mode (the taskbar's and Start's), and the accent shade Fluent
    // uses in it: Pocket's colours follow both.
    Q_PROPERTY(bool light READ light NOTIFY placed)
    Q_PROPERTY(QColor accent READ accent NOTIFY placed)
    Q_PROPERTY(bool transparency READ transparency NOTIFY placed)
    Q_PROPERTY(bool motion READ motion NOTIFY placed)
    Q_PROPERTY(QString hotkeyText READ hotkeyText NOTIFY hotkeyChanged)
    Q_PROPERTY(bool hosted READ hosted CONSTANT)
    // POCKET_PASSIVE=1: opens without taking the focus (for screenshots
    // while someone else is typing); it then closes only by command.
    Q_PROPERTY(bool passive READ passive CONSTANT)
    // False from the moment Pocket opens until the mouse moves, clicks or
    // scrolls: the pointer is hidden and nothing shows hover meanwhile.
    Q_PROPERTY(bool pointerAwake READ pointerAwake NOTIFY pointerAwakeChanged)

    Q_PROPERTY(QObject *results READ results CONSTANT)
    Q_PROPERTY(QObject *pins READ pins CONSTANT)
    Q_PROPERTY(QObject *recent READ recent CONSTANT)
    Q_PROPERTY(QObject *apps READ apps CONSTANT)
    Q_PROPERTY(bool browsing READ browsing NOTIFY resultsChanged)          // the query is a path
    // What the box is showing: "" (search), "emoji" ("e " and a name) or
    // "clip" (":" and a filter: Windows' clipboard history).
    Q_PROPERTY(QString mode READ mode NOTIFY resultsChanged)
    // Said in place of the results when there are none ("Nothing copied yet").
    Q_PROPERTY(QString note READ note NOTIFY resultsChanged)
    Q_PROPERTY(QStringList breadcrumb READ breadcrumb NOTIFY resultsChanged)
    // The row to select after new results: the top hit, or after a refresh
    // in the background, the row that was selected before.
    Q_PROPERTY(int selectIndex READ selectIndex NOTIFY resultsChanged)
    Q_PROPERTY(QVariantMap profile READ profile NOTIFY profileChanged)
    Q_PROPERTY(QVariantMap stats READ stats NOTIFY statsChanged)
    Q_PROPERTY(QVariantMap preview READ preview NOTIFY previewChanged)
    Q_PROPERTY(QVariantMap confirming READ confirming NOTIFY confirmingChanged)  // a system command asking first

public:
    explicit Pocket(QQmlEngine *engine, PocketHost *host = nullptr);
    ~Pocket() override;

    // Opens on the primary (the hotkey, a command), or where the host's
    // monitorFor says; closes if open.
    Q_INVOKABLE void toggle();
    // Opens on that monitor (a host's Start button on that monitor's rail;
    // null or gone: the primary), or where the host's monitorFor says;
    // closes if open.
    void toggleOn(HMONITOR monitor);
    Q_INVOKABLE void show();
    Q_INVOKABLE void hide();
    // Opens with this in the search box.
    Q_INVOKABLE void showQuery(const QString &query);
    // A command line from another process: toggle | show | hide | search <text>.
    void command(const QString &line);

    // Overrides the settings file's hotkey (a host passes its own setting
    // through). An empty spec goes back to the settings file's.
    void setHotkey(const QString &spec);
    // A host's own switch for motion, on top of Windows' animation setting.
    void setMotion(bool on);
    // Draws in this mode rather than Windows' (pocket-bench's
    // POCKET_BENCH_LIGHT); nullopt follows Windows again.
    void forceLight(std::optional<bool> light);

    Settings *settings() const { return m_settings; }
    static QString settingsDir();   // %APPDATA%\pocket
    static QString stateDir();      // %LOCALAPPDATA%\pocket

    // ── For the QML ──────────────────────────────────────────────────
    // keep: a refresh in the background, not a keystroke; the selection
    // stays on the same item if it is still there.
    Q_INVOKABLE void search(const QString &query, bool keep = false);
    // The selection moved: the preview pane follows (pane rect in window px).
    Q_INVOKABLE void select(const QString &list, int index);
    Q_INVOKABLE void setPreviewRect(int x, int y, int w, int h);
    Q_INVOKABLE QVariantList actions(const QString &list, int index) const;
    // Tab: the actions for the item at index, which is remembered, so a
    // list refreshed meanwhile can't turn them onto another item.
    Q_INVOKABLE QVariantList beginActions(const QString &list, int index);
    Q_INVOKABLE void runAction(const QString &actionId);
    // Runs an action (the default when id is empty). Opening closes Pocket.
    Q_INVOKABLE void run(const QString &list, int index, const QString &actionId = QString());
    // A system command by name (the start page's power menu); asks first
    // when the command does.
    Q_INVOKABLE void runSystem(const QString &name);
    Q_INVOKABLE void confirm();          // the asked-for system command: go ahead
    Q_INVOKABLE void cancelConfirm();
    // The query that browses the folder at index ("" if it isn't a folder).
    Q_INVOKABLE QString browseQuery(const QString &list, int index) const;
    Q_INVOKABLE QString parentQuery(const QString &query) const;
    // Ctrl+C with nothing selected in the box: the top hit's result or path.
    Q_INVOKABLE bool copyTopHit();
    Q_INVOKABLE void refreshStats();
    // The tile at index on the start page gets a name of the user's own;
    // "" goes back to its own name, which pinOwnTitle() gives.
    Q_INVOKABLE void renamePin(int index, const QString &name);
    Q_INVOKABLE QString pinOwnTitle(int index) const;

    bool isOpen() const { return m_open; }
    qreal scale() const { return m_scale; }
    QRect area() const { return m_area; }
    bool light() const { return m_light; }
    QColor accent() const { return m_accent; }
    bool transparency() const { return m_transparency; }
    bool motion() const { return m_motion && m_hostMotion; }
    QString hotkeyText() const { return m_hotkeyText; }
    bool hosted() const { return m_host != nullptr; }
    bool passive() const { return m_passive; }
    bool pointerAwake() const { return m_pointerAwake; }
    QObject *results() const;
    QObject *pins() const;
    QObject *recent() const;
    QObject *apps() const;
    bool browsing() const { return m_browsing; }
    QString mode() const { return m_mode; }
    QString note() const { return m_note; }
    QStringList breadcrumb() const { return m_breadcrumb; }
    int selectIndex() const { return m_selectIndex; }
    QVariantMap profile() const { return m_profile; }
    QVariantMap stats() const { return m_stats; }
    QVariantMap preview() const { return m_preview; }
    QVariantMap confirming() const { return m_confirming; }

signals:
    void openChanged();
    void queryRequested(const QString &query);
    void pointerAwakeChanged();
    void placed();
    void hotkeyChanged();
    void resultsChanged();
    void profileChanged();
    void statsChanged();
    void previewChanged();
    void confirmingChanged();

private:
    void applyHotkey();
    bool eventFilter(QObject *watched, QEvent *event) override;
    void setPointerAwake(bool awake);
    void showOn(HMONITOR monitor);
    void place();
    void themeChanged();
    void rebuildStart();
    void seedPins();
    void refreshWindows();
    void refreshProfile();
    QList<Item> candidates() const;
    QList<ItemModel::Row> rankRows(const QString &query) const;
    QList<ItemModel::Row> emojiRows(const QString &filter) const;
    QList<ItemModel::Row> clipRows(const QString &filter);
    Item withFavicon(Item item) const;
    void fetchSite(const Item &item);    // a pinned site's icon and, once, its page title   // a Url's cached site icon in place of the globe
    void applyResults(const QList<ItemModel::Row> &rows, bool browsing, const QStringList &crumbs, bool keep,
                      const QString &mode = QString(), const QString &note = QString());
    ItemModel *model(const QString &list) const;
    const Item *itemAt(const QString &list, int index) const;
    bool runItem(const Item &item, const QString &actionId);
    void record(const Item &item);
    void showPreviewFor(const Item &item);
    void hideNativePreviews();

    QQmlEngine *m_engine;
    PocketHost *m_host;
    Settings *m_settings;
    HotkeyWin *m_hotkey;
    History *m_history;
    bool m_seedPins;
    Pins *m_pinStore;
    Apps *m_appIndex;
    RecentFiles *m_recentFiles;
    RatesFeed *m_rates;
    Favicons *m_favicons;
    PageTitles *m_titles;
    ClipboardHistory *m_clips;
    ItemModel *m_results;
    ItemModel *m_pins;
    ItemModel *m_recent;
    ItemModel *m_apps;
    QList<Item> m_windows;          // read at every open
    QList<Item> m_settingsPages;
    QList<Item> m_systemCommands;
    QQuickWindow *m_window = nullptr;
    Instance::CommandWindow *m_commands = nullptr;   // hosted only: where pocket.exe forwards to
    DwmThumb *m_thumb = nullptr;
    PreviewHost *m_handler = nullptr;
    QTimer m_statsTimer;
    QTimer m_handlerDelay;          // a preview handler loads only once the selection rests
    QTimer m_themeDelay;            // one repaint for a burst of theme messages
    QAbstractNativeEventFilter *m_themeWatch = nullptr;
    QString m_handlerPath;

    QString m_query;
    quint64 m_generation = 0;       // the newest search; older answers from workers are dropped
    int m_selectIndex = -1;
    Item m_actionItem;
    QString m_hotkeyOverride;
    QString m_hotkeyText;
    bool m_open = false;
    bool m_browsing = false;
    QString m_mode;
    QString m_note;
    QStringList m_breadcrumb;
    QVariantMap m_profile;
    QVariantMap m_stats;
    QVariantMap m_preview;
    QString m_previewKey;
    QRect m_previewRect;
    QVariantMap m_confirming;
    Item m_confirmItem;
    HMONITOR m_monitor = nullptr;   // where it opened last (null: the primary); place() keeps to it
    qreal m_scale = 1.0;
    QRect m_area;
    bool m_light = false;
    std::optional<bool> m_forcedLight;
    QColor m_accent;
    bool m_transparency = true;
    bool m_motion = true;
    bool m_hostMotion = true;
    bool m_pointerAwake = true;
    QPoint m_pointerAt;             // where it rested when Pocket opened
    bool m_passive = qEnvironmentVariableIntValue("POCKET_PASSIVE") != 0;
};
