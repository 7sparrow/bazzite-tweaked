/*
    kstacks: helpers the stacks QML needs and the upstream Backend doesn't offer.
    Kept out of backend.cpp so the upstream files stay easy to rebase.

    SPDX-License-Identifier: GPL-2.0-or-later
*/
#pragma once

#include <QObject>
#include <QQmlEngine>
#include <QUrl>
#include <QVariantList>
#include <QVariantMap>
#include <QHash>
#include <QImage>

class KStacks2StackHelper : public QObject
{
    Q_OBJECT
    QML_NAMED_ELEMENT(StackHelper)   // own C++ name: one type registry per process (see backend.h)
    QML_SINGLETON

public:
    explicit KStacks2StackHelper(QObject *parent = nullptr);

    // "steam.desktop" for applications:steam.desktop, file:///…/steam.desktop, or a
    // window/launcher url the TasksModel reports; "" when it isn't an app.
    Q_INVOKABLE QString desktopId(const QUrl &url) const;

    // { exists, id, name, genericName, icon, comment, wmClass, program }
    Q_INVOKABLE QVariantMap appInfo(const QString &desktopId) const;

    // Every app shown in the KDE menu: [{ id, name, genericName, icon, category, keywords }]
    Q_INVOKABLE QVariantList allApps() const;

    // "<sid>" for a stack's own launcher entry applications:kstacks-stack-<sid>.desktop, else ""
    Q_INVOKABLE QString stackIdForUrl(const QUrl &url) const;

    // File name of a local, non-.desktop url (a window's executable as Plasma reports it), else ""
    Q_INVOKABLE QString fileName(const QUrl &url) const;

    // How big the icon's artwork looks in its square (0..1): the geometric mean of how far it
    // reaches (bounding box) and how much it covers (sqrt of the alpha-weighted area). Measured
    // once per icon at 96 px. Solid edge-to-edge icons (qBittorrent, Steam) score high, open or
    // padded ones (Konsole, Firefox) low; the task icons use it to look equally big.
    // Takes a QIcon (a task's decoration) or an icon name.
    Q_INVOKABLE qreal iconFill(const QVariant &icon) const;

    // The icon as an image of exactly edge x edge device pixels, shrunk with good filtering from a
    // big rendering (>= 256 px). A raster-only icon (Telegram: PNGs only) is otherwise drawn from
    // the nearest small PNG, e.g. 48 px shrunk to 45: blurry, and the small PNGs have less padding
    // than the big one iconFill measured, so it also looked too big. Vector icons look the same
    // either way, and Plasma recolours some (accent-coloured folders), so only raster icons (theme
    // icons drawn from a PNG/XPM at this size, and window-supplied pictures) are converted; the rest,
    // and symbolic icons, are returned unchanged.
    Q_INVOKABLE QVariant crispIcon(const QVariant &icon, int edge) const;

    // Fallback launch (normally the TasksModel launches, so the launch lands in place).
    Q_INVOKABLE void launch(const QString &desktopId) const;

private:
    mutable QHash<QString, qreal> m_fill;
    mutable QHash<QString, QImage> m_crisp;
    static QString program(const QString &exec);
};
