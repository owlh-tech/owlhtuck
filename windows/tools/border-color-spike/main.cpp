// border-color-spike: which colour each open app's border would get.
//
// For every window tuck could stash (Windows::snapshot, `eligible`), the icon
// as the rail shows it (AppIcons) goes through BrandColor. One line per app
// on stdout, and a picture of it all: the icon, the raw and the final colour,
// a 1 px frame of it on dark and on light content (what a border will look
// like), and the runner-up hues with their shares.
//
//   border-color-spike [--png <path>] [--all]
//
// --png defaults to border-color-spike.png next to the exe. --all also lists
// windows tuck wouldn't stash. Read only: no window is moved, activated or
// recoloured.

#include "../../src/AppIcons.h"
#include "../../src/BrandColor.h"
#include "../../src/Windows.h"

#include <QCommandLineParser>
#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QFont>
#include <QGuiApplication>
#include <QHash>
#include <QPainter>
#include <cstdio>

namespace {

void say(const QString &s)
{
    std::fprintf(stdout, "%s\n", qPrintable(s));
    std::fflush(stdout);
}

struct Row {
    QString app, exe, title;
    QImage icon;
    BrandColor brand;
};

QString pct(double v) { return QString::number(qRound(v * 100)) + '%'; }

void frame(QPainter &p, const QRect &r, const QColor &content, const QColor &line)
{
    p.fillRect(r, content);
    p.setPen(QPen(line, 1));
    p.setBrush(Qt::NoBrush);
    p.drawRect(r.adjusted(0, 0, -1, -1));
}

QImage report(const QList<Row> &rows)
{
    const int rowH = 64, w = 1100;
    QImage img(w, 40 + rowH * int(rows.size()), QImage::Format_ARGB32_Premultiplied);
    img.fill(QColor("#2b2b2b"));
    QPainter p(&img);
    QFont f("Segoe UI");
    f.setPixelSize(13);
    p.setFont(f);
    p.setPen(QColor("#a0a0a0"));
    p.drawText(12, 24, "icon     raw   final    1 px on dark   1 px on light    runners-up          app / title");
    for (int i = 0; i < rows.size(); ++i) {
        const Row &r = rows[i];
        const int y = 40 + i * rowH;
        if (i % 2) p.fillRect(0, y, w, rowH, QColor("#303030"));
        p.drawImage(QRect(12, y + 8, 48, 48), r.icon);
        p.fillRect(QRect(72, y + 16, 32, 32), r.brand.raw);
        p.fillRect(QRect(112, y + 16, 32, 32), r.brand.color);
        frame(p, QRect(160, y + 10, 110, 44), QColor("#1f1f1f"), r.brand.color);
        frame(p, QRect(284, y + 10, 110, 44), QColor("#f3f3f3"), r.brand.color);
        int x = 410;
        for (const auto &c : r.brand.candidates) {
            p.fillRect(QRect(x, y + 22, 20, 20), c.color);
            p.setPen(QColor("#c8c8c8"));
            p.drawText(x + 24, y + 37, pct(c.share));
            x += 64;
        }
        p.setPen(QColor("#ffffff"));
        const QString head = r.app + "  (" + r.exe + ")  " + r.brand.color.name()
            + (r.brand.source == BrandColor::Fallback ? "  FALLBACK" : "")
            + "  colourful " + pct(r.brand.colourful);
        p.drawText(610, y + 28, head);
        p.setPen(QColor("#a0a0a0"));
        p.drawText(QRect(610, y + 34, w - 620, 20), Qt::AlignLeft, p.fontMetrics().elidedText(r.title, Qt::ElideRight, w - 620));
    }
    return img;
}

} // namespace

int main(int argc, char **argv)
{
    QGuiApplication app(argc, argv);
    QCommandLineParser cli;
    cli.addOption({ "png", "Where the picture goes.", "path" });
    cli.addOption({ "all", "Also windows tuck wouldn't stash." });
    cli.process(app);
    const QString png = cli.isSet("png") ? cli.value("png")
        : QDir(QCoreApplication::applicationDirPath()).filePath("border-color-spike.png");

    Windows windows;
    AppIcons icons;
    const QVariantList clients = windows.snapshot({}).value("clients").toList();

    // One row per app: windows of one app share an icon, so a colour.
    QList<Row> rows;
    QHash<QString, int> seen;
    for (const QVariant &v : clients) {
        const QVariantMap c = v.toMap();
        if (!cli.isSet("all") && !c.value("eligible").toBool()) continue;
        const QString exe = c.value("exe").toString();
        const QString appId = c.value("appId").toString();
        const QString key = appId.isEmpty() ? exe : appId;
        if (key.isEmpty() || seen.contains(key)) continue;
        seen.insert(key, int(rows.size()));
        Row r;
        r.exe = QFileInfo(exe).fileName();
        r.app = c.value("app").toString();
        r.title = c.value("title").toString();
        QSize size;
        r.icon = icons.requestImage(c.value("addr").toString() + '/' + exe, &size, QSize(64, 64));
        r.brand = BrandColor::fromIcon(r.icon, key);
        rows.append(r);

        QStringList runners;
        for (const auto &cand : r.brand.candidates) runners << cand.color.name() + ' ' + pct(cand.share);
        say(QString("%1  %2  raw %3  %4  colourful %5  [%6]  %7")
                .arg(r.brand.color.name(), r.brand.source == BrandColor::Fallback ? "fallback" : "icon    ",
                     r.brand.raw.name(), r.icon.isNull() ? "NO ICON " : "        ", pct(r.brand.colourful).rightJustified(4),
                     runners.join(", "), r.app + " (" + r.exe + ")"));
    }

    if (report(rows).save(png)) say("picture: " + QDir::toNativeSeparators(png));
    else say("could not save " + png);
    return 0;
}
