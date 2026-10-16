#include "Emoji.h"

#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStringView>

#include <algorithm>

// The resource lives in pocket-core, a static library. Qt 6 links the
// resource's object file into every consumer, so it registers itself, but
// asking for it by name as well costs nothing and turns a resource that was
// dropped somewhere into a link error instead of an empty picker.
static void initEmojiResource()
{
    Q_INIT_RESOURCE(emoji);
}

namespace {

struct Data
{
    QList<Emoji> list;
    QStringList groups;

    // Search runs on every keystroke over the whole list, so the folded
    // forms are made once: the name, its words, and the keywords together
    // with their words (a keyword can be a phrase: "thumbs up").
    QStringList names;
    QList<QStringList> nameWords;
    QList<QStringList> keywordWords;
};

// Lower case without accents, so "pinata" finds the pinata and "Cafe" the
// cafe, the way the main matcher treats titles.
QString fold(const QString &s)
{
    const QString d = s.normalized(QString::NormalizationForm_D);
    QString out;
    out.reserve(d.size());
    for (const QChar c : d) {
        if (c.category() == QChar::Mark_NonSpacing) continue;
        out.append(c);
    }
    return out.toCaseFolded();
}

// Names carry punctuation ("flag: Sweden", "keycap: #"), which should not
// stop "sweden" from being a word of the name. Only separators split, so a
// word made of a symbol ("#", "+1") is still a word.
bool isSeparator(QChar c)
{
    return c.isSpace() || c == u':' || c == u',' || c == u'(' || c == u')'
        || c == u'"' || c == QChar(0x201C) || c == QChar(0x201D);
}

QStringList splitWords(const QString &s)
{
    QStringList out;
    int start = -1;
    const int n = int(s.size());
    for (int i = 0; i <= n; ++i) {
        const bool sep = i == n || isSeparator(s.at(i));
        if (!sep && start < 0) {
            start = i;
        } else if (sep && start >= 0) {
            out.append(s.mid(start, i - start));
            start = -1;
        }
    }
    return out;
}

Data load()
{
    initEmojiResource();
    Data d;
    QFile f(QStringLiteral(":/pocket/emoji.json"));
    if (!f.open(QIODevice::ReadOnly)) {
        qWarning("Emoji: the resource :/pocket/emoji.json is missing");
        return d;
    }
    const QJsonObject root = QJsonDocument::fromJson(f.readAll()).object();
    for (const QJsonValue &g : root.value(QLatin1String("groups")).toArray())
        d.groups.append(g.toString());

    const QJsonArray rows = root.value(QLatin1String("emoji")).toArray();
    d.list.reserve(rows.size());
    for (const QJsonValue &v : rows) {
        const QJsonArray row = v.toArray();
        const int group = row.at(2).toInt(-1);
        Emoji e;
        e.text = row.at(0).toString();
        e.name = row.at(1).toString();
        if (e.text.isEmpty() || e.name.isEmpty() || group < 0 || group >= d.groups.size())
            continue;
        e.group = d.groups.at(group);
        for (const QJsonValue &k : row.at(3).toArray())
            e.keywords.append(k.toString());

        const QString name = fold(e.name);
        QStringList keys;
        for (const QString &k : std::as_const(e.keywords)) {
            const QString fk = fold(k);
            keys.append(fk);
            const QStringList parts = splitWords(fk);
            if (parts.size() > 1) keys.append(parts);
        }
        d.names.append(name);
        d.nameWords.append(splitWords(name));
        d.keywordWords.append(keys);
        d.list.append(std::move(e));
    }
    return d;
}

const Data &data()
{
    static const Data d = load();
    return d;
}

bool anyStartsWith(const QStringList &words, QStringView w)
{
    for (const QString &x : words)
        if (x.startsWith(w)) return true;
    return false;
}

} // namespace

const QList<Emoji> &emojiList()
{
    return data().list;
}

QStringList emojiGroups()
{
    return data().groups;
}

QList<int> searchEmoji(const QString &query)
{
    const Data &d = data();
    const int n = int(d.list.size());
    const QString q = fold(query).simplified();
    QList<int> out;
    if (q.isEmpty()) {
        out.reserve(n);
        for (int i = 0; i < n; ++i) out.append(i);
        return out;
    }
    const QStringList words = splitWords(q);
    if (words.isEmpty()) return out;

    // Three tiers: the whole query starts the name ("red he" -> "red heart"),
    // every word starts a word of the name, or some words only hit keywords.
    // Collecting into three lists in Unicode order and joining them is the
    // stable sort for free.
    QList<int> tiers[3];
    for (int i = 0; i < n; ++i) {
        const QStringList &nameWords = d.nameWords.at(i);
        const QStringList &keys = d.keywordWords.at(i);
        bool all = true;
        bool allInName = true;
        for (const QString &w : words) {
            if (anyStartsWith(nameWords, w)) continue;
            allInName = false;
            if (!anyStartsWith(keys, w)) {
                all = false;
                break;
            }
        }
        if (!all) continue;
        const int tier = d.names.at(i).startsWith(q) ? 0 : allInName ? 1 : 2;
        tiers[tier].append(i);
    }
    out.reserve(tiers[0].size() + tiers[1].size() + tiers[2].size());
    for (const QList<int> &t : tiers) out.append(t);
    return out;
}

Item emojiItem(const Emoji &emoji)
{
    Item item;
    item.kind = ItemKind::Emoji;
    item.key = QStringLiteral("emoji:") + emoji.text;
    item.title = emoji.name;
    item.subtitle = emoji.group;
    item.keywords = emoji.keywords;
    item.icon = QStringLiteral("emoji:") + emoji.text;
    item.target = emoji.text;
    item.data.insert(QStringLiteral("group"), emoji.group);
    return item;
}
