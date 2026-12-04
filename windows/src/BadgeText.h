#pragma once

#include <QRegularExpression>
#include <QString>

// What the taskbar's buttons say, read as text (TaskbarBadges.h). Pure, so
// tests/tst_badges.cpp can pin it.
namespace BadgeText {

// The count an app's overlay icon describes (the button's HelpText, which
// is ITaskbarList3::SetOverlayIcon's description): the first run of digits,
// "99+" above 99. "" for none: no digits ("Inga objekt", "No items",
// "Away"), or a count of 0.
inline QString count(const QString &helpText)
{
    static const QRegularExpression digits(QStringLiteral("[0-9]+"));
    const QRegularExpressionMatch m = digits.match(helpText);
    if (!m.hasMatch()) return {};
    QString n = m.captured(0);
    while (n.startsWith(QLatin1Char('0'))) n.remove(0, 1);
    if (n.isEmpty()) return {};
    if (n.size() > 2) return QStringLiteral("99+");
    return n;
}

// The app a button stands for, by its Name: the app and its window count
// in the user's language ("Microsoft Teams - 1 aktivt fönster", "Notepad -
// 2 running windows"), the count left out. A pinned button with no window
// has the name alone.
inline QString app(const QString &name)
{
    static const QRegularExpression tail(QStringLiteral("\\s+[-\u2013]\\s+[0-9]+\\s+\\S.*$"));
    QString n = name;
    n.remove(tail);
    return n.trimmed();
}

// The AppUserModelID a button's AutomationId carries ("Appid: MSTeams_...!MSTeams").
// Anything else is taken as it is.
inline QString appId(const QString &automationId)
{
    static const QLatin1String prefix("Appid:");
    QString s = automationId;
    if (s.startsWith(prefix, Qt::CaseInsensitive)) s = s.mid(prefix.size());
    return s.trimmed();
}

} // namespace BadgeText
