#pragma once

#include "core/Item.h"

#include <optional>

// A query that is a web address: "github.com", "https://example.com/a?b",
// "www.svt.se", "localhost:3000", "192.168.1.1/admin". Pure parsing, no
// network.
//
// The item: kind Url, key "url:<target>", title the address as shown (no
// scheme, no trailing slash: "github.com/qt"), subtitle "Open in browser",
// icon "glyph:E774" (Pocket swaps in the favicon once there is one), target
// the URL to open (https:// unless the query named a scheme; http:// for
// localhost and IP addresses), data "host" (lower case, no "www.") and
// "strong".
//
// Strong means unmistakably an address: a scheme, "www.", a port, a path, an
// IP, localhost, or a host whose top-level domain is a common web one (com
// net org io dev app se ...). Weak is a bare name.tld whose tld is also a
// common file extension ("readme.md", "setup.py", "notes.zip"): that may be
// a file, so it never pushes other matches aside.
std::optional<Item> urlItem(const QString &query);
