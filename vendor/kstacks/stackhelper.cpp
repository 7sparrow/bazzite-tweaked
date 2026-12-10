/*
    SPDX-License-Identifier: GPL-2.0-or-later
*/
#include "stackhelper.h"

#include <KApplicationTrader>
#include <KIO/ApplicationLauncherJob>
#include <KService>
#include <KIconLoader>

#include <QFileInfo>
#include <QIcon>
#include <QImage>
#include <QPainter>
#include <cmath>
#include <QHash>
#include <QProcess>

using namespace Qt::StringLiterals;

KStacks2StackHelper::KStacks2StackHelper(QObject *parent)
    : QObject(parent)
{
}

QString KStacks2StackHelper::desktopId(const QUrl &url) const
{
    if (url.isEmpty()) {
        return {};
    }
    if (url.scheme() == "applications"_L1) {
        return url.path();
    }
    if (url.scheme() == "preferred"_L1) {
        // Plasma's "preferred app" pins (preferred://browser, preferred://filemanager, …):
        // the app they stand for, as the Task Manager itself resolves them
        static const QHash<QString, QString> types{{u"browser"_s, u"x-scheme-handler/http"_s},
                                                   {u"filemanager"_s, u"inode/directory"_s},
                                                   {u"mailer"_s, u"x-scheme-handler/mailto"_s},
                                                   {u"imageviewer"_s, u"image/png"_s},
                                                   {u"musicplayer"_s, u"audio/mpeg"_s},
                                                   {u"textEditor"_s, u"text/plain"_s}};
        const QString type = types.value(url.host());
        const KService::Ptr s = type.isEmpty() ? KService::Ptr() : KApplicationTrader::preferredService(type);
        return s ? s->storageId() : QString();
    }
    if (url.isLocalFile() && url.path().endsWith(".desktop"_L1)) {
        const QString path = url.toLocalFile();
        if (const KService::Ptr s = KService::serviceByDesktopPath(path)) {
            return s->storageId();
        }
        return QFileInfo(path).fileName();
    }
    return {};
}

// The program a desktop entry's Exec runs, as a file name ("lsfg-vk-ui" for
// "env FOO=1 /usr/bin/lsfg-vk-ui %U"). Plasma reports a window it can't match to an app with
// its executable's url, so this is how such a window is still recognised.
QString KStacks2StackHelper::program(const QString &exec)
{
    const QStringList parts = QProcess::splitCommand(exec);
    int i = 0;
    if (i < parts.size() && QFileInfo(parts[i]).fileName() == "env"_L1) {
        ++i;
        while (i < parts.size() && (parts[i].contains(u'=') || parts[i].startsWith(u'-'))) {
            ++i;
        }
    }
    return i < parts.size() ? QFileInfo(parts[i]).fileName() : QString();
}

QString KStacks2StackHelper::fileName(const QUrl &url) const
{
    return url.isLocalFile() && !url.path().endsWith(".desktop"_L1) ? QFileInfo(url.toLocalFile()).fileName() : QString();
}

QVariantMap KStacks2StackHelper::appInfo(const QString &desktopId) const
{
    QVariantMap m{{u"exists"_s, false}, {u"id"_s, desktopId}};
    const KService::Ptr s = desktopId.isEmpty() ? KService::Ptr() : KService::serviceByStorageId(desktopId);
    if (!s || !s->isValid()) {
        return m;
    }
    m[u"exists"_s] = true;
    m[u"name"_s] = s->name();
    m[u"genericName"_s] = s->genericName();
    m[u"icon"_s] = s->icon();
    m[u"comment"_s] = s->comment();
    m[u"wmClass"_s] = s->property<QString>(u"StartupWMClass"_s);
    m[u"program"_s] = program(s->exec());
    return m;
}

QVariantList KStacks2StackHelper::allApps() const
{
    const auto services = KApplicationTrader::query([](const KService::Ptr &s) {
        return !s->noDisplay() && !s->storageId().startsWith("kstacks-"_L1);
    });
    QVariantList out;
    for (const KService::Ptr &s : services) {
        const QStringList cats = s->categories();
        static const QStringList main{u"AudioVideo"_s, u"Development"_s, u"Education"_s, u"Game"_s, u"Graphics"_s,
                                      u"Network"_s, u"Office"_s, u"Science"_s, u"Settings"_s, u"System"_s, u"Utility"_s};
        QString category;
        for (const QString &c : cats) {
            if (main.contains(c)) {
                category = c;
                break;
            }
        }
        out.append(QVariantMap{{u"id"_s, s->storageId()},
                               {u"name"_s, s->name()},
                               {u"genericName"_s, s->genericName()},
                               {u"icon"_s, s->icon()},
                               {u"category"_s, category},
                               {u"keywords"_s, s->keywords().join(u' ')}});
    }
    std::sort(out.begin(), out.end(), [](const QVariant &a, const QVariant &b) {
        return a.toMap().value(u"name"_s).toString().localeAwareCompare(b.toMap().value(u"name"_s).toString()) < 0;
    });
    return out;
}

QString KStacks2StackHelper::stackIdForUrl(const QUrl &url) const
{
    // A stack without a base app is the launcher entry applications:kstacks-stack-<sid>.desktop.
    // No such file exists: the TasksModel keeps the row anyway, the widget draws it.
    const QString id = url.scheme() == "applications"_L1 ? url.path() : QString();
    if (!id.startsWith("kstacks-stack-"_L1) || !id.endsWith(".desktop"_L1)) {
        return {};
    }
    return id.mid(14, id.size() - 14 - 8);
}

void KStacks2StackHelper::launch(const QString &desktopId) const
{
    const KService::Ptr s = KService::serviceByStorageId(desktopId);
    if (!s) {
        return;
    }
    auto *job = new KIO::ApplicationLauncherJob(s);
    job->start();
}

QVariant KStacks2StackHelper::crispIcon(const QVariant &icon, int edge) const
{
    if (edge <= 0) {
        return icon;
    }
    QIcon i;
    QString key;
    if (icon.canConvert<QIcon>() && icon.metaType() == QMetaType::fromType<QIcon>()) {
        i = icon.value<QIcon>();
        key = i.name().isEmpty() ? u"#"_s + QString::number(i.cacheKey()) : i.name();
    } else {
        key = icon.toString();
        i = QIcon::fromTheme(key);
    }
    if (key.isEmpty() || i.isNull() || key.endsWith("-symbolic"_L1)) {
        return icon;
    }
    if (!i.name().isEmpty() || !key.startsWith(u'#')) {
        // a theme icon: only when Plasma would draw it from a raster file at this size. Vector
        // ones stay with Plasma, which recolours them (Breeze folders follow the accent colour).
        const QString path = KIconLoader::global()->iconPath(i.name().isEmpty() ? key : i.name(), -edge, true);
        if (!path.endsWith(".png"_L1, Qt::CaseInsensitive) && !path.endsWith(".xpm"_L1, Qt::CaseInsensitive)) {
            return icon;
        }
    }
    const QString ck = key + u'@' + QString::number(edge);
    if (const auto it = m_crisp.constFind(ck); it != m_crisp.cend()) {
        return *it;
    }
    const int big = qMax(256, edge * 4);
    const QImage src = i.pixmap(QSize(big, big), 1.0).toImage().convertToFormat(QImage::Format_ARGB32_Premultiplied);
    if (src.isNull()) {
        return icon;
    }
    QImage out = src.width() == edge && src.height() == edge
        ? src : src.scaled(edge, edge, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (out.width() != edge || out.height() != edge) {   // not square: centre it in the square
        QImage sq(edge, edge, QImage::Format_ARGB32_Premultiplied);
        sq.fill(Qt::transparent);
        QPainter pt(&sq);
        pt.drawImage((edge - out.width()) / 2, (edge - out.height()) / 2, out);
        pt.end();
        out = sq;
    }
    if (m_crisp.size() > 400) {
        m_crisp.clear();   // panel resizes add sizes; start over now and then
    }
    m_crisp.insert(ck, out);
    return out;
}

qreal KStacks2StackHelper::iconFill(const QVariant &icon) const
{
    QIcon i;
    QString key;
    if (icon.canConvert<QIcon>() && icon.metaType() == QMetaType::fromType<QIcon>()) {
        i = icon.value<QIcon>();
        key = i.name().isEmpty() ? u"#"_s + QString::number(i.cacheKey()) : i.name();
    } else {
        key = icon.toString();
        i = QIcon::fromTheme(key);
    }
    if (key.isEmpty() || i.isNull()) {
        return 1.0;
    }
    if (const auto it = m_fill.constFind(key); it != m_fill.cend()) {
        return *it;
    }
    const int n = 96;
    const QImage img = i.pixmap(n, n).toImage().convertToFormat(QImage::Format_ARGB32);
    qreal covered = 0;   // alpha-weighted
    int x0 = img.width(), y0 = img.height(), x1 = -1, y1 = -1;
    for (int y = 0; y < img.height(); ++y) {
        const QRgb *line = reinterpret_cast<const QRgb *>(img.constScanLine(y));
        for (int x = 0; x < img.width(); ++x) {
            covered += qAlpha(line[x]) / 255.0;
            if (qAlpha(line[x]) > 40) {
                x0 = qMin(x0, x);
                x1 = qMax(x1, x);
                y0 = qMin(y0, y);
                y1 = qMax(y1, y);
            }
        }
    }
    const int side = qMax(img.width(), img.height());
    const qreal box = (x1 < 0 || side == 0) ? 1.0 : qreal(qMax(x1 - x0 + 1, y1 - y0 + 1)) / side;
    // how big it looks: how far the artwork reaches (box) and how much of the square it covers
    // (solid circles look bigger than open shapes of the same width), equally weighted
    const qreal area = std::sqrt(covered / (qreal(img.width()) * img.height()));
    const qreal fill = std::sqrt(box * area);
    m_fill.insert(key, fill);
    return fill;
}
