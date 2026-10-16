#pragma once

#include "core/Item.h"

#include <QList>
#include <QPair>
#include <QString>

// How well one item matches what was typed. Tiers from best to worst follow
// SPEC "Matching and ranking"; the score adds a tie-break below 1 so scores
// of different tiers never overlap and stay comparable across items.
struct Match
{
    int tier = 0;                     // 0 no match; 6 title starts with query, 5 a word starts with it,
                                      // 4 initials, 3 title contains, 2 keyword, 1 fuzzy (letters in order)
    double score = 0;                 // tier plus finer tie-breaks (shorter titles, earlier positions), comparable across items
    QList<QPair<int, int>> spans;     // matched [start, length) ranges in the title, for highlighting
};

// Case- and diacritic-insensitive. Words in the title split on spaces,
// punctuation, camelCase and letter/digit boundaries ("OneDrive",
// "Paint.NET", "Photoshop2024"). A query of several words matches at tier 5
// when every query word starts a different title word ("vis code"). Spans are
// sorted by position: one per contiguous run for tiers 6, 5 and 3, one per
// letter for initials and fuzzy, none for a keyword match.
Match matchItem(const QString &query, const Item &item);

// The same matching with the query prepared once, for matching one query
// against thousands of items on a keystroke (what the Ranker uses).
class QueryMatcher
{
public:
    explicit QueryMatcher(const QString &query);
    bool isEmpty() const { return m_q.isEmpty(); }
    Match match(const Item &item) const;

private:
    QString m_q;                        // folded, trimmed, single spaces
    QString m_letters;                  // m_q without spaces, for initials and fuzzy
    QList<QPair<int, int>> m_tokens;    // the query's words as [start, length) in m_q
};

// Lower case with accents removed, one output character per input character
// so positions in the result are positions in the original ("Café" -> "cafe").
QString foldForMatch(const QString &text);
