#pragma once

#include "core/Item.h"

#include <QString>

#include <optional>

// The calculator: a small recursive descent parser over the query. Nothing
// is ever handed to an evaluator, so a query can only ever be arithmetic.
//
// Grammar, loosest first:
//   expr    := term (('+' | '-') term)*
//   term    := unary (('*' | '/' | 'x') unary)*
//   unary   := ('-' | '+') unary | power
//   power   := postfix ('^' unary)?             right associative: 2^3^2 = 2^9
//   postfix := primary ('%' ('of' unary)?)?
//   primary := number | pi | e | function '(' expr ')' | '(' expr ')'
// so -2^2 = -4 and 2^-1 = 0.5, as in maths. There is no implicit
// multiplication: "2pi" and "2(3)" are errors, "2 x 3" and "2*pi" are not.
//
// Percent, the way pocket calculators do it:
//   "20% of 340" = 68           a share of something
//   "340 + 20%"  = 408          adds 20% of the left side (and "- 20%" takes it off)
//   "200 * 15%"  = 30           anywhere else, n% is n/100
// There is no modulo; '%' only ever means percent.
//
// Numbers take '.' or ',' as the decimal point ("1,5"), and an exponent
// ("1.5e3"). There are no thousands separators: "1,234" is 1.234, and
// "1 000" is two numbers, which is an error.
//
// A result that is not a finite number (1/0, sqrt(-1), 10^400) is no result
// at all: the query just does not show a calculation, the same as it does
// not while the user is halfway through typing "5/0.5".
struct CalcResult
{
    double value;
    QString text;   // what Enter copies: "15.5", no thousands separators
};

// nullopt for anything that is not clearly arithmetic: a lone number
// ("2024", "-5", "(5)", "5%"), a lone constant, words, app names ("Paint 3D",
// "7-Zip"). It takes at least one binary operator or function to count.
std::optional<CalcResult> calculate(const QString &query);

// Kind Calculation, key "calc:<expression>", title the result, subtitle
// "= <expression>", target the text Enter copies.
std::optional<Item> calcItem(const QString &query);

// Up to `significant` significant digits, no trailing zeros, '.' as the
// decimal point, no thousands separators; scientific ("1.5e20", "1e-7") when
// the number is too big or too small to read plainly (1e15 and up, below
// 1e-6). Below 1e15 the integer part is always written out in full.
QString formatNumber(double value, int significant = 12);
