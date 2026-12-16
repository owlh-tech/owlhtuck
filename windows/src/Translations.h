#pragma once

#include <QHash>
#include <QObject>
#include <QString>
#include <QTranslator>
#include <QVariantList>

class QQmlEngine;

// The language of everything tuck-win shows (#9).
//
// The translations are not Qt's own .ts / .qm files: they are the JSON files
// in i18n/ at the top of the repository, one per language, shared with the
// Mac app so the project keeps one set (i18n/README.md). Each maps the
// English text, exactly as the code has it in qsTr() or tr(), to its
// translation:
//
//     { "Restore all": "Återställ alla" }
//
// A text a file doesn't have, or has as "", shows in English. The files are
// compiled into the exe (CMakeLists.txt); one with the same name in
// <state dir>/i18n/ is read in its place, so a translator can try a change
// without building.

// One language's file, as Qt asks for a text. Qt's contexts are ignored: a
// text is translated the same wherever it stands. Two meanings of one English
// text are told apart by the comment given to qsTr, written after " @":
// "Left" given the comment "key" is looked up as "Left @key", and then as
// "Left".
class JsonTranslator : public QTranslator
{
    Q_OBJECT
public:
    using QTranslator::QTranslator;
    // False if the file is missing or isn't a JSON object.
    bool loadFile(const QString &path);
    QString translate(const char *context, const char *sourceText,
                      const char *disambiguation = nullptr, int n = -1) const override;
    bool isEmpty() const override { return m_texts.isEmpty(); }

private:
    QHash<QString, QString> m_texts;
};

class Translations : public QObject
{
    Q_OBJECT
    // What i18n/languages.json lists: [{ code, name, verified }], English
    // first. `name` is the language's name in itself.
    Q_PROPERTY(QVariantList languages READ languages CONSTANT)
    // The language in effect: one of the codes.
    Q_PROPERTY(QString language READ language NOTIFY changed)

public:
    // `overrideDir`: where a file may replace the built-in one of its name.
    explicit Translations(const QString &overrideDir, QObject *parent = nullptr);

    QVariantList languages() const { return m_languages; }
    QString language() const { return m_language; }

    // The `language` setting: "system" (Windows' display language, when tuck
    // has it; else English) or a code. An unknown code is English.
    Q_INVOKABLE void use(const QString &setting);
    // The code "system" stands for on this machine.
    Q_INVOKABLE QString systemLanguage() const;

    // A QML engine redoes its texts (retranslate) whenever the language
    // changes: the app's own, and Pocket's.
    void follow(QQmlEngine *engine);

    // The code among `codes` for Windows' display languages, in the user's
    // order (`ui`, as QLocale::uiLanguages gives them): the same code, else
    // the same language ("pt-PT" gets "pt-BR"). "en" if none.
    static QString pick(const QStringList &ui, const QStringList &codes);

signals:
    void changed();

private:
    QStringList codes() const;
    QString m_overrideDir;
    QVariantList m_languages;
    QString m_language = QStringLiteral("en");
    JsonTranslator m_translator;
    bool m_installed = false;
};
