#include "Translations.h"

#include <QCoreApplication>
#include <QDebug>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QPointer>
#include <QQmlEngine>

bool JsonTranslator::loadFile(const QString &path)
{
    m_texts.clear();
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return false;
    QJsonParseError err{};
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &err);
    if (!doc.isObject()) {
        qWarning().noquote() << "i18n:" << path << "is not a JSON object:" << err.errorString();
        return false;
    }
    const QJsonObject o = doc.object();
    for (auto it = o.begin(); it != o.end(); ++it) {
        const QString v = it.value().toString();
        if (!v.isEmpty()) m_texts.insert(it.key(), v);
    }
    return true;
}

// An empty answer makes Qt show the English text.
QString JsonTranslator::translate(const char *, const char *sourceText, const char *disambiguation, int) const
{
    const QString source = QString::fromUtf8(sourceText);
    if (disambiguation && *disambiguation) {
        const auto it = m_texts.constFind(source + QStringLiteral(" @") + QString::fromUtf8(disambiguation));
        if (it != m_texts.constEnd()) return *it;
    }
    return m_texts.value(source);
}

Translations::Translations(const QString &overrideDir, QObject *parent)
    : QObject(parent), m_overrideDir(overrideDir)
{
    QFile f(QStringLiteral(":/i18n/languages.json"));
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonArray list = QJsonDocument::fromJson(f.readAll()).array();
        for (const QJsonValue &v : list) {
            const QJsonObject o = v.toObject();
            const QString code = o.value(QStringLiteral("code")).toString();
            if (code.isEmpty()) continue;
            m_languages.append(QVariantMap{
                { QStringLiteral("code"), code },
                { QStringLiteral("name"), o.value(QStringLiteral("name")).toString(code) },
                { QStringLiteral("verified"), o.value(QStringLiteral("verified")).toBool(true) } });
        }
    }
    if (m_languages.isEmpty())
        m_languages.append(QVariantMap{ { QStringLiteral("code"), QStringLiteral("en") },
                                        { QStringLiteral("name"), QStringLiteral("English") },
                                        { QStringLiteral("verified"), true } });
}

QStringList Translations::codes() const
{
    QStringList out;
    for (const QVariant &l : m_languages) out << l.toMap().value(QStringLiteral("code")).toString();
    return out;
}

QString Translations::pick(const QStringList &ui, const QStringList &codes)
{
    for (const QString &raw : ui) {
        QString want = raw;
        want.replace(QLatin1Char('_'), QLatin1Char('-'));
        for (const QString &c : codes)
            if (c.compare(want, Qt::CaseInsensitive) == 0) return c;
        const QString lang = want.section(QLatin1Char('-'), 0, 0);
        for (const QString &c : codes)
            if (c.section(QLatin1Char('-'), 0, 0).compare(lang, Qt::CaseInsensitive) == 0) return c;
    }
    return QStringLiteral("en");
}

QString Translations::systemLanguage() const
{
    return pick(QLocale::system().uiLanguages(), codes());
}

void Translations::use(const QString &setting)
{
    QString code = setting.isEmpty() || setting == u"system" ? systemLanguage() : setting;
    if (!codes().contains(code)) code = QStringLiteral("en");

    // Taking the translator out and putting it back is what tells Qt (and
    // through it the QML engine) that the texts changed.
    if (m_installed) { QCoreApplication::removeTranslator(&m_translator); m_installed = false; }
    if (code != u"en") {
        const QString name = code + QStringLiteral(".json");
        const QString own = m_overrideDir + QLatin1Char('/') + name;
        const bool ok = (!m_overrideDir.isEmpty() && QFile::exists(own) && m_translator.loadFile(own))
                        || m_translator.loadFile(QStringLiteral(":/i18n/") + name);
        if (ok) m_installed = QCoreApplication::installTranslator(&m_translator);
        else qWarning().noquote() << "i18n: no translation file for" << code << "- showing English";
    }
    if (m_language == code && !m_installed && code == u"en") return;
    m_language = code;
    qInfo().noquote() << "i18n: language" << code << "(setting:" << (setting.isEmpty() ? QStringLiteral("system") : setting) + ")";
    emit changed();
}

void Translations::follow(QQmlEngine *engine)
{
    QPointer<QQmlEngine> e(engine);
    connect(this, &Translations::changed, engine, [e] { if (e) e->retranslate(); });
}
