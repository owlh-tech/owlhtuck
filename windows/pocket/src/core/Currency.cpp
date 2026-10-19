#include "Currency.h"

#include "Calc.h"

#include <QRegularExpression>
#include <QXmlStreamReader>

namespace {

const QString kEur = QStringLiteral("EUR");

double perEur(const Rates &rates, const QString &code)
{
    return code == kEur ? 1.0 : rates.perEur.value(code);
}

// A code, symbol or name the user typed, as a code the rates can convert;
// empty if they cannot.
QString resolve(const QString &word, const Rates &rates, const QString &home)
{
    QString w = word.toLower();
    QString code;
    if (w == QLatin1String("$") || w == QLatin1String("dollar") || w == QLatin1String("dollars"))
        code = QStringLiteral("USD");
    else if (w == QStringLiteral("€") || w == QLatin1String("euro") || w == QLatin1String("euros"))
        code = kEur;
    else if (w == QStringLiteral("£"))
        code = QStringLiteral("GBP");
    else if (w == QStringLiteral("¥") || w == QLatin1String("yen"))
        code = QStringLiteral("JPY");
    else if (w == QLatin1String("kr")) {
        // "kr" is the krona or krone of wherever the user lives; elsewhere it
        // means nothing certain.
        static const QStringList kronor = {QStringLiteral("SEK"), QStringLiteral("NOK"), QStringLiteral("DKK"),
                                           QStringLiteral("ISK")};
        if (kronor.contains(home)) code = home;
    } else if (w.size() == 3) {
        code = w.toUpper();
    }
    if (code.isEmpty()) return {};
    return code == kEur || rates.perEur.contains(code) ? code : QString();
}

bool isConnector(const QString &word)
{
    static const QStringList words = {QStringLiteral("in"), QStringLiteral("to"), QStringLiteral("as"),
                                      QStringLiteral("into"), QStringLiteral("=")};
    return words.contains(word, Qt::CaseInsensitive);
}

// Money reads best with cents; below 1 that hides everything, so a few
// significant digits instead (1 JPY = 0.00667 USD).
QString money(double v)
{
    return std::abs(v) >= 1 || v == 0 ? QString::number(v, 'f', 2) : formatNumber(v, 3);
}

} // namespace

std::optional<Rates> parseEcbXml(const QByteArray &xml)
{
    // <Cube><Cube time="2026-10-13"><Cube currency="USD" rate="1.1"/>...
    Rates r;
    QXmlStreamReader x(xml);
    static const QRegularExpression code(QStringLiteral("^[A-Z]{3}$"));
    while (!x.atEnd()) {
        x.readNext();
        if (!x.isStartElement() || x.name() != QLatin1String("Cube")) continue;
        const QXmlStreamAttributes a = x.attributes();
        if (a.hasAttribute(QLatin1String("time"))) {
            r.date = QDate::fromString(a.value(QLatin1String("time")).toString(), Qt::ISODate);
        } else if (a.hasAttribute(QLatin1String("currency"))) {
            QString c = a.value(QLatin1String("currency")).toString().trimmed().toUpper();
            bool ok = false;
            double rate = a.value(QLatin1String("rate")).toDouble(&ok);
            if (ok && rate > 0 && code.match(c).hasMatch()) r.perEur.insert(c, rate);
        }
    }
    // A truncated download is an error too, even if it held some rates.
    if (x.hasError() || !r.date.isValid() || r.perEur.isEmpty()) return std::nullopt;
    return r;
}

std::optional<Converted> convertCurrency(const QString &query, const Rates &rates, const QString &home)
{
    if (rates.perEur.isEmpty()) return std::nullopt;
    QString q = query.simplified();
    if (q.isEmpty() || q.size() > 100) return std::nullopt;
    q.replace(QChar(0x2212), QLatin1Char('-'));
    q.replace(QStringLiteral("->"), QStringLiteral(" to "));

    // An optional symbol in front ("$100"), the amount, then the rest.
    static const QRegularExpression re(
        QStringLiteral("^([$€£¥])?\\s*([-+]?(?:\\d+(?:[.,]\\d+)?|[.,]\\d+))\\s*(.*)$"));
    auto m = re.match(q);
    if (!m.hasMatch()) return std::nullopt;
    bool ok = false;
    double amount = m.captured(2).replace(QLatin1Char(','), QLatin1Char('.')).toDouble(&ok);
    if (!ok) return std::nullopt;
    QStringList words = m.captured(3).split(QLatin1Char(' '), Qt::SkipEmptyParts);

    // <from> [connector] [<to>], where a symbol in front is the <from>.
    QString from, to;
    int i = 0;
    if (!m.captured(1).isEmpty()) {
        from = resolve(m.captured(1), rates, home);
    } else {
        if (words.isEmpty()) return std::nullopt;
        from = resolve(words[i++], rates, home);
    }
    if (from.isEmpty()) return std::nullopt;
    if (i < words.size() && isConnector(words[i])) ++i;
    if (i < words.size()) {
        to = resolve(words[i++], rates, home);
        if (to.isEmpty()) return std::nullopt;
    }
    if (i != words.size()) return std::nullopt;

    if (to.isEmpty()) {
        // Abroad money comes home; home money goes to euros (and euros,
        // for someone at home in the euro, to dollars).
        if (from != home && (home == kEur || rates.perEur.contains(home)))
            to = home;
        else if (from != kEur)
            to = kEur;
        else if (rates.perEur.contains(QStringLiteral("USD")))
            to = QStringLiteral("USD");
        else
            return std::nullopt;
    }

    double rate = perEur(rates, to) / perEur(rates, from);
    double out = amount * rate;
    QString detail = QStringLiteral("1 ") + from + QStringLiteral(" = ") + formatNumber(rate, 4) + QLatin1Char(' ') + to;
    return Converted{out, to, money(out), detail, formatNumber(amount) + QLatin1Char(' ') + from};
}
