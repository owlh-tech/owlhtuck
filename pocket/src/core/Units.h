#pragma once

#include "core/Item.h"

#include <QString>

#include <optional>

struct Rates;

// The answer of a unit or currency conversion.
struct Converted
{
    double value;
    QString unit;     // the target unit's symbol: "mi", "°C", "SEK"
    QString text;     // the plain number Enter copies: "3.10686", "1052.40"
    QString detail;   // "1 km = 0.621371 mi", "1 USD = 10.52 SEK"
    QString from;     // what was converted, normalized: "5 km", "100 USD" (the item's subtitle)
};

// Length, mass, temperature, volume, area, speed, data size and time:
//   "5 km in miles", "5 km to mi", "5km in mi", "72 f in c", "72°F to C"
//   "5 km" alone converts to a sensible default (the table in Units.cpp:
//   metric to imperial and back, decimal data sizes to binary and back)
// Case does not matter, so "MB" and "mb" are both megabytes. "m" is metres;
// minutes are "min". "in" is inches unless it sits between two units
// ("5 in in cm"). Results carry 6 significant digits.
std::optional<Converted> convertUnits(const QString &query);

// Units first, then currency. Kind Conversion, key "convert:<query, lower
// case, single spaces>", title "3.10686 mi", subtitle what was asked for
// ("5 km", "100 USD"), target the plain number. Currency adds "rateDate".
std::optional<Item> conversionItem(const QString &query, const Rates &rates, const QString &home);
