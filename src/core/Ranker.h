#pragma once

#include "core/History.h"
#include "core/Item.h"
#include "core/Matcher.h"
#include "core/Pins.h"

#include <QDateTime>
#include <QList>
#include <QPair>
#include <QString>
#include <optional>

struct Ranked
{
    Item item;
    Match match;
    double score = 0;   // match score + usage boost + pin boost
};

struct Results
{
    std::optional<Ranked> top;            // the top hit, also removed from its section
    QList<QPair<QString, QList<Ranked>>> sections;   // fixed order, empty ones left out, max 4 rows each:
                                          // "Apps", "Windows", "Folders and files", "Settings and system", "Web"
};

// The numbers behind the combined score. A match tier is worth 1 point, so
// these say how far usage and pins can lift an item past better matches.
namespace Ranking {

// The top hit goes to the best score only when it leads the runner-up by at
// least this much: half a match tier. Within that, the results count as a
// near tie, and the best app among the near-tied items wins (SPEC: "if
// nothing is clearly ahead, the best app wins"). An app further back than the
// margin does not win, so a lone fuzzy app match never beats two strong files.
constexpr double TopHitMargin = 0.5;

constexpr double PinBoost = 0.3;          // reorders near ties, never jumps a tier

// Frecency: 0.4 * log2(1 + frecency), at most 1.0. One launch today is +0.4,
// a handful this week reaches the cap. Enough to reorder a tier and its
// neighbour, not to lift a fuzzy match over a title match.
constexpr double FrecencyWeight = 0.4;
constexpr double FrecencyMax = 1.0;

// Same item for the same query: 2.0 * log2(1 + History::queryBoost), at most
// 4.0. One earlier pick for the exact query is +2.0, three are +4.0, so
// "te" picked as Terminal three times beats any pure match.
constexpr double QueryWeight = 2.0;
constexpr double QueryMax = 4.0;

constexpr int SectionRows = 4;

} // namespace Ranking

// "Apps", "Windows", "Folders and files", "Settings and system", "Web", or an
// empty string for Calculation and Conversion (which only appear as the top hit).
QString sectionOf(ItemKind kind);

// The usage part of the combined score (frecency plus the query boost).
double usageBoost(const History &history, const QString &query, const QString &key, const QDateTime &now);

// candidates: items to match. parsed: items from the parsers (calc, conversion, path listing, web)
// that already match by construction; a Calculation/Conversion among them is always the top hit,
// and failing that a strong Url (a weak one sits just above Web).
//
// Candidates with the same key count once (the best scoring copy), so a pin
// that is also an app shows once. Parsed path items keep the parsers' order
// above any candidate; Web is always last and gets no usage boost.
Results rank(const QString &query, const QList<Item> &candidates, const QList<Item> &parsed,
             const History &history, const Pins &pins, const QDateTime &now = QDateTime::currentDateTime());
