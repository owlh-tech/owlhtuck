#include "Matcher.h"

#include <QStringView>
#include <QVarLengthArray>
#include <algorithm>
#include <vector>

namespace {

using Starts = QVarLengthArray<int, 16>;
using Spans = QList<QPair<int, int>>;
using Tokens = QVarLengthArray<QStringView, 8>;

// Folding runs for every candidate on every keystroke, and QChar::decomposition
// allocates, so the whole Basic Multilingual Plane is folded once into a table.
const std::vector<char16_t> &foldTable()
{
    static const std::vector<char16_t> table = [] {
        std::vector<char16_t> t(0x10000);
        for (int u = 0; u < 0x10000; ++u) {
            QChar c{char16_t(u)};
            if (c.isSurrogate()) {
                t[u] = char16_t(u);
                continue;
            }
            // Follow canonical decompositions down to the base letter
            // (é -> e, ǖ -> ü -> u), so accents never stop a match.
            for (int guard = 0; guard < 4 && c.decompositionTag() == QChar::Canonical; ++guard) {
                const QString d = c.decomposition();
                if (d.isEmpty()) break;
                c = d.at(0);
            }
            // Letters with a stroke have no decomposition but read as their base.
            switch (c.unicode()) {
            case 0x00D8: case 0x00F8: c = QLatin1Char('o'); break;   // Ø ø
            case 0x0141: case 0x0142: c = QLatin1Char('l'); break;   // Ł ł
            case 0x0110: case 0x0111: c = QLatin1Char('d'); break;   // Đ đ
            default: break;
            }
            t[u] = c.toCaseFolded().unicode();
        }
        return t;
    }();
    return table;
}

// Where words begin in the original title. Case is needed for camelCase, so
// this looks at the title before folding; folding keeps positions, so the
// result applies to the folded title too.
Starts wordStarts(const QString &t)
{
    Starts starts;
    const int n = int(t.size());
    for (int i = 0; i < n; ++i) {
        const QChar c = t.at(i);
        if (!c.isLetterOrNumber()) continue;
        if (i == 0) {
            starts.append(i);
            continue;
        }
        const QChar p = t.at(i - 1);
        const bool start = !p.isLetterOrNumber()
            || (p.isLower() && c.isUpper())                                   // oneDrive
            || (p.isLetter() != c.isLetter())                                 // Photoshop2024
            || (p.isUpper() && c.isUpper() && i + 1 < n && t.at(i + 1).isLower());   // HTMLEditor
        if (start) starts.append(i);
    }
    return starts;
}

// The tie-break inside a tier, kept below 1 so tiers never overlap. Matching
// more of the title (a shorter title), matching earlier, and matching letters
// close together all count.
double fine(int matched, int titleLen, int firstPos, int window)
{
    const double coverage = titleLen > 0 ? qMin(1.0, double(matched) / titleLen) : 0;
    const double early = 1.0 / (1 + firstPos);
    const double compact = window > 0 ? qMin(1.0, double(matched) / window) : 1;
    return 0.35 * coverage + 0.3 * early + 0.3 * compact;
}

Match make(int tier, Spans spans, int titleLen)
{
    std::sort(spans.begin(), spans.end());
    int matched = 0;
    for (const auto &s : spans) matched += s.second;
    const int first = spans.isEmpty() ? 0 : spans.first().first;
    const int window = spans.isEmpty() ? 0 : spans.last().first + spans.last().second - first;
    Match m;
    m.tier = tier;
    m.score = tier + fine(matched, titleLen, first, window);
    m.spans = std::move(spans);
    return m;
}

// The query at the start of some word (not the first, which is tier 6's job
// when callers ask it to skip). Returns the position or -1.
int phraseAtWordStart(QStringView text, const Starts &starts, QStringView q, bool skipFirst)
{
    for (int s : starts) {
        if (skipFirst && s == 0) continue;
        if (text.mid(s).startsWith(q)) return s;
    }
    return -1;
}

// Every query word starts a different word of the text. Words are tried in
// order first (the natural way to type), then anywhere unused, so "code vis"
// still finds Visual Studio Code.
bool wordsAtWordStarts(QStringView text, const Starts &starts, const Tokens &tokens, Spans *spans)
{
    QVarLengthArray<bool, 16> used(starts.size());
    std::fill(used.begin(), used.end(), false);
    int next = 0;
    for (QStringView token : tokens) {
        int found = -1;
        for (int pass = 0; pass < 2 && found < 0; ++pass) {
            for (int j = pass == 0 ? next : 0; j < starts.size(); ++j) {
                if (!used[j] && text.mid(starts[j]).startsWith(token)) {
                    found = j;
                    break;
                }
            }
        }
        if (found < 0) return false;
        used[found] = true;
        next = found + 1;
        if (spans) spans->append({starts[found], int(token.size())});
    }
    return true;
}

// Query letters, in order, each the first letter of a word ("vsc").
bool initials(QStringView text, const Starts &starts, QStringView q, Spans *spans)
{
    int j = 0;
    for (QChar c : q) {
        while (j < starts.size() && text.at(starts[j]) != c) ++j;
        if (j == starts.size()) return false;
        spans->append({starts[j], 1});
        ++j;
    }
    return true;
}

// Query letters in order anywhere. Greedy from each of the first few places
// the first letter occurs, keeping the tightest run, so "vsde" lights up
// letters that read as a match rather than the first ones that happen to fit.
bool fuzzy(QStringView text, QStringView q, Spans *spans)
{
    if (q.isEmpty()) return false;
    int bestWindow = -1;
    QVarLengthArray<int, 32> best, cur;
    int tries = 0;
    for (int from = int(text.indexOf(q.at(0))); from >= 0 && tries < 8;
         from = int(text.indexOf(q.at(0), from + 1)), ++tries) {
        cur.clear();
        cur.append(from);
        int pos = from + 1;
        for (qsizetype k = 1; k < q.size(); ++k) {
            pos = int(text.indexOf(q.at(k), pos));
            if (pos < 0) break;
            cur.append(pos);
            ++pos;
        }
        if (cur.size() < q.size()) break;   // a later start cannot do better than an earlier one failing
        const int window = cur.last() - cur.first();
        if (bestWindow < 0 || window < bestWindow) {
            bestWindow = window;
            best = cur;
        }
    }
    if (bestWindow < 0) return false;
    for (int p : best) spans->append({p, 1});
    return true;
}

// Folds into a caller's buffer: titles are folded once per candidate per
// keystroke, and a stack buffer keeps that free of allocations.
using Folded = QVarLengthArray<char16_t, 128>;

QStringView foldInto(const QString &text, Folded &buf)
{
    const std::vector<char16_t> &table = foldTable();
    const qsizetype n = text.size();
    buf.resize(n);
    const char16_t *src = reinterpret_cast<const char16_t *>(text.constData());
    for (qsizetype i = 0; i < n; ++i) {
        const char16_t u = src[i];
        buf[i] = u < 0x80 ? (u >= 'A' && u <= 'Z' ? char16_t(u + 32) : u) : table[u];
    }
    return QStringView(buf.constData(), n);
}

} // namespace

QString foldForMatch(const QString &text)
{
    Folded buf;
    return foldInto(text, buf).toString();
}

QueryMatcher::QueryMatcher(const QString &query) : m_q(foldForMatch(query.simplified()))
{
    m_letters = m_q;
    m_letters.remove(QLatin1Char(' '));
    for (QStringView token : QStringView(m_q).split(QLatin1Char(' '), Qt::SkipEmptyParts))
        m_tokens.append({int(token.data() - m_q.constData()), int(token.size())});
}

Match QueryMatcher::match(const Item &item) const
{
    if (m_q.isEmpty()) return {};
    const QStringView q(m_q);
    const QStringView letters(m_letters);
    Tokens tokens;
    for (const auto &tk : m_tokens) tokens.append(q.mid(tk.first, tk.second));

    Folded buf;
    const QStringView t = foldInto(item.title, buf);
    const int n = int(t.size());
    const int len = int(q.size());

    // 6: the title starts with the query.
    if (t.startsWith(q)) return make(6, {{0, len}}, n);

    // 5: a word starts with it, as one phrase or word by word.
    const Starts starts = wordStarts(item.title);
    const int at = phraseAtWordStart(t, starts, q, true);
    if (at >= 0) return make(5, {{at, len}}, n);
    if (tokens.size() > 1) {
        Spans spans;
        if (wordsAtWordStarts(t, starts, tokens, &spans)) return make(5, std::move(spans), n);
    }

    // 4: initials. One letter is already a word start, so this needs two.
    if (letters.size() >= 2) {
        Spans spans;
        if (initials(t, starts, letters, &spans)) return make(4, std::move(spans), n);
    }

    // 3: the title contains the query.
    const int idx = int(t.indexOf(q));
    if (idx >= 0) return make(3, {{idx, len}}, n);

    // 2: a keyword word starts with the query, or every query word starts a
    // keyword word. Not "contains": descriptions are long, and a stray
    // substring in one would bury the real matches.
    for (const QString &keyword : item.keywords) {
        Folded kbuf;
        const QStringView k = foldInto(keyword, kbuf);
        if (!k.contains(tokens.isEmpty() ? q : tokens.first())) continue;   // cheap reject before splitting into words
        const Starts ks = wordStarts(keyword);
        int pos = phraseAtWordStart(k, ks, q, false);
        if (pos < 0 && tokens.size() > 1) {
            if (wordsAtWordStarts(k, ks, tokens, nullptr)) pos = int(k.size());
        }
        if (pos >= 0) {
            Match m;
            m.tier = 2;
            m.score = 2 + fine(len, int(k.size()), pos, 0);
            return m;
        }
    }

    // 1: the letters appear in order.
    Spans spans;
    if (fuzzy(t, letters, &spans)) return make(1, std::move(spans), n);
    return {};
}

Match matchItem(const QString &query, const Item &item)
{
    return QueryMatcher(query).match(item);
}
