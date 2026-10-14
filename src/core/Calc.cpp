#include "Calc.h"

#include <QRegularExpression>

#include <QList>

#include <cmath>
#include <numbers>

namespace {

// Nothing a person types into a launcher is this long or this deep; the caps
// keep a pasted wall of text from costing a frame or the stack.
constexpr int kMaxLength = 1000;
constexpr int kMaxDepth = 64;

struct Token
{
    enum Type { Number, Name, Op, End } type = End;
    double number = 0;
    QString name;    // lower case
    QChar op;        // + - * / ^ % ( )
};

// Splits the query into tokens; nullopt for any character that has no place
// in arithmetic, which is what turns away "C:\Windows" or "Notepad++" early.
std::optional<QList<Token>> tokenize(const QString &s)
{
    QList<Token> out;
    int i = 0;
    const int n = s.size();
    auto digit = [&](int at) { return at < n && s[at] >= QLatin1Char('0') && s[at] <= QLatin1Char('9'); };
    while (i < n) {
        QChar c = s[i];
        if (c.isSpace()) {
            ++i;
            continue;
        }
        bool decimalStart = (c == QLatin1Char('.') || c == QLatin1Char(',')) && digit(i + 1);
        if (digit(i) || decimalStart) {
            int start = i;
            while (digit(i)) ++i;
            if (i < n && (s[i] == QLatin1Char('.') || s[i] == QLatin1Char(',')) && digit(i + 1)) {
                ++i;
                while (digit(i)) ++i;
            }
            // An exponent only when digits follow, so "2e" stays "2" then "e"
            // (an error: no implicit multiplication) rather than half a number.
            if (i < n && (s[i] == QLatin1Char('e') || s[i] == QLatin1Char('E'))) {
                int j = i + 1;
                if (j < n && (s[j] == QLatin1Char('+') || s[j] == QLatin1Char('-'))) ++j;
                if (digit(j)) {
                    i = j;
                    while (digit(i)) ++i;
                }
            }
            QString text = s.mid(start, i - start);
            text.replace(QLatin1Char(','), QLatin1Char('.'));
            bool ok = false;
            double v = text.toDouble(&ok);
            if (!ok) return std::nullopt;
            out.append({Token::Number, v, {}, {}});
            continue;
        }
        if (c.isLetter()) {
            int start = i;
            while (i < n && s[i].isLetter()) ++i;
            out.append({Token::Name, 0, s.mid(start, i - start).toLower(), {}});
            continue;
        }
        QChar op;
        switch (c.unicode()) {
        case '+': case '-': case '/': case '^': case '%': case '(': case ')':
            op = c;
            break;
        case '*':
            // "**" is how half the world's languages write powers.
            if (i + 1 < n && s[i + 1] == QLatin1Char('*')) {
                ++i;
                op = QLatin1Char('^');
            } else {
                op = c;
            }
            break;
        case 0x00d7:   // multiplication sign
        case 0x00b7:   // middle dot
        case 0x22c5:   // dot operator
            op = QLatin1Char('*');
            break;
        case 0x00f7:   // division sign
            op = QLatin1Char('/');
            break;
        case 0x2212:   // minus sign
            op = QLatin1Char('-');
            break;
        default:
            return std::nullopt;
        }
        out.append({Token::Op, 0, {}, op});
        ++i;
    }
    out.append({Token::End, 0, {}, {}});
    return out;
}

// A value on its way up the grammar. `percent` marks a term that is just
// "n%", so "+" and "-" can treat it as a share of their left side.
struct Value
{
    double v = 0;
    bool percent = false;
};

class Parser
{
public:
    explicit Parser(const QList<Token> &tokens) : m_t(tokens) {}

    std::optional<double> run()
    {
        Value v = expr();
        if (!m_ok || peek().type != Token::End) return std::nullopt;
        // A bare number, constant or "(5)" did nothing; it is not a sum.
        if (m_operations == 0) return std::nullopt;
        if (!std::isfinite(v.v)) return std::nullopt;
        return v.v;
    }

private:
    const Token &peek() const { return m_t[m_pos]; }
    bool isOp(char c) const { return peek().type == Token::Op && peek().op == QLatin1Char(c); }
    bool isName(const char *name) const { return peek().type == Token::Name && peek().name == QLatin1String(name); }
    void next() { if (m_pos < m_t.size() - 1) ++m_pos; }
    Value fail() { m_ok = false; return {}; }

    // Every operation checks its result, so an infinity in the middle
    // ("1/(1/0)") cannot turn back into a finite answer.
    Value checked(double v)
    {
        if (!std::isfinite(v)) return fail();
        ++m_operations;
        return {v, false};
    }

    Value expr()
    {
        Value lhs = term();
        while (m_ok && (isOp('+') || isOp('-'))) {
            bool plus = isOp('+');
            next();
            Value rhs = term();
            if (!m_ok) break;
            double r = rhs.percent ? lhs.v * rhs.v : rhs.v;   // 340 + 20% = 340 + 68
            lhs = checked(plus ? lhs.v + r : lhs.v - r);
        }
        return lhs;
    }

    Value term()
    {
        Value lhs = unary();
        while (m_ok && (isOp('*') || isOp('/') || isName("x"))) {
            bool divide = isOp('/');
            next();
            Value rhs = unary();
            if (!m_ok) break;
            lhs = checked(divide ? lhs.v / rhs.v : lhs.v * rhs.v);
        }
        return lhs;
    }

    Value unary()
    {
        if (++m_depth > kMaxDepth) return fail();
        Value v;
        if (isOp('-') || isOp('+')) {
            bool minus = isOp('-');
            next();
            v = unary();
            if (minus) v.v = -v.v;
        } else {
            v = power();
        }
        --m_depth;
        return v;
    }

    Value power()
    {
        Value base = postfix();
        if (!m_ok || !isOp('^')) return base;
        next();
        Value exponent = unary();   // right associative, and 2^-1 works
        if (!m_ok) return {};
        return checked(std::pow(base.v, exponent.v));
    }

    Value postfix()
    {
        Value v = primary();
        if (!m_ok || !isOp('%')) return v;
        next();
        v = {v.v / 100, true};
        if (isName("of")) {
            next();
            Value whole = unary();
            if (!m_ok) return {};
            return checked(v.v * whole.v);
        }
        return v;
    }

    Value primary()
    {
        const Token t = peek();
        if (t.type == Token::Number) {
            next();
            return {t.number, false};
        }
        if (t.type == Token::Op && t.op == QLatin1Char('(')) {
            next();
            Value v = expr();
            if (!m_ok || !isOp(')')) return fail();
            next();
            return {v.v, false};
        }
        if (t.type != Token::Name) return fail();
        if (t.name == QLatin1String("pi") || t.name == QStringLiteral("\u03c0")) {
            next();
            return {std::numbers::pi, false};
        }
        if (t.name == QLatin1String("e")) {
            next();
            return {std::numbers::e, false};
        }
        // Functions need their parentheses: "sqrt 2" reads too much like
        // words to be sure it is a sum.
        next();
        if (!isOp('(')) return fail();
        next();
        Value arg = expr();
        if (!m_ok || !isOp(')')) return fail();
        next();
        auto f = function(t.name);
        if (!f) return fail();
        return checked((*f)(arg.v));
    }

    static std::optional<double (*)(double)> function(const QString &name)
    {
        // Floating point leaves sin(pi) at 1.2e-16; nobody wants to read that.
        static constexpr auto trig = [](double r) { return std::abs(r) < 1e-15 ? 0.0 : r; };
        static const QList<std::pair<QString, double (*)(double)>> functions = {
            {QStringLiteral("sqrt"), [](double x) { return std::sqrt(x); }},
            {QStringLiteral("sin"), [](double x) { return trig(std::sin(x)); }},
            {QStringLiteral("cos"), [](double x) { return trig(std::cos(x)); }},
            {QStringLiteral("tan"), [](double x) { return trig(std::tan(x)); }},
            {QStringLiteral("log"), [](double x) { return std::log10(x); }},
            {QStringLiteral("ln"), [](double x) { return std::log(x); }},
            {QStringLiteral("abs"), [](double x) { return std::abs(x); }},
            {QStringLiteral("round"), [](double x) { return std::round(x); }},
            {QStringLiteral("floor"), [](double x) { return std::floor(x); }},
            {QStringLiteral("ceil"), [](double x) { return std::ceil(x); }},
        };
        for (const auto &[n, f] : functions)
            if (n == name) return f;
        return std::nullopt;
    }

    const QList<Token> &m_t;
    int m_pos = 0;
    int m_depth = 0;
    int m_operations = 0;
    bool m_ok = true;
};

// "=12*3" and "12*3=" are how people finish a sum in a spreadsheet or on a
// desk calculator.
QString stripEquals(QString s)
{
    s = s.trimmed();
    if (s.startsWith(QLatin1Char('='))) s.remove(0, 1);
    if (s.endsWith(QLatin1Char('='))) s.chop(1);
    return s;
}

} // namespace

// "2024-10-14", "14.10.2024", "10/14/2024", "1/2/24": three numbers with
// the same separator read as a date, not a sum.
static bool looksLikeDate(const QString &query)
{
    static const QRegularExpression date(QStringLiteral(R"(^\s*(\d{1,4})([-./])\d{1,2}\2(\d{1,4})\s*$)"));
    auto m = date.match(query);
    if (!m.hasMatch()) return false;
    if (m.capturedLength(1) == 4 || m.capturedLength(3) == 4) return true;
    // Without a four-digit year, slashes or dots in a day-month-year shape
    // ("1/2/24", "14.10.24"); "10-4-3" and "100/10/2" stay sums.
    return m.captured(2) != QLatin1String("-") && m.capturedLength(1) <= 2 && m.capturedLength(3) == 2;
}

std::optional<CalcResult> calculate(const QString &query)
{
    if (query.size() > kMaxLength || looksLikeDate(query)) return std::nullopt;
    QString s = stripEquals(query);
    if (s.isEmpty()) return std::nullopt;
    auto tokens = tokenize(s);
    if (!tokens) return std::nullopt;
    auto v = Parser(*tokens).run();
    if (!v) return std::nullopt;
    double value = *v == 0 ? 0.0 : *v;   // no "-0"
    return CalcResult{value, formatNumber(value)};
}

std::optional<Item> calcItem(const QString &query)
{
    auto r = calculate(query);
    if (!r) return std::nullopt;
    QString expression = query.simplified();
    Item item;
    item.kind = ItemKind::Calculation;
    item.key = QStringLiteral("calc:") + expression;
    item.title = r->text;
    item.subtitle = QStringLiteral("= ") + expression;
    item.icon = QStringLiteral("glyph:E8EF");
    item.target = r->text;
    item.data.insert(QStringLiteral("value"), r->value);
    item.data.insert(QStringLiteral("expression"), expression);
    item.data.insert(QStringLiteral("text"), r->text);
    return item;
}

QString formatNumber(double value, int significant)
{
    if (!std::isfinite(value)) return {};
    if (value == 0) return QStringLiteral("0");
    significant = qBound(1, significant, 17);
    auto stripZeros = [](QString s) {
        if (!s.contains(QLatin1Char('.'))) return s;
        while (s.endsWith(QLatin1Char('0'))) s.chop(1);
        if (s.endsWith(QLatin1Char('.'))) s.chop(1);
        return s;
    };
    double a = std::abs(value);
    if (a >= 1e15 || a < 1e-6) {
        // "1.50000e+20" -> "1.5e20": short, and still what other calculators
        // and spreadsheets accept when it is pasted back.
        QString s = QString::number(value, 'e', significant - 1);
        int e = s.indexOf(QLatin1Char('e'));
        return stripZeros(s.left(e)) + QLatin1Char('e') + QString::number(s.mid(e + 1).toInt());
    }
    int magnitude = int(std::floor(std::log10(a)));
    int decimals = qMax(0, significant - 1 - magnitude);
    QString s = stripZeros(QString::number(value, 'f', decimals));
    return s == QLatin1String("-0") ? QStringLiteral("0") : s;
}
