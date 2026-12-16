#include "Ranker.h"

#include <QCoreApplication>
#include <QHash>
#include <QSet>
#include <algorithm>
#include <cmath>
#include <vector>

namespace {

// The section headings, in their fixed order. Translated each time results
// are ranked, so a change of language shows on the next query.
const char *const kSectionNames[5] = {
    QT_TRANSLATE_NOOP("Pocket", "Apps"),
    QT_TRANSLATE_NOOP("Pocket", "Windows"),
    QT_TRANSLATE_NOOP("Pocket", "Folders and files"),
    QT_TRANSLATE_NOOP("Pocket", "Settings and system"),
    QT_TRANSLATE_NOOP("Pocket", "Web"),
};

QString sectionName(int index)
{
    return QCoreApplication::translate("Pocket", kSectionNames[index]);
}

int sectionIndex(ItemKind kind)
{
    switch (kind) {
    case ItemKind::App: return 0;
    case ItemKind::Window: return 1;
    case ItemKind::Folder:
    case ItemKind::File: return 2;
    case ItemKind::Setting:
    case ItemKind::System: return 3;
    case ItemKind::Web:
    case ItemKind::Url: return 4;
    case ItemKind::Calculation:
    case ItemKind::Conversion:
    case ItemKind::Emoji:   // the picker ranks its own
    case ItemKind::Clip: return -1;
    }
    return -1;
}

// Parsed path items rank above any candidate and keep the order the parser
// gave them (folders first, names starting with the filter first): they are
// what the query asked for by its shape. The best a candidate can reach is a
// tier 6 match with every boost (about 12.3), so this sits well above it.
constexpr double kParsedBase = 20.0;
// Web is always last, below every real match, and only becomes the top hit
// when nothing else matched at all.
constexpr double kWebScore = -1.0;
// A typed address that may be a file name ("readme.md", a weak Url) sits just
// above the web search: below every real match, the top hit only when nothing
// else matched. A strong one is the top hit instead, like a calculation.
constexpr double kWeakUrlScore = -0.5;

bool isStrongUrl(const Item &item)
{
    return item.kind == ItemKind::Url && item.data.value(QStringLiteral("strong")).toBool();
}

} // namespace

QString sectionOf(ItemKind kind)
{
    const int s = sectionIndex(kind);
    return s >= 0 ? sectionName(s) : QString();
}

double usageBoost(const History &history, const QString &query, const QString &key, const QDateTime &now)
{
    const double frec = history.frecency(key, now);
    const double picked = history.queryBoost(query, key);
    double boost = 0;
    if (frec > 0) boost += qMin(Ranking::FrecencyMax, Ranking::FrecencyWeight * std::log2(1 + frec));
    if (picked > 0) boost += qMin(Ranking::QueryMax, Ranking::QueryWeight * std::log2(1 + picked));
    return boost;
}

Results rank(const QString &query, const QList<Item> &candidates, const QList<Item> &parsed,
             const History &history, const Pins &pins, const QDateTime &now)
{
    // Hits point at the caller's items; only the few rows that are returned
    // get copied into Ranked, which keeps a keystroke over thousands of
    // candidates cheap.
    struct Hit
    {
        const Item *item;
        Match match;
        double score;
    };
    std::vector<Hit> hits;
    hits.reserve(size_t(candidates.size() + parsed.size()));
    QHash<QString, size_t> byKey;   // index into hits, so a key shows once

    // A parser's copy of an item (a folder in a path listing) wins over the
    // same item from a candidate list. Not for a weak Url: a pinned or
    // opened copy of that address ranks on its own merits, which beats the
    // weak placing.
    QSet<QString> parsedKeys;
    for (const Item &item : parsed)
        if (item.kind != ItemKind::Url || isStrongUrl(item)) parsedKeys.insert(item.key);

    Results results;
    const QueryMatcher matcher(query);
    if (!matcher.isEmpty()) {
        for (const Item &item : candidates) {
            if (sectionIndex(item.kind) < 0) continue;   // calculations only come from the parsers
            Match m = matcher.match(item);
            if (m.tier == 0) continue;
            if (!parsedKeys.isEmpty() && parsedKeys.contains(item.key)) continue;
            double score = m.score;
            if (item.kind == ItemKind::Web) {
                score = kWebScore;
            } else {
                score += usageBoost(history, query, item.key, now);
                if (pins.contains(item.key)) score += Ranking::PinBoost;
            }
            auto seen = byKey.constFind(item.key);
            if (seen != byKey.constEnd()) {
                if (hits[*seen].score < score) hits[*seen] = Hit{&item, std::move(m), score};
                continue;
            }
            byKey.insert(item.key, hits.size());
            hits.push_back(Hit{&item, std::move(m), score});
        }
    }

    auto parsedMatch = [&](const Item &item) {
        Match m = matcher.match(item);
        if (m.tier == 0) m = Match{6, 6.0, {}};   // matches by construction ("C:\" never matches a name)
        return m;
    };
    const Item *strongUrl = nullptr;
    const qsizetype n = parsed.size();
    for (qsizetype i = 0; i < n; ++i) {
        const Item &item = parsed[i];
        if (item.kind == ItemKind::Calculation || item.kind == ItemKind::Conversion) {
            // The first one wins; the others never show (only the top hit shows these).
            if (!results.top) results.top = Ranked{item, Match{6, 6.0, {}}, 100.0};
            continue;
        }
        if (isStrongUrl(item) && !strongUrl) {
            strongUrl = &item;   // placed below, once it is known whether a calculation took the top
            continue;
        }
        double score = kParsedBase + 0.9 * double(n - i) / double(n);
        if (item.kind == ItemKind::Web) score = kWebScore;
        if (item.kind == ItemKind::Url) {
            if (byKey.contains(item.key)) continue;   // a pinned or opened copy matched and ranks higher
            score = kWeakUrlScore;
        }
        hits.push_back(Hit{&item, parsedMatch(item), score});
    }
    // A strong address is the top hit, unless a calculation or conversion
    // took it; then it waits in the Web section like a weak one.
    if (strongUrl) {
        if (!results.top) results.top = Ranked{*strongUrl, parsedMatch(*strongUrl), 100.0};
        else hits.push_back(Hit{strongUrl, parsedMatch(*strongUrl), kWeakUrlScore});
    }

    std::stable_sort(hits.begin(), hits.end(), [](const Hit &a, const Hit &b) { return a.score > b.score; });
    auto ranked = [&](size_t i) { return Ranked{*hits[i].item, hits[i].match, hits[i].score}; };

    // The top hit, unless a calculation or conversion already took it.
    size_t topIndex = size_t(-1);
    if (!results.top && !hits.empty()) {
        topIndex = 0;
        const double best = hits[0].score;
        const bool clearlyAhead = hits.size() == 1 || best - hits[1].score >= Ranking::TopHitMargin;
        if (!clearlyAhead && hits[0].item->kind != ItemKind::App) {
            // A near tie: the best app among the near-tied items wins.
            for (size_t i = 1; i < hits.size() && best - hits[i].score < Ranking::TopHitMargin; ++i) {
                if (hits[i].item->kind == ItemKind::App) {
                    topIndex = i;
                    break;
                }
            }
        }
        results.top = ranked(topIndex);
    }

    // Sections in their fixed order, best first, the top hit left out.
    QList<Ranked> buckets[5];
    for (size_t i = 0; i < hits.size(); ++i) {
        if (i == topIndex) continue;
        const int s = sectionIndex(hits[i].item->kind);
        if (s >= 0 && buckets[s].size() < Ranking::SectionRows) buckets[s].append(ranked(i));
    }
    for (int s = 0; s < 5; ++s)
        if (!buckets[s].isEmpty()) results.sections.append({sectionName(s), buckets[s]});
    return results;
}
