#include "core/Calc.h"
#include "core/Currency.h"
#include "core/RatesFeed.h"
#include "core/Units.h"

#include <QFile>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QTimeZone>
#include <QtTest>

namespace {

// Trimmed from a real eurofxref-daily.xml; the rates are made up so the
// cross rates come out round (USD -> SEK is exactly 10). Plain literals,
// not a raw string: moc does not parse past one.
const QByteArray kEcb =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    "<gesmes:Envelope xmlns:gesmes=\"http://www.gesmes.org/xml/2002-08-01\" "
    "xmlns=\"http://www.ecb.int/vocabulary/2002-08-01/eurofxref\">\n"
    "\t<gesmes:subject>Reference rates</gesmes:subject>\n"
    "\t<gesmes:Sender>\n"
    "\t\t<gesmes:name>European Central Bank</gesmes:name>\n"
    "\t</gesmes:Sender>\n"
    "\t<Cube>\n"
    "\t\t<Cube time='2026-10-13'>\n"
    "\t\t\t<Cube currency='USD' rate='1.1000'/>\n"
    "\t\t\t<Cube currency='JPY' rate='165.00'/>\n"
    "\t\t\t<Cube currency='GBP' rate='0.85000'/>\n"
    "\t\t\t<Cube currency='SEK' rate='11.0000'/>\n"
    "\t\t</Cube>\n"
    "\t</Cube>\n"
    "</gesmes:Envelope>\n";

Rates fixtureRates() { return *parseEcbXml(kEcb); }

// A moment in Frankfurt, where the ECB's 16:00 lives.
QDateTime berlin(int y, int mo, int d, int h, int mi = 0)
{
    return QDateTime(QDate(y, mo, d), QTime(h, mi), QTimeZone(QByteArrayLiteral("Europe/Berlin")));
}

} // namespace

class TestCalc : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;
    QString path(const char *name) const { return m_dir.filePath(QString::fromLatin1(name)); }
    void write(const QString &file, const QByteArray &bytes)
    {
        QFile f(file);
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write(bytes);
    }

private slots:
    // Calculator

    void calculates_data()
    {
        QTest::addColumn<QString>("query");
        QTest::addColumn<double>("value");
        QTest::addColumn<QString>("text");

        QTest::newRow("add") << "1+1" << 2.0 << "2";
        QTest::newRow("spec example") << "12*1.25 + 4" << 19.0 << "19";
        QTest::newRow("power") << "2^10" << 1024.0 << "1024";
        QTest::newRow("power is right assoc") << "2^3^2" << 512.0 << "512";
        QTest::newRow("minus binds looser than power") << "-2^2" << -4.0 << "-4";
        QTest::newRow("negative exponent") << "2^-1" << 0.5 << "0.5";
        QTest::newRow("parentheses") << "(3+4)*2" << 14.0 << "14";
        QTest::newRow("precedence") << "2+3*4" << 14.0 << "14";
        QTest::newRow("left assoc minus") << "10-4-3" << 3.0 << "3";
        QTest::newRow("left assoc divide") << "100/10/2" << 5.0 << "5";
        QTest::newRow("sqrt") << "sqrt(2)" << 1.4142135623730951 << "1.41421356237";
        QTest::newRow("percent of") << "20% of 340" << 68.0 << "68";
        QTest::newRow("percent of, then more") << "20% of 340 + 2" << 70.0 << "70";
        QTest::newRow("add percent") << "340 + 20%" << 408.0 << "408";
        QTest::newRow("subtract percent") << "340 - 20%" << 272.0 << "272";
        QTest::newRow("times percent") << "200 * 15%" << 30.0 << "30";
        QTest::newRow("percent times") << "50%*10" << 5.0 << "5";
        QTest::newRow("comma decimal") << "1,5*2" << 3.0 << "3";
        QTest::newRow("x with spaces") << "3 x 4" << 12.0 << "12";
        QTest::newRow("x without spaces") << "3x4" << 12.0 << "12";
        QTest::newRow("X upper case") << "3X4" << 12.0 << "12";
        QTest::newRow("x between parens") << "(2)x(3)" << 6.0 << "6";
        QTest::newRow("unicode times") << "6 \u00d7 7" << 42.0 << "42";
        QTest::newRow("unicode divide") << "8 \u00f7 2" << 4.0 << "4";
        QTest::newRow("unicode minus") << "10 \u2212 3" << 7.0 << "7";
        QTest::newRow("divide") << "10/4" << 2.5 << "2.5";
        QTest::newRow("twelve digits") << "1/3" << 1.0 / 3 << "0.333333333333";
        QTest::newRow("rounds the last digit") << "2/3" << 2.0 / 3 << "0.666666666667";
        QTest::newRow("float noise hidden") << "0.1+0.2" << 0.30000000000000004 << "0.3";
        QTest::newRow("pi") << "pi*2" << 6.283185307179586 << "6.28318530718";
        QTest::newRow("e") << "2*e" << 5.43656365691809 << "5.43656365692";
        QTest::newRow("sin pi is zero") << "sin(pi)" << 0.0 << "0";
        QTest::newRow("cos") << "cos(0)" << 1.0 << "1";
        QTest::newRow("tan") << "tan(0)" << 0.0 << "0";
        QTest::newRow("log is base 10") << "log(1000)" << 3.0 << "3";
        QTest::newRow("ln") << "ln(e)" << 1.0 << "1";
        QTest::newRow("abs") << "abs(-5)" << 5.0 << "5";
        QTest::newRow("round half away") << "round(2.5)" << 3.0 << "3";
        QTest::newRow("floor") << "floor(-2.5)" << -3.0 << "-3";
        QTest::newRow("ceil") << "ceil(1.2)" << 2.0 << "2";
        QTest::newRow("function case") << "SQRT(16)" << 4.0 << "4";
        QTest::newRow("function in sum") << "sqrt(16)+1" << 5.0 << "5";
        QTest::newRow("unary after times") << "2 * -3" << -6.0 << "-6";
        QTest::newRow("double minus") << "5 - -3" << 8.0 << "8";
        QTest::newRow("leading minus") << "-5+3" << -2.0 << "-2";
        QTest::newRow("trailing equals") << "12*3=" << 36.0 << "36";
        QTest::newRow("leading dot") << ".5*2" << 1.0 << "1";
        QTest::newRow("exponent literal") << "1.5e3*2" << 3000.0 << "3000";
        QTest::newRow("big stays plain") << "10^14" << 1e14 << "100000000000000";
        QTest::newRow("2^40") << "2^40" << 1099511627776.0 << "1099511627776";
        QTest::newRow("huge goes scientific") << "10^15" << 1e15 << "1e15";
        QTest::newRow("huge mantissa") << "1.5*10^20" << 1.5e20 << "1.5e20";
        QTest::newRow("tiny goes scientific") << "1/10^7" << 1e-7 << "1e-7";
        QTest::newRow("small stays plain") << "1/1000" << 0.001 << "0.001";
        QTest::newRow("zero result") << "5-5" << 0.0 << "0";
        QTest::newRow("negative zero") << "-1*0" << 0.0 << "0";
    }
    void calculates()
    {
        QFETCH(QString, query);
        QFETCH(double, value);
        QFETCH(QString, text);
        auto r = calculate(query);
        QVERIFY2(r, qPrintable(query));
        QCOMPARE(r->text, text);
        QVERIFY2(qAbs(r->value - value) <= 1e-9 * qMax(1.0, qAbs(value)), qPrintable(QString::number(r->value, 'g', 17)));
    }

    void rejects_data()
    {
        QTest::addColumn<QString>("query");
        QTest::newRow("empty") << "";
        QTest::newRow("spaces") << "   ";
        QTest::newRow("bare number") << "2024";
        QTest::newRow("bare decimal") << "3.14";
        QTest::newRow("negative number") << "-5";
        QTest::newRow("parenthesised number") << "(5)";
        QTest::newRow("double negative") << "--5";
        QTest::newRow("bare percent") << "5%";
        QTest::newRow("bare e") << "e";
        QTest::newRow("bare pi") << "pi";
        QTest::newRow("negative pi") << "-pi";
        QTest::newRow("word") << "hello";
        QTest::newRow("app with number") << "Paint 3D";
        QTest::newRow("iso date") << "2024-10-14";
        QTest::newRow("short slashed date") << "1/2/24";
        QTest::newRow("short dotted date") << "14.10.24";
        QTest::newRow("dotted date") << "14.10.2024";
        QTest::newRow("slashed date") << "10/14/2024";
        QTest::newRow("phone number") << "070-123 45 67";
        QTest::newRow("app with dash") << "7-Zip";
        QTest::newRow("windows version") << "Windows 11";
        QTest::newRow("3D Builder") << "3D Builder";
        QTest::newRow("app with plus") << "Notepad++";
        QTest::newRow("version number") << "10.0.26200";
        QTest::newRow("two numbers") << "1 2";
        QTest::newRow("space as thousands") << "1 000 + 1";
        QTest::newRow("comma as thousands") << "1,234,567+1";
        QTest::newRow("dangling op") << "2+";
        QTest::newRow("leading op") << "*2";
        QTest::newRow("open paren") << "(2+3";
        QTest::newRow("close paren") << "2+3)";
        QTest::newRow("empty parens") << "()";
        QTest::newRow("divide by zero") << "1/0";
        QTest::newRow("zero by zero") << "0/0";
        QTest::newRow("sqrt of negative") << "sqrt(-1)";
        QTest::newRow("overflow") << "10^400";
        QTest::newRow("log zero") << "log(0)";
        QTest::newRow("of without percent") << "3 of 4";
        QTest::newRow("lone x") << "x";
        QTest::newRow("x without operand") << "2 x";
        QTest::newRow("function without parens") << "sqrt 2";
        QTest::newRow("unknown function") << "foo(2)";
        QTest::newRow("implicit multiplication") << "2pi";
        QTest::newRow("implicit before paren") << "2(3)";
        QTest::newRow("unit query") << "5 km";
        QTest::newRow("currency query") << "100 usd in sek";
        QTest::newRow("path") << "C:\\Windows";
        QTest::newRow("deep nesting") << QString(5000, QLatin1Char('(')) + QStringLiteral("1+1") + QString(5000, QLatin1Char(')'));
    }
    void rejects()
    {
        QFETCH(QString, query);
        auto r = calculate(query);
        QVERIFY2(!r, qPrintable(r ? r->text : QString()));
    }

    void calcItemDescribesTheSum()
    {
        auto item = calcItem(QStringLiteral("  12*1.25 + 4 "));
        QVERIFY(item);
        QCOMPARE(item->kind, ItemKind::Calculation);
        QCOMPARE(item->key, QStringLiteral("calc:12*1.25 + 4"));
        QCOMPARE(item->title, QStringLiteral("19"));
        QCOMPARE(item->subtitle, QStringLiteral("= 12*1.25 + 4"));
        QCOMPARE(item->icon, QStringLiteral("glyph:E8EF"));
        QCOMPARE(item->target, QStringLiteral("19"));
        QCOMPARE(item->data.value(QStringLiteral("value")).toDouble(), 19.0);
        QCOMPARE(item->data.value(QStringLiteral("expression")).toString(), QStringLiteral("12*1.25 + 4"));
        QCOMPARE(item->data.value(QStringLiteral("text")).toString(), QStringLiteral("19"));
        QVERIFY(!calcItem(QStringLiteral("notepad")));
        QVERIFY(!calcItem(QStringLiteral("2024")));
    }

    void formatsNumbers_data()
    {
        QTest::addColumn<double>("value");
        QTest::addColumn<int>("digits");
        QTest::addColumn<QString>("text");
        QTest::newRow("six digits") << 3.1068559611866697 << 6 << "3.10686";
        QTest::newRow("no trailing zeros") << 2.5 << 12 << "2.5";
        QTest::newRow("integer") << 1000.0 << 6 << "1000";
        QTest::newRow("rounds up a digit") << 9.9999999 << 6 << "10";
        QTest::newRow("negative") << -0.25 << 12 << "-0.25";
        QTest::newRow("negative zero") << -0.0 << 12 << "0";
        QTest::newRow("big integer kept") << 123456789012345.0 << 12 << "123456789012345";
        QTest::newRow("scientific big") << 1e20 << 12 << "1e20";
        QTest::newRow("scientific tiny") << 1.5e-12 << 12 << "1.5e-12";
        QTest::newRow("scientific rounding") << 1.23456789e-9 << 3 << "1.23e-9";
    }
    void formatsNumbers()
    {
        QFETCH(double, value);
        QFETCH(int, digits);
        QFETCH(QString, text);
        QCOMPARE(formatNumber(value, digits), text);
    }

    // Units

    void convertsUnits_data()
    {
        QTest::addColumn<QString>("query");
        QTest::addColumn<double>("value");
        QTest::addColumn<QString>("unit");
        QTest::addColumn<QString>("text");

        QTest::newRow("km in miles") << "5 km in miles" << 3.1068559611866697 << "mi" << "3.10686";
        QTest::newRow("km to mi") << "5 km to mi" << 3.1068559611866697 << "mi" << "3.10686";
        QTest::newRow("no space") << "5km in mi" << 3.1068559611866697 << "mi" << "3.10686";
        QTest::newRow("km alone") << "5 km" << 3.1068559611866697 << "mi" << "3.10686";
        QTest::newRow("upper case") << "5 KM IN MI" << 3.1068559611866697 << "mi" << "3.10686";
        QTest::newRow("trailing connector") << "5 km in" << 3.1068559611866697 << "mi" << "3.10686";
        QTest::newRow("mi alone") << "5 mi" << 8.04672 << "km" << "8.04672";
        QTest::newRow("comma decimal") << "1,5 km in m" << 1500.0 << "m" << "1500";
        QTest::newRow("m alone is metres") << "5 m" << 16.404199475065617 << "ft" << "16.4042";
        QTest::newRow("feet") << "6 feet in m" << 1.8288 << "m" << "1.8288";
        QTest::newRow("in in cm") << "5 in in cm" << 12.7 << "cm" << "12.7";
        QTest::newRow("inch mark") << "12\" in cm" << 30.48 << "cm" << "30.48";
        QTest::newRow("foot mark") << "3' to m" << 0.9144 << "m" << "0.9144";
        QTest::newRow("yards") << "100 yd in m" << 91.44 << "m" << "91.44";
        QTest::newRow("metre spelling") << "2 metres in cm" << 200.0 << "cm" << "200";
        QTest::newRow("f in c") << "72 f in c" << 22.222222222222 << "\u00b0C" << "22.2222";
        QTest::newRow("degree sign") << "72\u00b0F to C" << 22.222222222222 << "\u00b0C" << "22.2222";
        QTest::newRow("c alone") << "100 c" << 212.0 << "\u00b0F" << "212";
        QTest::newRow("minus forty") << "-40 c in f" << -40.0 << "\u00b0F" << "-40";
        QTest::newRow("kelvin") << "0 c in kelvin" << 273.15 << "K" << "273.15";
        QTest::newRow("from kelvin") << "300 K in C" << 26.85 << "\u00b0C" << "26.85";
        QTest::newRow("kg alone") << "1 kg" << 2.2046226218487757 << "lb" << "2.20462";
        QTest::newRow("lbs") << "10 lbs in kg" << 4.5359237 << "kg" << "4.53592";
        QTest::newRow("pound") << "1 pound to g" << 453.59237 << "g" << "453.592";
        QTest::newRow("ounces") << "8 oz in g" << 226.796185 << "g" << "226.796";
        QTest::newRow("gallons") << "1 gal in l" << 3.785411784 << "L" << "3.78541";
        QTest::newRow("litres alone") << "2 l" << 0.5283441047162968 << "gal" << "0.528344";
        QTest::newRow("acre") << "1 acre in m2" << 4046.8564224 << "m\u00b2" << "4046.86";
        QTest::newRow("square feet") << "100 sq ft in m\u00b2" << 9.290304 << "m\u00b2" << "9.2903";
        QTest::newRow("kmh in mph") << "100 km/h in mph" << 62.13711922373339 << "mph" << "62.1371";
        QTest::newRow("mph alone") << "60 mph" << 96.56064 << "km/h" << "96.5606";
        QTest::newRow("m/s in kmh") << "10 m/s in kmh" << 36.0 << "km/h" << "36";
        QTest::newRow("knots") << "20 knots in kph" << 37.04 << "km/h" << "37.04";
        QTest::newRow("GB in MB") << "1 GB in MB" << 1000.0 << "MB" << "1000";
        QTest::newRow("GiB in MiB") << "1 GiB in MiB" << 1024.0 << "MiB" << "1024";
        QTest::newRow("GB in GiB") << "1 GB in GiB" << 0.9313225746154785 << "GiB" << "0.931323";
        QTest::newRow("GB alone") << "500 GB" << 465.66128730773926 << "GiB" << "465.661";
        QTest::newRow("KiB") << "1 KiB in B" << 1024.0 << "B" << "1024";
        QTest::newRow("kB") << "1 kB in bytes" << 1000.0 << "B" << "1000";
        QTest::newRow("bits") << "100 Mbit in MB" << 12.5 << "MB" << "12.5";
        QTest::newRow("minutes in hours") << "90 min in h" << 1.5 << "h" << "1.5";
        QTest::newRow("days in hours") << "2 days in hours" << 48.0 << "h" << "48";
        QTest::newRow("week") << "1 week in days" << 7.0 << "d" << "7";
        QTest::newRow("seconds") << "3600 s in min" << 60.0 << "min" << "60";
        QTest::newRow("hour in sec") << "1 hr to sec" << 3600.0 << "s" << "3600";
    }
    void convertsUnits()
    {
        QFETCH(QString, query);
        QFETCH(double, value);
        QFETCH(QString, unit);
        QFETCH(QString, text);
        auto c = convertUnits(query);
        QVERIFY2(c, qPrintable(query));
        QCOMPARE(c->unit, unit);
        QCOMPARE(c->text, text);
        QVERIFY2(qAbs(c->value - value) <= 1e-9 * qMax(1.0, qAbs(value)), qPrintable(QString::number(c->value, 'g', 17)));
    }

    void spacedShortUnitsStillConvert()
    {
        QVERIFY(convertUnits(QStringLiteral("3 d")));
        QVERIFY(convertUnits(QStringLiteral("3d in h")));
        QVERIFY(convertUnits(QStringLiteral("5km")));
    }

    void rejectsNonUnits_data()
    {
        QTest::addColumn<QString>("query");
        QTest::newRow("empty") << "";
        QTest::newRow("bare number") << "5";
        QTest::newRow("bare unit") << "km";
        QTest::newRow("unknown unit") << "5 bananas";
        QTest::newRow("unknown target") << "5 km in bananas";
        QTest::newRow("wrong dimension") << "5 km in kg";
        QTest::newRow("minutes vs metres") << "5 m in min";
        QTest::newRow("game title") << "7 Days to Die";
        QTest::newRow("7-Zip") << "7-Zip";
        QTest::newRow("Paint 3D") << "Paint 3D";
        QTest::newRow("3d alone") << "3d";
        QTest::newRow("5g alone") << "5g";
        QTest::newRow("2b alone") << "2b";
        QTest::newRow("1st alone") << "1st";
        QTest::newRow("year") << "2024";
        QTest::newRow("currency") << "100 usd";
        QTest::newRow("sum") << "1+1";
        QTest::newRow("only a connector") << "5 to";
    }
    void rejectsNonUnits()
    {
        QFETCH(QString, query);
        auto c = convertUnits(query);
        QVERIFY2(!c, qPrintable(c ? c->text + QLatin1Char(' ') + c->unit : QString()));
    }

    void unitDetailGivesTheRate()
    {
        QCOMPARE(convertUnits(QStringLiteral("5 km in mi"))->detail, QStringLiteral("1 km = 0.621371 mi"));
        QCOMPARE(convertUnits(QStringLiteral("72 f in c"))->detail, QStringLiteral("72 \u00b0F = 22.2222 \u00b0C"));
    }

    // Currency

    void parsesEcbXml()
    {
        auto r = parseEcbXml(kEcb);
        QVERIFY(r);
        QCOMPARE(r->date, QDate(2026, 10, 13));
        QCOMPARE(r->perEur.size(), 4);
        QCOMPARE(r->perEur.value(QStringLiteral("USD")), 1.1);
        QCOMPARE(r->perEur.value(QStringLiteral("SEK")), 11.0);
    }
    void rejectsBrokenEcbXml()
    {
        QVERIFY(!parseEcbXml(QByteArray()));
        QVERIFY(!parseEcbXml("<html><body>Service unavailable</body></html>"));
        QVERIFY(!parseEcbXml("<Cube><Cube currency='USD' rate='1.1'/></Cube>"));   // no date
        QVERIFY(!parseEcbXml("<Cube><Cube time='2026-10-13'></Cube></Cube>"));        // no rates
        QVERIFY(!parseEcbXml("<Cube><Cube time='2026-10-13'><Cube currency='USD' rate='x'/></Cube>"));
    }

    void convertsCurrency_data()
    {
        QTest::addColumn<QString>("query");
        QTest::addColumn<QString>("home");
        QTest::addColumn<double>("value");
        QTest::addColumn<QString>("unit");
        QTest::addColumn<QString>("text");
        QTest::addColumn<QString>("detail");

        QTest::newRow("usd in sek") << "100 usd in sek" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("usd to sek") << "100 usd to sek" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("upper case") << "100 USD IN SEK" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("usd to home") << "100 usd" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("home to eur") << "100 sek" << "SEK" << 100.0 / 11 << "EUR" << "9.09" << "1 SEK = 0.09091 EUR";
        QTest::newRow("eur to usd") << "100 eur to usd" << "SEK" << 110.0 << "USD" << "110.00" << "1 EUR = 1.1 USD";
        QTest::newRow("eur home goes to usd") << "100 eur" << "EUR" << 110.0 << "USD" << "110.00" << "1 EUR = 1.1 USD";
        QTest::newRow("dollar sign") << "$100 in sek" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("euro sign after") << "10\u20ac" << "SEK" << 110.0 << "SEK" << "110.00" << "1 EUR = 11 SEK";
        QTest::newRow("kr is the home krona") << "100 kr in usd" << "SEK" << 10.0 << "USD" << "10.00" << "1 SEK = 0.1 USD";
        QTest::newRow("no space") << "100usd" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("trailing connector") << "100 usd in" << "SEK" << 1000.0 << "SEK" << "1000.00" << "1 USD = 10 SEK";
        QTest::newRow("comma decimal") << "1,5 usd in sek" << "SEK" << 15.0 << "SEK" << "15.00" << "1 USD = 10 SEK";
        QTest::newRow("yen") << "100 usd in jpy" << "SEK" << 15000.0 << "JPY" << "15000.00" << "1 USD = 150 JPY";
        QTest::newRow("small amount") << "1 jpy in usd" << "SEK" << 1.1 / 165 << "USD" << "0.00667" << "1 JPY = 0.006667 USD";
    }
    void convertsCurrency()
    {
        QFETCH(QString, query);
        QFETCH(QString, home);
        QFETCH(double, value);
        QFETCH(QString, unit);
        QFETCH(QString, text);
        QFETCH(QString, detail);
        auto c = convertCurrency(query, fixtureRates(), home);
        QVERIFY2(c, qPrintable(query));
        QCOMPARE(c->unit, unit);
        QCOMPARE(c->text, text);
        QCOMPARE(c->detail, detail);
        QVERIFY2(qAbs(c->value - value) <= 1e-9 * qMax(1.0, qAbs(value)), qPrintable(QString::number(c->value, 'g', 17)));
    }

    void rejectsNonCurrency_data()
    {
        QTest::addColumn<QString>("query");
        QTest::newRow("unknown code") << "100 xyz";
        QTest::newRow("unknown target") << "100 usd in xyz";
        QTest::newRow("bare number") << "100";
        QTest::newRow("bare code") << "usd";
        QTest::newRow("unit") << "5 km";
        QTest::newRow("word") << "notepad";
    }
    void rejectsNonCurrency()
    {
        QFETCH(QString, query);
        QVERIFY(!convertCurrency(query, fixtureRates(), QStringLiteral("SEK")));
    }
    void currencyNeedsRates()
    {
        QVERIFY(!convertCurrency(QStringLiteral("100 usd in sek"), Rates{}, QStringLiteral("SEK")));
        // EUR needs no rate of its own, but it still needs the other side.
        QVERIFY(!convertCurrency(QStringLiteral("100 eur"), Rates{}, QStringLiteral("SEK")));
    }

    // Conversion items

    void conversionItemForUnits()
    {
        auto item = conversionItem(QStringLiteral("5 km in miles"), fixtureRates(), QStringLiteral("SEK"));
        QVERIFY(item);
        QCOMPARE(item->kind, ItemKind::Conversion);
        QCOMPARE(item->key, QStringLiteral("convert:5 km in miles"));
        QCOMPARE(item->title, QStringLiteral("3.10686 mi"));
        QCOMPARE(item->subtitle, QStringLiteral("5 km"));
        QCOMPARE(item->icon, QStringLiteral("glyph:E8AB"));
        QCOMPARE(item->target, QStringLiteral("3.10686"));
        QCOMPARE(item->data.value(QStringLiteral("unit")).toString(), QStringLiteral("mi"));
        QCOMPARE(item->data.value(QStringLiteral("text")).toString(), QStringLiteral("3.10686"));
        QCOMPARE(item->data.value(QStringLiteral("detail")).toString(), QStringLiteral("1 km = 0.621371 mi"));
        QVERIFY(qAbs(item->data.value(QStringLiteral("value")).toDouble() - 3.10686) < 1e-5);
        QVERIFY(!item->data.contains(QStringLiteral("rateDate")));
    }
    void conversionItemForCurrency()
    {
        auto item = conversionItem(QStringLiteral(" 100  USD in sek"), fixtureRates(), QStringLiteral("SEK"));
        QVERIFY(item);
        QCOMPARE(item->kind, ItemKind::Conversion);
        QCOMPARE(item->key, QStringLiteral("convert:100 usd in sek"));
        QCOMPARE(item->title, QStringLiteral("1000.00 SEK"));
        QCOMPARE(item->subtitle, QStringLiteral("100 USD"));
        QCOMPARE(item->target, QStringLiteral("1000.00"));
        QCOMPARE(item->data.value(QStringLiteral("detail")).toString(), QStringLiteral("1 USD = 10 SEK"));
        QCOMPARE(item->data.value(QStringLiteral("rateDate")).toDate(), QDate(2026, 10, 13));
    }
    void conversionItemPrefersUnits()
    {
        // "lb" is pounds of mass, never sterling.
        auto item = conversionItem(QStringLiteral("5 lb"), fixtureRates(), QStringLiteral("SEK"));
        QVERIFY(item);
        QCOMPARE(item->data.value(QStringLiteral("unit")).toString(), QStringLiteral("kg"));
    }
    void conversionItemRejectsOther()
    {
        QVERIFY(!conversionItem(QStringLiteral("notepad"), fixtureRates(), QStringLiteral("SEK")));
        QVERIFY(!conversionItem(QStringLiteral("1+1"), fixtureRates(), QStringLiteral("SEK")));
        QVERIFY(!conversionItem(QStringLiteral("Paint 3D"), fixtureRates(), QStringLiteral("SEK")));
        QVERIFY(!conversionItem(QStringLiteral("100 usd"), Rates{}, QStringLiteral("SEK")));
    }

    // Rates cache and feed

    void ratesJsonRoundTrips()
    {
        Rates r = fixtureRates();
        auto back = ratesFromJson(ratesToJson(r));
        QVERIFY(back);
        QCOMPARE(back->date, r.date);
        QCOMPARE(back->perEur, r.perEur);
        QVERIFY(!ratesFromJson("not json"));
        QVERIFY(!ratesFromJson(R"({"date":"2026-10-13","rates":{}})"));
        QVERIFY(!ratesFromJson(R"({"rates":{"USD":1.1}})"));
    }

    void latestEcbDate_data()
    {
        QTest::addColumn<QDateTime>("now");
        QTest::addColumn<QDate>("expected");
        QTest::newRow("weekday after four") << berlin(2026, 10, 13, 17) << QDate(2026, 10, 13);
        QTest::newRow("weekday morning") << berlin(2026, 10, 13, 10) << QDate(2026, 10, 12);
        QTest::newRow("saturday") << berlin(2026, 10, 17, 12) << QDate(2026, 10, 16);
        QTest::newRow("sunday night") << berlin(2026, 10, 18, 23) << QDate(2026, 10, 16);
        QTest::newRow("monday morning") << berlin(2026, 10, 19, 9) << QDate(2026, 10, 16);
        QTest::newRow("utc converts") << QDateTime(QDate(2026, 10, 13), QTime(14, 30), QTimeZone::UTC) << QDate(2026, 10, 13);
    }
    void latestEcbDate()
    {
        QFETCH(QDateTime, now);
        QFETCH(QDate, expected);
        QCOMPARE(::latestEcbDate(now), expected);
    }

    void staleness()
    {
        Rates r = fixtureRates();   // 2026-10-13
        QDateTime morning = berlin(2026, 10, 14, 10);
        QDateTime evening = berlin(2026, 10, 14, 17);
        QVERIFY(!ratesStale(r, {}, morning));                         // today's not out yet
        QVERIFY(ratesStale(r, {}, evening));
        QVERIFY(!ratesStale(r, evening.addSecs(-30 * 60), evening));  // tried half an hour ago
        QVERIFY(ratesStale(r, evening.addSecs(-2 * 3600), evening));
        QVERIFY(ratesStale(Rates{}, {}, morning));                    // nothing cached
        QVERIFY(!ratesStale(Rates{}, morning.addSecs(-60), morning));
    }

    void feedStartsEmptyWithoutCache()
    {
        RatesFeed feed(path("nothing/rates.json"));
        QVERIFY(feed.rates().perEur.isEmpty());
        QVERIFY(!feed.rates().date.isValid());
    }
    void feedLoadsCache()
    {
        QString cache = path("loads.json");
        write(cache, ratesToJson(fixtureRates()));
        RatesFeed feed(cache);
        QCOMPARE(feed.rates().date, QDate(2026, 10, 13));
        QCOMPARE(feed.rates().perEur.value(QStringLiteral("SEK")), 11.0);
    }
    void feedIgnoresBrokenCache()
    {
        QString cache = path("broken.json");
        write(cache, "{ not json");
        RatesFeed feed(cache);
        QVERIFY(feed.rates().perEur.isEmpty());
    }

    void feedFetchesAndCaches()
    {
        // QNetworkAccessManager reads file:// URLs on the same async path as
        // https, so the whole fetch runs without a network.
        QString xml = path("eurofxref-daily.xml");
        write(xml, kEcb);
        QString cache = path("sub/fetched.json");
        RatesFeed feed(cache);
        feed.setSource(QUrl::fromLocalFile(xml));
        QSignalSpy spy(&feed, &RatesFeed::changed);
        feed.refreshIfStale(berlin(2026, 10, 14, 10));
        QTRY_COMPARE_WITH_TIMEOUT(spy.count(), 1, 5000);
        QCOMPARE(feed.rates().date, QDate(2026, 10, 13));
        QVERIFY(QFile::exists(cache));
        QCOMPARE(RatesFeed(cache).rates().perEur.value(QStringLiteral("USD")), 1.1);

        // Fresh now: asking again does nothing.
        feed.refreshIfStale(berlin(2026, 10, 14, 11));
        QVERIFY(!feed.busy());
    }
    void feedKeepsCacheOnBadResponse()
    {
        QString bad = path("bad.xml");
        write(bad, "<html>maintenance</html>");
        QString cache = path("kept.json");
        Rates old = fixtureRates();
        old.date = QDate(2026, 10, 1);
        write(cache, ratesToJson(old));
        RatesFeed feed(cache);
        feed.setSource(QUrl::fromLocalFile(bad));
        QSignalSpy spy(&feed, &RatesFeed::changed);
        feed.refreshIfStale(berlin(2026, 10, 14, 17));
        QVERIFY(feed.busy());
        QTRY_VERIFY_WITH_TIMEOUT(!feed.busy(), 5000);
        QCOMPARE(spy.count(), 0);
        QCOMPARE(feed.rates().date, QDate(2026, 10, 1));
        QCOMPARE(RatesFeed(cache).rates().date, QDate(2026, 10, 1));
        // A failed attempt still counts: no hammering the ECB.
        feed.refreshIfStale(berlin(2026, 10, 14, 17, 30));
        QVERIFY(!feed.busy());
    }
};

QTEST_GUILESS_MAIN(TestCalc)
#include "tst_calc.moc"
