#include "../src/UpdateCheck.h"

#include <QJsonArray>
#include <QJsonObject>
#include <QTest>

// UpdateCheck: which release the update check offers, and how versions
// compare. GitHub's answer made up, as GET /repos/{owner}/{repo}/releases
// gives it (newest first, by date).
class TestUpdates : public QObject
{
    Q_OBJECT

    static QJsonObject release(const QString &tag, const QStringList &assets,
                               bool prerelease = false, bool draft = false)
    {
        QJsonArray a;
        for (const QString &n : assets) a.append(QJsonObject{ { "name", n } });
        return QJsonObject{ { "tag_name", tag }, { "html_url", "https://example/" + tag },
                            { "prerelease", prerelease }, { "draft", draft }, { "assets", a } };
    }
    static QString newest(const QJsonArray &r)
    {
        const auto n = UpdateCheck::newestWindows(r);
        return n ? n->version : QString();
    }

private slots:
    // ── Versions ────────────────────────────────────────────────────────

    void versions_compare_by_number_not_by_text()
    {
        QCOMPARE(UpdateCheck::compare("0.1.9", "0.2.0"), -1);
        QCOMPARE(UpdateCheck::compare("0.2.0", "0.1.9"), 1);
        QCOMPARE(UpdateCheck::compare("0.1.10", "0.1.9"), 1);
        QCOMPARE(UpdateCheck::compare("1.0.0", "0.9.9"), 1);
    }

    void a_leading_v_and_a_missing_part_change_nothing()
    {
        QCOMPARE(UpdateCheck::compare("v0.2.0", "0.2.0"), 0);
        QCOMPARE(UpdateCheck::compare("0.2", "0.2.0"), 0);
    }

    void a_beta_comes_before_its_release()
    {
        QCOMPARE(UpdateCheck::compare("0.2.0-beta", "0.2.0"), -1);
        QCOMPARE(UpdateCheck::compare("0.2.0-beta", "0.1.9"), 1);
    }

    // ── Which release ───────────────────────────────────────────────────

    void the_installer_is_known_by_its_name()
    {
        QVERIFY(UpdateCheck::isSetupExe("OwlhTuck-Setup.exe"));
        QVERIFY(UpdateCheck::isSetupExe("OwlhTuck-Setup-0.1.4.exe"));
        QVERIFY(!UpdateCheck::isSetupExe("OwlhTuck-mac.dmg"));
        QVERIFY(!UpdateCheck::isSetupExe("OwlhTuck-Setup.exe.sha256"));
    }

    // 0.1.5 was macOS only: a Windows build is offered 0.1.4, not 0.1.5.
    void a_release_without_a_windows_installer_is_skipped()
    {
        const QJsonArray r{ release("v0.1.5", { "OwlhTuck-mac.dmg" }),
                            release("v0.1.4", { "OwlhTuck-mac.dmg", "OwlhTuck-Setup.exe", "OwlhTuck-Setup-0.1.4.exe" }),
                            release("v0.1.3", { "OwlhTuck-Setup.exe" }) };
        QCOMPARE(newest(r), QString("0.1.4"));
        QCOMPARE(UpdateCheck::newestWindows(r)->url, QString("https://example/v0.1.4"));
    }

    void a_beta_and_a_draft_are_never_offered()
    {
        const QJsonArray r{ release("v0.3.0", { "OwlhTuck-Setup.exe" }, false, true),
                            release("v0.2.0-beta", { "OwlhTuck-Setup.exe" }, true),
                            release("v0.2.0-rc1", { "OwlhTuck-Setup.exe" }, false),
                            release("v0.1.4", { "OwlhTuck-Setup.exe" }) };
        QCOMPARE(newest(r), QString("0.1.4"));
    }

    // Every release up to 0.1.5 went out marked as a prerelease: the flag
    // alone does not make a beta.
    void the_prerelease_flag_alone_is_not_a_beta()
    {
        const QJsonArray r{ release("v0.1.5", { "OwlhTuck-mac.dmg" }, true),
                            release("v0.1.4", { "OwlhTuck-mac.dmg", "OwlhTuck-Setup.exe" }, true),
                            release("v0.1.3", { "OwlhTuck-Setup.exe" }, true) };
        QCOMPARE(newest(r), QString("0.1.4"));
    }

    // GitHub sorts by date; a fix to an older line published later must not
    // hide the newest version.
    void the_newest_is_by_version_not_by_order()
    {
        const QJsonArray r{ release("v0.1.6", { "OwlhTuck-Setup.exe" }),
                            release("v0.2.0", { "OwlhTuck-Setup.exe" }) };
        QCOMPARE(newest(r), QString("0.2.0"));
    }

    void nothing_to_offer_is_said_so()
    {
        QVERIFY(!UpdateCheck::newestWindows(QJsonArray{}));
        QVERIFY(!UpdateCheck::newestWindows(QJsonArray{ release("v0.1.5", { "OwlhTuck-mac.dmg" }) }));
    }

    // The ticket's own check: 0.1.9 is offered 0.2.0, 0.2.0 is up to date.
    void a_0_1_9_build_is_offered_0_2_0()
    {
        const QJsonArray r{ release("v0.2.0", { "OwlhTuck-Setup.exe" }) };
        QCOMPARE(UpdateCheck::compare(newest(r), "0.1.9"), 1);
        QCOMPARE(UpdateCheck::compare(newest(r), "0.2.0"), 0);
    }
};

QTEST_APPLESS_MAIN(TestUpdates)
#include "tst_updates.moc"
