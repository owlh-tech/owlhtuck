#include "Units.h"

#include "Calc.h"
#include "Currency.h"

#include <QHash>
#include <QList>
#include <QRegularExpression>

namespace {

enum class Dim { Length, Mass, Temperature, Volume, Area, Speed, Data, Time };

// value in the base unit = value * factor + offset. Only temperatures have
// an offset. The bases: metre, kilogram, kelvin, litre, square metre, metre
// per second, byte, second.
struct Unit
{
    Dim dim;
    QString symbol;
    double factor;
    double offset;
    QString defaultTo;   // the symbol "5 km" alone converts to
};

struct Table
{
    QList<Unit> units;
    QHash<QString, int> bySymbol;
    QHash<QString, int> byAlias;      // lower case
    QHash<QString, int> explicitOnly; // aliases too short to trust alone
};

const Table &table()
{
    static const Table t = [] {
        Table t;
        // aliases: '|' separated, lower case. The symbol itself (lower cased)
        // is always an alias too.
        auto add = [&t](Dim dim, const QString &symbol, double factor, const QString &to,
                        const QString &aliases, double offset = 0) {
            int i = int(t.units.size());
            t.units.append({dim, symbol, factor, offset, to});
            t.bySymbol.insert(symbol, i);
            t.byAlias.insert(symbol.toLower(), i);
            for (const QString &a : aliases.split(QLatin1Char('|'), Qt::SkipEmptyParts)) t.byAlias.insert(a, i);
        };

        // Defaults go metric to imperial and back, which is what someone in
        // Sweden reading an American recipe (or the reverse) wants.
        const double inch = 0.0254, foot = 0.3048, yard = 0.9144, mile = 1609.344;
        add(Dim::Length, QStringLiteral("km"), 1000, QStringLiteral("mi"),
            QStringLiteral("kms|kilometer|kilometers|kilometre|kilometres"));
        add(Dim::Length, QStringLiteral("m"), 1, QStringLiteral("ft"),
            QStringLiteral("meter|meters|metre|metres"));
        add(Dim::Length, QStringLiteral("cm"), 0.01, QStringLiteral("in"),
            QStringLiteral("centimeter|centimeters|centimetre|centimetres"));
        add(Dim::Length, QStringLiteral("mm"), 0.001, QStringLiteral("in"),
            QStringLiteral("millimeter|millimeters|millimetre|millimetres"));
        add(Dim::Length, QStringLiteral("mi"), mile, QStringLiteral("km"), QStringLiteral("mile|miles"));
        add(Dim::Length, QStringLiteral("yd"), yard, QStringLiteral("m"), QStringLiteral("yds|yard|yards"));
        add(Dim::Length, QStringLiteral("ft"), foot, QStringLiteral("m"),
            QStringLiteral("foot|feet|'|′"));
        add(Dim::Length, QStringLiteral("in"), inch, QStringLiteral("cm"),
            QStringLiteral("inch|inches|\"|″"));
        add(Dim::Length, QStringLiteral("nmi"), 1852, QStringLiteral("km"),
            QStringLiteral("nautical mile|nautical miles"));

        const double pound = 0.45359237;
        add(Dim::Mass, QStringLiteral("t"), 1000, QStringLiteral("lb"),
            QStringLiteral("tonne|tonnes|metric ton|metric tons"));
        add(Dim::Mass, QStringLiteral("kg"), 1, QStringLiteral("lb"),
            QStringLiteral("kgs|kilo|kilos|kilogram|kilograms|kilogramme|kilogrammes"));
        add(Dim::Mass, QStringLiteral("g"), 0.001, QStringLiteral("oz"),
            QStringLiteral("gram|grams|gramme|grammes"));
        add(Dim::Mass, QStringLiteral("mg"), 1e-6, QStringLiteral("g"),
            QStringLiteral("milligram|milligrams|milligramme|milligrammes"));
        add(Dim::Mass, QStringLiteral("lb"), pound, QStringLiteral("kg"), QStringLiteral("lbs|pound|pounds"));
        add(Dim::Mass, QStringLiteral("oz"), pound / 16, QStringLiteral("g"), QStringLiteral("ounce|ounces"));
        add(Dim::Mass, QStringLiteral("st"), pound * 14, QStringLiteral("kg"), QStringLiteral("stone|stones"));
        add(Dim::Mass, QStringLiteral("ton"), pound * 2000, QStringLiteral("t"),
            QStringLiteral("tons|short ton|short tons"));

        add(Dim::Temperature, QStringLiteral("°C"), 1, QStringLiteral("°F"),
            QStringLiteral("c|ºc|℃|celsius|centigrade|degc|deg c|degree c|degrees c|"
                           "degree celsius|degrees celsius"),
            273.15);
        add(Dim::Temperature, QStringLiteral("°F"), 5.0 / 9, QStringLiteral("°C"),
            QStringLiteral("f|ºf|℉|fahrenheit|degf|deg f|degree f|degrees f|"
                           "degree fahrenheit|degrees fahrenheit"),
            273.15 - 32 * 5.0 / 9);
        add(Dim::Temperature, QStringLiteral("K"), 1, QStringLiteral("°C"),
            QStringLiteral("kelvin|kelvins|°k|ºk|K"));

        const double gallon = 3.785411784;
        add(Dim::Volume, QStringLiteral("L"), 1, QStringLiteral("gal"),
            QStringLiteral("ltr|liter|liters|litre|litres"));
        add(Dim::Volume, QStringLiteral("dL"), 0.1, QStringLiteral("cup"),
            QStringLiteral("deciliter|deciliters|decilitre|decilitres"));
        add(Dim::Volume, QStringLiteral("cL"), 0.01, QStringLiteral("fl oz"),
            QStringLiteral("centiliter|centiliters|centilitre|centilitres"));
        add(Dim::Volume, QStringLiteral("mL"), 0.001, QStringLiteral("fl oz"),
            QStringLiteral("milliliter|milliliters|millilitre|millilitres"));
        add(Dim::Volume, QStringLiteral("m³"), 1000, QStringLiteral("ft³"),
            QStringLiteral("m3|m^3|cbm|cubic meter|cubic meters|cubic metre|cubic metres"));
        add(Dim::Volume, QStringLiteral("cm³"), 0.001, QStringLiteral("mL"),
            QStringLiteral("cm3|cm^3|cc|cubic centimeter|cubic centimeters|cubic centimetre|cubic centimetres"));
        add(Dim::Volume, QStringLiteral("ft³"), foot * foot * foot * 1000, QStringLiteral("m³"),
            QStringLiteral("ft3|ft^3|cu ft|cubic foot|cubic feet"));
        add(Dim::Volume, QStringLiteral("gal"), gallon, QStringLiteral("L"),
            QStringLiteral("gals|gallon|gallons|us gal"));
        add(Dim::Volume, QStringLiteral("qt"), gallon / 4, QStringLiteral("L"), QStringLiteral("quart|quarts"));
        add(Dim::Volume, QStringLiteral("pt"), gallon / 8, QStringLiteral("L"), QStringLiteral("pint|pints"));
        add(Dim::Volume, QStringLiteral("cup"), gallon / 16, QStringLiteral("mL"), QStringLiteral("cups"));
        add(Dim::Volume, QStringLiteral("fl oz"), gallon / 128, QStringLiteral("mL"),
            QStringLiteral("floz|fl. oz|fl.oz|fluid ounce|fluid ounces"));
        add(Dim::Volume, QStringLiteral("tbsp"), gallon / 256, QStringLiteral("mL"),
            QStringLiteral("tablespoon|tablespoons"));
        add(Dim::Volume, QStringLiteral("tsp"), gallon / 768, QStringLiteral("mL"),
            QStringLiteral("teaspoon|teaspoons"));

        add(Dim::Area, QStringLiteral("m²"), 1, QStringLiteral("ft²"),
            QStringLiteral("m2|m^2|sqm|sq m|square meter|square meters|square metre|square metres"));
        add(Dim::Area, QStringLiteral("km²"), 1e6, QStringLiteral("mi²"),
            QStringLiteral("km2|km^2|sq km|square kilometer|square kilometers|square kilometre|square kilometres"));
        add(Dim::Area, QStringLiteral("cm²"), 1e-4, QStringLiteral("in²"),
            QStringLiteral("cm2|cm^2|sq cm|square centimeter|square centimeters|square centimetre|square centimetres"));
        add(Dim::Area, QStringLiteral("ha"), 1e4, QStringLiteral("acre"), QStringLiteral("hectare|hectares"));
        add(Dim::Area, QStringLiteral("acre"), 4046.8564224, QStringLiteral("ha"), QStringLiteral("ac|acres"));
        add(Dim::Area, QStringLiteral("ft²"), foot * foot, QStringLiteral("m²"),
            QStringLiteral("ft2|ft^2|sqft|sq ft|square foot|square feet"));
        add(Dim::Area, QStringLiteral("in²"), inch * inch, QStringLiteral("cm²"),
            QStringLiteral("in2|in^2|sq in|square inch|square inches"));
        add(Dim::Area, QStringLiteral("yd²"), yard * yard, QStringLiteral("m²"),
            QStringLiteral("yd2|yd^2|sq yd|square yard|square yards"));
        add(Dim::Area, QStringLiteral("mi²"), mile * mile, QStringLiteral("km²"),
            QStringLiteral("mi2|mi^2|sq mi|square mile|square miles"));

        add(Dim::Speed, QStringLiteral("km/h"), 1 / 3.6, QStringLiteral("mph"),
            QStringLiteral("kmh|kph|kmph|km/hr|kilometers per hour|kilometres per hour"));
        add(Dim::Speed, QStringLiteral("mph"), mile / 3600, QStringLiteral("km/h"),
            QStringLiteral("mi/h|miles per hour"));
        add(Dim::Speed, QStringLiteral("m/s"), 1, QStringLiteral("km/h"),
            QStringLiteral("mps|meters per second|metres per second"));
        add(Dim::Speed, QStringLiteral("kn"), 1852.0 / 3600, QStringLiteral("km/h"),
            QStringLiteral("kt|kts|knot|knots"));
        add(Dim::Speed, QStringLiteral("ft/s"), foot, QStringLiteral("m/s"),
            QStringLiteral("fps|feet per second"));

        // Data sizes: decimal (what drives and networks are sold in) and
        // binary (what Windows shows), each defaulting to the other, which
        // is the question people actually have ("where did my 500 GB go").
        // Case is ignored, so "mb" is a megabyte; megabits are "mbit".
        const double kibi = 1024;
        add(Dim::Data, QStringLiteral("bit"), 0.125, QStringLiteral("B"), QStringLiteral("bits"));
        add(Dim::Data, QStringLiteral("kbit"), 125, QStringLiteral("kB"), QStringLiteral("kbits|kilobit|kilobits"));
        add(Dim::Data, QStringLiteral("Mbit"), 125e3, QStringLiteral("MB"), QStringLiteral("mbits|megabit|megabits"));
        add(Dim::Data, QStringLiteral("Gbit"), 125e6, QStringLiteral("GB"), QStringLiteral("gbits|gigabit|gigabits"));
        add(Dim::Data, QStringLiteral("B"), 1, QStringLiteral("KiB"), QStringLiteral("byte|bytes"));
        add(Dim::Data, QStringLiteral("kB"), 1e3, QStringLiteral("KiB"), QStringLiteral("kilobyte|kilobytes"));
        add(Dim::Data, QStringLiteral("MB"), 1e6, QStringLiteral("MiB"), QStringLiteral("megabyte|megabytes"));
        add(Dim::Data, QStringLiteral("GB"), 1e9, QStringLiteral("GiB"), QStringLiteral("gigabyte|gigabytes"));
        add(Dim::Data, QStringLiteral("TB"), 1e12, QStringLiteral("TiB"), QStringLiteral("terabyte|terabytes"));
        add(Dim::Data, QStringLiteral("PB"), 1e15, QStringLiteral("PiB"), QStringLiteral("petabyte|petabytes"));
        add(Dim::Data, QStringLiteral("KiB"), kibi, QStringLiteral("kB"), QStringLiteral("kibibyte|kibibytes"));
        add(Dim::Data, QStringLiteral("MiB"), kibi * kibi, QStringLiteral("MB"), QStringLiteral("mebibyte|mebibytes"));
        add(Dim::Data, QStringLiteral("GiB"), kibi * kibi * kibi, QStringLiteral("GB"),
            QStringLiteral("gibibyte|gibibytes"));
        add(Dim::Data, QStringLiteral("TiB"), kibi * kibi * kibi * kibi, QStringLiteral("TB"),
            QStringLiteral("tebibyte|tebibytes"));
        add(Dim::Data, QStringLiteral("PiB"), kibi * kibi * kibi * kibi * kibi, QStringLiteral("PB"),
            QStringLiteral("pebibyte|pebibytes"));

        // "m" is taken by metres, so minutes are only "min".
        const double year = 365.2425 * 86400;   // the Gregorian average
        add(Dim::Time, QStringLiteral("ms"), 0.001, QStringLiteral("s"),
            QStringLiteral("msec|millisecond|milliseconds"));
        add(Dim::Time, QStringLiteral("s"), 1, QStringLiteral("min"), QStringLiteral("sec|secs|second|seconds"));
        add(Dim::Time, QStringLiteral("min"), 60, QStringLiteral("h"), QStringLiteral("mins|minute|minutes"));
        add(Dim::Time, QStringLiteral("h"), 3600, QStringLiteral("min"), QStringLiteral("hr|hrs|hour|hours"));
        add(Dim::Time, QStringLiteral("d"), 86400, QStringLiteral("h"), QStringLiteral("day|days"));
        add(Dim::Time, QStringLiteral("wk"), 7 * 86400, QStringLiteral("d"), QStringLiteral("week|weeks"));
        add(Dim::Time, QStringLiteral("mo"), year / 12, QStringLiteral("d"), QStringLiteral("month|months"));
        add(Dim::Time, QStringLiteral("yr"), year, QStringLiteral("d"), QStringLiteral("y|yrs|year|years"));

        // "k" alone would make "4k" a temperature; with a second unit
        // ("300 k in c") it is clearly kelvin.
        t.byAlias.remove(QStringLiteral("k"));
        t.explicitOnly.insert(QStringLiteral("k"), t.bySymbol.value(QStringLiteral("K")));
        return t;
    }();
    return t;
}

const Unit *lookup(const QString &name, bool explicitPair)
{
    const Table &t = table();
    QString key = name.toLower();
    int i = t.byAlias.value(key, -1);
    if (i < 0 && explicitPair) i = t.explicitOnly.value(key, -1);
    return i < 0 ? nullptr : &t.units[i];
}

bool isConnector(const QString &word)
{
    static const QStringList words = {QStringLiteral("in"), QStringLiteral("to"), QStringLiteral("as"),
                                      QStringLiteral("into"), QStringLiteral("=")};
    return words.contains(word, Qt::CaseInsensitive);
}

Converted convert(double v, const Unit &from, const Unit &to)
{
    double base = v * from.factor + from.offset;
    double out = (base - to.offset) / to.factor;
    QString text = formatNumber(out, 6);
    QString detail;
    if (from.dim == Dim::Temperature) {
        // Not a ratio, so "1 C = 33.8 F" would mislead; state the sum asked.
        detail = formatNumber(v, 6) + QLatin1Char(' ') + from.symbol + QStringLiteral(" = ") + text
                 + QLatin1Char(' ') + to.symbol;
    } else {
        detail = QStringLiteral("1 ") + from.symbol + QStringLiteral(" = ") + formatNumber(from.factor / to.factor, 6)
                 + QLatin1Char(' ') + to.symbol;
    }
    QString source = formatNumber(v) + QLatin1Char(' ') + from.symbol;
    return {out, to.symbol, text, detail, source};
}

} // namespace

std::optional<Converted> convertUnits(const QString &query)
{
    QString q = query.simplified();
    if (q.isEmpty() || q.size() > 200) return std::nullopt;
    q.replace(QChar(0x2212), QLatin1Char('-'));
    // The number, then whatever follows, with or without a space ("5km").
    static const QRegularExpression re(
        QStringLiteral("^([-+]?(?:\\d+(?:[.,]\\d+)?|[.,]\\d+))\\s*(.+)$"));
    auto m = re.match(q);
    if (!m.hasMatch()) return std::nullopt;
    bool ok = false;
    double v = m.captured(1).replace(QLatin1Char(','), QLatin1Char('.')).toDouble(&ok);
    if (!ok) return std::nullopt;

    QString rest = m.captured(2);
    rest.replace(QStringLiteral("->"), QStringLiteral(" to "));
    rest.replace(QChar(0x2192), QStringLiteral(" to "));   // rightwards arrow
    QStringList words = rest.split(QLatin1Char(' '), Qt::SkipEmptyParts);
    if (words.isEmpty()) return std::nullopt;

    // "<unit> in <unit>": try every connector with something on both sides,
    // so "5 in in cm" finds the second "in". Units can be several words
    // ("sq ft", "fl oz").
    for (int i = 1; i + 1 < words.size(); ++i) {
        if (!isConnector(words[i])) continue;
        const Unit *from = lookup(words.mid(0, i).join(QLatin1Char(' ')), true);
        const Unit *to = lookup(words.mid(i + 1).join(QLatin1Char(' ')), true);
        if (from && to && from->dim == to->dim) return convert(v, *from, *to);
    }

    // "<unit>" alone, or "<unit> in" while the target is still being typed.
    if (words.size() >= 2 && isConnector(words.last())) words.removeLast();
    // A one-letter unit stuck to its number and nothing else ("3d", "5g",
    // "2b", and "1st") reads as a name more often than a quantity: Paint 3D,
    // 5G settings. Those convert only as "3 d" or with a target.
    const bool attached = m.capturedStart(2) == m.capturedEnd(1);
    const QString alone = words.join(QLatin1Char(' '));
    if (attached && (alone.size() == 1 || alone.compare(QLatin1String("st"), Qt::CaseInsensitive) == 0))
        return std::nullopt;
    const Unit *from = lookup(words.join(QLatin1Char(' ')), false);
    if (!from) return std::nullopt;
    const Table &t = table();
    return convert(v, *from, t.units[t.bySymbol.value(from->defaultTo)]);
}

std::optional<Item> conversionItem(const QString &query, const Rates &rates, const QString &home)
{
    QString q = query.simplified();
    bool currency = false;
    std::optional<Converted> c = convertUnits(q);
    if (!c) {
        c = convertCurrency(q, rates, home);
        currency = true;
    }
    if (!c) return std::nullopt;
    Item item;
    item.kind = ItemKind::Conversion;
    item.key = QStringLiteral("convert:") + q.toLower();
    item.title = c->text + QLatin1Char(' ') + c->unit;
    item.subtitle = c->from;
    item.icon = QStringLiteral("glyph:E8AB");
    item.target = c->text;
    item.data.insert(QStringLiteral("value"), c->value);
    item.data.insert(QStringLiteral("unit"), c->unit);
    item.data.insert(QStringLiteral("text"), c->text);
    item.data.insert(QStringLiteral("detail"), c->detail);
    if (currency) item.data.insert(QStringLiteral("rateDate"), rates.date);
    return item;
}
