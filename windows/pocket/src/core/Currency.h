#pragma once

#include "core/Units.h"

#include <QByteArray>
#include <QDate>
#include <QHash>
#include <QString>

#include <optional>

// Euro reference rates: how many of each currency one euro buys, as the
// ECB publishes them. EUR itself is not in the table; it is 1.0.
struct Rates
{
    QDate date;
    QHash<QString, double> perEur;
};

// https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml. nullopt
// for anything that is not that feed (a captive portal, an error page, a
// truncated download).
std::optional<Rates> parseEcbXml(const QByteArray &xml);

// "100 usd in sek", "100 usd to sek", "$100", "10€", "100 kr" (the home
// krona, when home is SEK, NOK, DKK or ISK). Codes are any the rates know,
// plus EUR. Without a target it converts to `home`; from home it converts to
// EUR (and from EUR, when EUR is home, to USD). Cross rates go via EUR.
// Results carry two decimals ("1052.40"), or 3 significant digits below 1.
std::optional<Converted> convertCurrency(const QString &query, const Rates &rates, const QString &home);
