#include "core/FilePeek.h"
#include "core/Paths.h"
#include "win/RecentFiles.h"

#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QTemporaryDir>
#include <QUrl>
#include <QtTest>

#ifdef Q_OS_WIN
#include <windows.h>
#include <objbase.h>
#include <shobjidl.h>
#endif

// A fake home folder, so "~" forms are tested without touching the real one:
//   Alpha\  beta\  Documents\  docs old\  .git\  hidden-dir\ (hidden)
//   doc.txt  Dog.png  notes2.txt  notes10.txt  readme.md  secret.txt (hidden)
class TestPaths : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;
    QString home() const { return QDir::toNativeSeparators(m_dir.path()); }
    QString at(const QString &rel) const { return home() + QLatin1Char('\\') + rel; }

    static void touch(const QString &path, const QByteArray &bytes = {})
    {
        QFile f(path);
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write(bytes);
    }
    static void hide(const QString &path)
    {
#ifdef Q_OS_WIN
        QVERIFY(SetFileAttributesW(reinterpret_cast<LPCWSTR>(path.utf16()), FILE_ATTRIBUTE_HIDDEN));
#else
        Q_UNUSED(path);
#endif
    }
    // A shortcut as Windows writes into Recent, with its time set to `when`.
    static bool makeLink(const QString &lnk, const QString &target, const QDateTime &when)
    {
        IShellLinkW *link = nullptr;
        IPersistFile *file = nullptr;
        bool ok = SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link)))
                  && SUCCEEDED(link->SetPath(reinterpret_cast<LPCWSTR>(target.utf16())))
                  && SUCCEEDED(link->QueryInterface(IID_PPV_ARGS(&file)))
                  && SUCCEEDED(file->Save(reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(lnk).utf16()), TRUE));
        if (file) file->Release();
        if (link) link->Release();
        if (!ok) return false;
        // Not QFile: Qt follows a .lnk like a symlink and would touch the target.
        HANDLE h = CreateFileW(reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(lnk).utf16()), FILE_WRITE_ATTRIBUTES,
                               FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr);
        if (h == INVALID_HANDLE_VALUE) return false;
        const qint64 ticks = when.toMSecsSinceEpoch() * 10000 + 116444736000000000LL;
        FILETIME ft{ DWORD(ticks & 0xffffffff), DWORD(ticks >> 32) };
        ok = SetFileTime(h, nullptr, nullptr, &ft);
        CloseHandle(h);
        return ok;
    }
    static QStringList titles(const QList<Item> &items)
    {
        QStringList out;
        for (const Item &i : items) out << i.title;
        return out;
    }

private slots:
    void initTestCase()
    {
        CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);   // for makeLink
        QVERIFY(m_dir.isValid());
        QDir d(m_dir.path());
        for (auto n : { "Alpha", "beta", "Documents", "docs old", ".git", "hidden-dir", "Documents/Coding" })
            QVERIFY(d.mkpath(QString::fromLatin1(n)));
        touch(at(QStringLiteral("doc.txt")), "hello\n");
        QImage img(7, 5, QImage::Format_RGB32);
        img.fill(Qt::red);
        QVERIFY(img.save(at(QStringLiteral("Dog.png"))));
        touch(at(QStringLiteral("notes2.txt")));
        touch(at(QStringLiteral("notes10.txt")));
        touch(at(QStringLiteral("readme.md")), "# Title\n\nBody\n");
        touch(at(QStringLiteral("secret.txt")));
        hide(at(QStringLiteral("secret.txt")));
        hide(at(QStringLiteral("hidden-dir")));
    }

    // parsePathQuery

    void parsesDriveRoot()
    {
        auto q = parsePathQuery(QStringLiteral("C:\\"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("C:\\"));
        QCOMPARE(q->filter, QString());
    }
    void parsesDriveLetterAloneAsRoot()
    {
        auto q = parsePathQuery(QStringLiteral("c:"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("C:\\"));
        QCOMPARE(q->filter, QString());
    }
    void parsesFolderAndFilter()
    {
        auto q = parsePathQuery(QStringLiteral("c:\\Windows\\sys"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("C:\\Windows\\"));
        QCOMPARE(q->filter, QStringLiteral("sys"));
    }
    void parsesForwardSlashes()
    {
        auto q = parsePathQuery(QStringLiteral("C:/Windows"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("C:\\"));
        QCOMPARE(q->filter, QStringLiteral("Windows"));
        q = parsePathQuery(QStringLiteral("~/Documents/"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, at(QStringLiteral("Documents\\")));
        QCOMPARE(q->filter, QString());
    }
    void parsesHome()
    {
        for (auto s : { "~", "~\\", "~/" }) {
            auto q = parsePathQuery(QString::fromLatin1(s), home());
            QVERIFY2(q, s);
            QCOMPARE(q->folder, home() + QLatin1Char('\\'));
            QCOMPARE(q->filter, QString());
        }
        auto q = parsePathQuery(QStringLiteral("~\\Doc"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, home() + QLatin1Char('\\'));
        QCOMPARE(q->filter, QStringLiteral("Doc"));
    }
    void acceptsHomeWithForwardSlashes()
    {
        auto q = parsePathQuery(QStringLiteral("~\\Documents\\Co"), m_dir.path() + QLatin1Char('/'));
        QVERIFY(q);
        QCOMPARE(q->folder, at(QStringLiteral("Documents\\")));
        QCOMPARE(q->filter, QStringLiteral("Co"));
    }
    void resolvesDotDot()
    {
        auto q = parsePathQuery(QStringLiteral("~\\Documents\\..\\Alpha\\.\\"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, at(QStringLiteral("Alpha\\")));
        q = parsePathQuery(QStringLiteral("C:\\..\\..\\Windows\\"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("C:\\Windows\\"));
    }
    void stripsQuotesAndLeadingSpaces()
    {
        auto q = parsePathQuery(QStringLiteral("  \"C:\\Windows\\\""), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("C:\\Windows\\"));
        QCOMPARE(q->filter, QString());
    }
    void missingFolderIsNotAPath()
    {
        QVERIFY(!parsePathQuery(QStringLiteral("~\\nope\\x"), home()));
        QVERIFY(!parsePathQuery(QStringLiteral("~\\doc.txt\\"), home()));   // a file, not a folder
    }
    void parsesUnc()
    {
        auto q = parsePathQuery(QStringLiteral("\\\\server\\share\\dir\\x"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("\\\\server\\share\\dir\\"));
        QCOMPARE(q->filter, QStringLiteral("x"));
        q = parsePathQuery(QStringLiteral("//server/share"), home());
        QVERIFY(q);
        QCOMPARE(q->folder, QStringLiteral("\\\\server\\share\\"));
        QCOMPARE(q->filter, QString());
    }
    void rejectsNonPaths()
    {
        for (auto s : { "", "hello", "c++", "5 km", "1/2", "/", "\\", "/usr", "\\Windows", "C:foo", "~x",
                        "~user\\x", "\\\\", "\\\\server", "\\\\server\\", "12:30", "1:2", "a:b" })
            QVERIFY2(!parsePathQuery(QString::fromLatin1(s), home()), s);
    }

    // displayPath, parentQuery, breadcrumb

    void displaysUnderHomeAsTilde()
    {
        const QString h = QStringLiteral("C:\\Users\\me");
        QCOMPARE(displayPath(QStringLiteral("C:\\Users\\me\\Documents"), h), QStringLiteral("~\\Documents"));
        QCOMPARE(displayPath(QStringLiteral("c:/users/ME/Documents/"), h), QStringLiteral("~\\Documents\\"));
        QCOMPARE(displayPath(QStringLiteral("C:\\Users\\me"), h), QStringLiteral("~"));
        QCOMPARE(displayPath(QStringLiteral("C:\\Users\\me\\"), h), QStringLiteral("~\\"));
        QCOMPARE(displayPath(QStringLiteral("C:\\Users\\me2\\x"), h), QStringLiteral("C:\\Users\\me2\\x"));
        QCOMPARE(displayPath(QStringLiteral("D:/data"), h), QStringLiteral("D:\\data"));
        QCOMPARE(displayPath(QStringLiteral("C:\\Users\\me\\x"), QStringLiteral("C:/Users/me/")), QStringLiteral("~\\x"));
    }
    void parentGoesUpOneLevel()
    {
        QCOMPARE(parentQuery(QStringLiteral("C:\\Users\\me\\")), QStringLiteral("C:\\Users\\"));
        QCOMPARE(parentQuery(QStringLiteral("C:\\Users\\")), QStringLiteral("C:\\"));
        QCOMPARE(parentQuery(QStringLiteral("~\\Documents\\")), QStringLiteral("~\\"));
        QCOMPARE(parentQuery(QStringLiteral("~/Documents/Coding/")), QStringLiteral("~/Documents/"));
        QCOMPARE(parentQuery(QStringLiteral("C:/Users/")), QStringLiteral("C:/"));
        QCOMPARE(parentQuery(QStringLiteral("\\\\server\\share\\dir\\")), QStringLiteral("\\\\server\\share\\"));
    }
    void parentKeepsRoots()
    {
        QCOMPARE(parentQuery(QStringLiteral("C:\\")), QStringLiteral("C:\\"));
        QCOMPARE(parentQuery(QStringLiteral("~\\")), QStringLiteral("~\\"));
        QCOMPARE(parentQuery(QStringLiteral("~")), QStringLiteral("~"));
        QCOMPARE(parentQuery(QStringLiteral("\\\\server\\share\\")), QStringLiteral("\\\\server\\share\\"));
    }
    void parentDropsFilter()
    {
        QCOMPARE(parentQuery(QStringLiteral("C:\\Users\\me")), QStringLiteral("C:\\Users\\"));
        QCOMPARE(parentQuery(QStringLiteral("hello")), QStringLiteral("hello"));
        QCOMPARE(parentQuery(QString()), QString());
    }
    void breadcrumbs()
    {
        const QString h = QStringLiteral("C:\\Users\\me");
        QCOMPARE(breadcrumb(QStringLiteral("C:\\Users\\me\\Documents\\Coding\\"), h),
                 (QStringList{ "~", "Documents", "Coding" }));
        QCOMPARE(breadcrumb(QStringLiteral("C:\\Users\\me\\"), h), QStringList{ "~" });
        QCOMPARE(breadcrumb(QStringLiteral("C:\\Users\\"), h), (QStringList{ "C:", "Users" }));
        QCOMPARE(breadcrumb(QStringLiteral("C:\\"), h), QStringList{ "C:" });
        QCOMPARE(breadcrumb(QStringLiteral("\\\\server\\share\\dir\\"), h),
                 (QStringList{ "\\\\server\\share", "dir" }));
    }

    // listFolder

    void listsFoldersFirstAndHidesHidden()
    {
        auto items = listFolder(*parsePathQuery(QStringLiteral("~\\"), home()), home());
        QCOMPARE(titles(items),
                 (QStringList{ ".git", "Alpha", "beta", "docs old", "Documents",
                               "doc.txt", "Dog.png", "notes2.txt", "notes10.txt", "readme.md" }));
        for (int i = 0; i < 5; ++i) QCOMPARE(items[i].kind, ItemKind::Folder);
        for (int i = 5; i < items.size(); ++i) QCOMPARE(items[i].kind, ItemKind::File);
    }
    void filterRanksStartsBeforeContains()
    {
        auto items = listFolder(*parsePathQuery(QStringLiteral("~\\do"), home()), home());
        // Folders: "docs old", "Documents" start with it. Files: doc.txt, Dog.png start; none contain only.
        QCOMPARE(titles(items), (QStringList{ "docs old", "Documents", "doc.txt", "Dog.png" }));
        items = listFolder(*parsePathQuery(QStringLiteral("~\\T"), home()), home());
        // Folders: none start with t, three contain it. Files: none start with t; the .txt ones contain it.
        QCOMPARE(titles(items), (QStringList{ ".git", "beta", "Documents", "doc.txt", "notes2.txt", "notes10.txt" }));
        items = listFolder(*parsePathQuery(QStringLiteral("~\\e"), home()), home());
        QCOMPARE(titles(items).first(), QStringLiteral("beta"));   // contains, a folder: before files
        items = listFolder(*parsePathQuery(QStringLiteral("~\\no"), home()), home());
        QCOMPARE(titles(items), (QStringList{ "notes2.txt", "notes10.txt" }));
        QVERIFY(listFolder(*parsePathQuery(QStringLiteral("~\\zzz"), home()), home()).isEmpty());
    }
    void respectsLimit()
    {
        auto items = listFolder(*parsePathQuery(QStringLiteral("~\\"), home()), home(), 3);
        QCOMPARE(titles(items), (QStringList{ ".git", "Alpha", "beta" }));
    }
    void itemFields()
    {
        auto items = listFolder(*parsePathQuery(QStringLiteral("~\\Documents\\"), home()), home());
        QCOMPARE(items.size(), 1);
        const Item &f = items[0];
        const QString abs = at(QStringLiteral("Documents\\Coding"));
        QCOMPARE(f.kind, ItemKind::Folder);
        QCOMPARE(f.key, QStringLiteral("path:") + abs);
        QCOMPARE(f.title, QStringLiteral("Coding"));
        QCOMPARE(f.subtitle, QStringLiteral("~\\Documents"));
        QCOMPARE(f.target, abs);
        QVERIFY(f.icon.startsWith(QStringLiteral("image://pocket-fileicon/")));
        QCOMPARE(QUrl::fromPercentEncoding(f.icon.mid(QStringLiteral("image://pocket-fileicon/").size()).toUtf8()), abs);
        QVERIFY(!f.icon.mid(QStringLiteral("image://pocket-fileicon/").size()).contains(QLatin1Char('\\')));
    }
    void listsDriveRoot()
    {
        auto items = listFolder(*parsePathQuery(QStringLiteral("C:\\Win"), home()), home());
        QVERIFY(!items.isEmpty());
        QCOMPARE(items[0].title.toLower(), QStringLiteral("windows"));
        QCOMPARE(items[0].target.toLower(), QStringLiteral("c:\\windows"));
        QCOMPARE(items[0].subtitle, QStringLiteral("C:\\"));
    }
    void listsShortcutsAsFiles()
    {
        // A .lnk is a file to open (the shell follows it), whatever it points
        // at, and a broken one is still shown.
        QTemporaryDir d;
        QVERIFY(QDir(d.path()).mkpath(QStringLiteral("Target")));
        const QString n = QDir::toNativeSeparators(d.path()) + QLatin1Char('\\');
        touch(n + QStringLiteral("x.txt"));
        QVERIFY(makeLink(n + QStringLiteral("To folder.lnk"), n + QStringLiteral("Target"), QDateTime::currentDateTime()));
        QVERIFY(makeLink(n + QStringLiteral("To gone.lnk"), n + QStringLiteral("x.txt"), QDateTime::currentDateTime()));
        QVERIFY(QFile::remove(n + QStringLiteral("x.txt")));
        auto items = listFolder(PathQuery{ n, QString() }, home());
        QCOMPARE(titles(items), (QStringList{ "Target", "To folder.lnk", "To gone.lnk" }));
        QCOMPARE(items[1].kind, ItemKind::File);
        QCOMPARE(items[2].kind, ItemKind::File);
    }
    void fastOnLargeFolder()
    {
        QTemporaryDir big;
        for (int i = 0; i < 10000; ++i) {
            QFile f(big.filePath(QStringLiteral("file%1.txt").arg(i)));
            QVERIFY(f.open(QIODevice::WriteOnly));
        }
        PathQuery q{ QDir::toNativeSeparators(big.path()) + QLatin1Char('\\'), QStringLiteral("9") };
        QElapsedTimer t;
        t.start();
        auto items = listFolder(q, home());
        qint64 ms = t.elapsed();
        qInfo() << "listFolder over 10000 entries:" << ms << "ms";
        QCOMPARE(items.size(), 200);
        QCOMPARE(items[0].title, QStringLiteral("file9.txt"));
        QVERIFY2(ms < 500, qPrintable(QString::number(ms)));
    }

    // peekFile

    void peekMissing()
    {
        QCOMPARE(peekFile(at(QStringLiteral("nope.txt"))).type, Peek::None);
    }
    void peekFolder()
    {
        Peek p = peekFile(home());
        QCOMPARE(p.type, Peek::Folder);
        QCOMPARE(p.childCount, 10);
        QCOMPARE(p.children.first(), QStringLiteral(".git"));
        QCOMPARE(p.children.indexOf(QStringLiteral("doc.txt")), 5);
        QVERIFY(p.modified.isValid());
    }
    void peekFolderCapsChildren()
    {
        QTemporaryDir d;
        for (int i = 0; i < 20; ++i) touch(d.filePath(QStringLiteral("f%1").arg(i, 2, 10, QLatin1Char('0'))));
        Peek p = peekFile(d.path());
        QCOMPARE(p.childCount, 20);
        QCOMPARE(p.children.size(), 12);
        QCOMPARE(p.children.first(), QStringLiteral("f00"));
    }
    void peekImage()
    {
        Peek p = peekFile(at(QStringLiteral("Dog.png")));
        QCOMPARE(p.type, Peek::Image);
        QCOMPARE(p.imageSize, QSize(7, 5));
        QVERIFY(p.size > 0);
        QVERIFY(p.modified.isValid());
    }
    void peekText()
    {
        Peek p = peekFile(at(QStringLiteral("doc.txt")));
        QCOMPARE(p.type, Peek::Text);
        QCOMPARE(p.text, QStringLiteral("hello\n"));
        QCOMPARE(p.size, 6);
    }
    void peekTextByContentNotExtension()
    {
        const QString code = at(QStringLiteral("main.weird"));
        touch(code, "int main() { return 0; }\n");
        QCOMPARE(peekFile(code).type, Peek::Text);
        const QString fake = at(QStringLiteral("binary.txt"));
        touch(fake, QByteArray("abc\0def", 7));
        QCOMPARE(peekFile(fake).type, Peek::Other);
        QFile::remove(code);
        QFile::remove(fake);
    }
    void peekDecodesUtf8Latin1AndUtf16()
    {
        const QString p = at(QStringLiteral("enc.txt"));
        touch(p, QStringLiteral("r\u00e4ksm\u00f6rg\u00e5s\n").toUtf8());
        QCOMPARE(peekFile(p).text, QStringLiteral("r\u00e4ksm\u00f6rg\u00e5s\n"));
        touch(p, QStringLiteral("r\u00e4ksm\u00f6rg\u00e5s\n").toLatin1());
        QCOMPARE(peekFile(p).text, QStringLiteral("r\u00e4ksm\u00f6rg\u00e5s\n"));
        QByteArray u16("\xff\xfe", 2);
        const QString s = QStringLiteral("h\u00e4j\r\n");
        u16.append(reinterpret_cast<const char *>(s.utf16()), s.size() * 2);
        touch(p, u16);
        Peek peek = peekFile(p);
        QCOMPARE(peek.type, Peek::Text);
        QCOMPARE(peek.text, s);
        QFile::remove(p);
    }
    void peekCutsAtLineBoundary()
    {
        const QString p = at(QStringLiteral("long.log"));
        QByteArray bytes;
        for (int i = 0; i < 100; ++i) bytes += "line " + QByteArray::number(i) + "\n";
        touch(p, bytes);
        Peek peek = peekFile(p, 50);
        QCOMPARE(peek.type, Peek::Text);
        QVERIFY(peek.text.size() <= 50);
        QVERIFY(peek.text.endsWith(QLatin1Char('\n')));
        QVERIFY(bytes.startsWith(peek.text.toLatin1()));
        QCOMPARE(peek.size, bytes.size());
        QFile::remove(p);
    }
    void peekMarkdown()
    {
        Peek p = peekFile(at(QStringLiteral("readme.md")));
        QCOMPARE(p.type, Peek::Markdown);
        QVERIFY(p.text.startsWith(QStringLiteral("# Title")));
    }
    void peekBinary()
    {
        const QString p = at(QStringLiteral("blob.bin"));
        QByteArray b;
        for (int i = 0; i < 256; ++i) b.append(char(i));
        touch(p, b);
        Peek peek = peekFile(p);
        QCOMPARE(peek.type, Peek::Other);
        QVERIFY(peek.text.isEmpty());
        QCOMPARE(peek.size, 256);
        QFile::remove(p);
    }
    void peekBrokenImageFallsBack()
    {
        const QString p = at(QStringLiteral("notreally.png"));
        touch(p, "just some words\n");
        QCOMPARE(peekFile(p).type, Peek::Text);
        QFile::remove(p);
    }

    // RecentFiles

    void recentResolvesShortcuts()
    {
        QTemporaryDir links, targets;
        QVERIFY(QDir(targets.path()).mkpath(QStringLiteral("Sub")));
        const QString t = QDir::toNativeSeparators(targets.path()) + QLatin1Char('\\');
        touch(t + QStringLiteral("a.txt"));
        touch(t + QStringLiteral("gone.txt"));
        const QDateTime now = QDateTime::currentDateTime();
        // Newest first: Sub (1 min ago), gone.txt (2), a.txt (3), a.txt again via an older link (4).
        QVERIFY(makeLink(links.filePath(QStringLiteral("Sub.lnk")), t + QStringLiteral("Sub"), now.addSecs(-60)));
        QVERIFY(makeLink(links.filePath(QStringLiteral("gone.txt.lnk")), t + QStringLiteral("gone.txt"), now.addSecs(-120)));
        QVERIFY(makeLink(links.filePath(QStringLiteral("a.txt.lnk")), t + QStringLiteral("a.txt"), now.addSecs(-180)));
        QVERIFY(makeLink(links.filePath(QStringLiteral("a copy.lnk")), t + QStringLiteral("a.txt"), now.addSecs(-240)));
        touch(links.filePath(QStringLiteral("not a link.txt")));
        QVERIFY(QFile::remove(t + QStringLiteral("gone.txt")));

        RecentFiles r(links.path());
        QSignalSpy spy(&r, &RecentFiles::changed);
        r.refresh();
        QTRY_COMPARE_WITH_TIMEOUT(spy.count(), 1, 10000);
        auto items = r.items();
        QCOMPARE(titles(items), (QStringList{ "Sub", "a.txt" }));
        QCOMPARE(items[0].kind, ItemKind::Folder);
        QCOMPARE(items[0].target, t + QStringLiteral("Sub"));
        QCOMPARE(items[1].kind, ItemKind::File);
        QCOMPARE(items[1].key, QStringLiteral("path:") + t + QStringLiteral("a.txt"));
        QVERIFY(qAbs(items[0].data.value(QStringLiteral("when")).toDateTime().secsTo(now.addSecs(-60))) <= 2);
        QVERIFY(qAbs(items[1].data.value(QStringLiteral("when")).toDateTime().secsTo(now.addSecs(-180))) <= 2);

        // Refreshing again with nothing new says nothing.
        r.refresh();
        QTest::qWait(1000);
        QCOMPARE(spy.count(), 1);

        // A new shortcut in the folder is picked up on its own.
        touch(t + QStringLiteral("b.txt"));
        QVERIFY(makeLink(links.filePath(QStringLiteral("b.txt.lnk")), t + QStringLiteral("b.txt"), QDateTime::currentDateTime()));
        QTRY_COMPARE_WITH_TIMEOUT(spy.count(), 2, 10000);
        QCOMPARE(r.items().first().title, QStringLiteral("b.txt"));
    }

    void recentRunsWithoutBlocking()
    {
        RecentFiles r;
        QSignalSpy spy(&r, &RecentFiles::changed);
        QElapsedTimer t;
        t.start();
        r.refresh();
        r.refresh();   // while one is running: queued, not a second thread
        QVERIFY2(t.elapsed() < 50, qPrintable(QString::number(t.elapsed())));
        QTRY_VERIFY_WITH_TIMEOUT(spy.count() > 0, 20000);
        const auto items = r.items();
        qInfo() << "recent items:" << items.size();
        QVERIFY(items.size() <= 200);
        QDateTime prev;
        QSet<QString> keys;
        for (const Item &i : items) {
            QVERIFY(i.kind == ItemKind::Folder || i.kind == ItemKind::File);
            QCOMPARE(i.key, QStringLiteral("path:") + i.target);
            QVERIFY2(!keys.contains(i.key.toLower()), qPrintable(i.key));
            keys.insert(i.key.toLower());
            QVERIFY(!i.title.isEmpty());
            const QDateTime when = i.data.value(QStringLiteral("when")).toDateTime();
            QVERIFY2(when.isValid(), qPrintable(i.target));
            if (prev.isValid()) QVERIFY(when <= prev);
            prev = when;
            // Network targets are kept unchecked on purpose; only local ones must exist.
            if (!i.target.startsWith(QStringLiteral("\\\\")) && GetDriveTypeW(reinterpret_cast<LPCWSTR>(i.target.left(3).utf16())) == DRIVE_FIXED)
                QVERIFY2(QFileInfo::exists(i.target), qPrintable(i.target));
        }
    }
};

QTEST_GUILESS_MAIN(TestPaths)
#include "tst_paths.moc"
