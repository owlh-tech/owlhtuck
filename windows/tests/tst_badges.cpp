// BadgeText: what the taskbar's buttons say, read as text.
#include "../src/BadgeText.h"

#include <QtTest>

class TestBadges : public QObject
{
    Q_OBJECT

private slots:
    // Teams, as seen live: the overlay's description carries the count.
    void a_count_is_the_first_number()
    {
        QCOMPARE(BadgeText::count(QStringLiteral("1 objekt, status Tillg\u00e4nglig")), QStringLiteral("1"));
        QCOMPARE(BadgeText::count(QStringLiteral("12 items, status Available")), QStringLiteral("12"));
        QCOMPARE(BadgeText::count(QStringLiteral("Unread: 7 (2 mentions)")), QStringLiteral("7"));
    }
    void no_number_or_zero_is_no_badge()
    {
        QCOMPARE(BadgeText::count(QStringLiteral("Inga objekt, status Tillg\u00e4nglig")), QString());
        QCOMPARE(BadgeText::count(QStringLiteral("No items")), QString());
        QCOMPARE(BadgeText::count(QString()), QString());
        QCOMPARE(BadgeText::count(QStringLiteral("0 items")), QString());
        QCOMPARE(BadgeText::count(QStringLiteral("000 items")), QString());
    }
    void above_99_is_99_plus()
    {
        QCOMPARE(BadgeText::count(QStringLiteral("99 items")), QStringLiteral("99"));
        QCOMPARE(BadgeText::count(QStringLiteral("100 items")), QStringLiteral("99+"));
        QCOMPARE(BadgeText::count(QStringLiteral("123456789012345 items")), QStringLiteral("99+"));
        QCOMPARE(BadgeText::count(QStringLiteral("007 items")), QStringLiteral("7"));
    }

    // The name without its window count, in any language.
    void the_app_is_the_name_without_its_window_count()
    {
        QCOMPARE(BadgeText::app(QStringLiteral("Microsoft Teams - 1 aktivt f\u00f6nster")), QStringLiteral("Microsoft Teams"));
        QCOMPARE(BadgeText::app(QStringLiteral("notes - 2 aktiva f\u00f6nster")), QStringLiteral("notes"));
        QCOMPARE(BadgeText::app(QStringLiteral("Outlook (classic) - 1 running window")), QStringLiteral("Outlook (classic)"));
        QCOMPARE(BadgeText::app(QStringLiteral("Notepad")), QStringLiteral("Notepad"));
        // A dash inside the name stays.
        QCOMPARE(BadgeText::app(QStringLiteral("Visual Studio Code - Insiders - 3 running windows")),
                 QStringLiteral("Visual Studio Code - Insiders"));
        QCOMPARE(BadgeText::app(QStringLiteral("Anslutning till fj\u00e4rrskrivbord - 1 aktivt f\u00f6nster")),
                 QStringLiteral("Anslutning till fj\u00e4rrskrivbord"));
    }

    void the_app_id_follows_its_prefix()
    {
        QCOMPARE(BadgeText::appId(QStringLiteral("Appid: MSTeams_8wekyb3d8bbwe!MSTeams")), QStringLiteral("MSTeams_8wekyb3d8bbwe!MSTeams"));
        QCOMPARE(BadgeText::appId(QStringLiteral("Appid: Microsoft.Office.OUTLOOK.EXE.15")), QStringLiteral("Microsoft.Office.OUTLOOK.EXE.15"));
        QCOMPARE(BadgeText::appId(QStringLiteral("SomethingElse")), QStringLiteral("SomethingElse"));
    }
};

QTEST_APPLESS_MAIN(TestBadges)
#include "tst_badges.moc"
