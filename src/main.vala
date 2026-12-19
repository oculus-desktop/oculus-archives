/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

int main (string[] args) {
    // libarchive converts file names to and from the locale's encoding, which has to be able to hold them
    Intl.setlocale (LocaleCategory.ALL, "");
    if (!get_charset (null)) {
        Intl.setlocale (LocaleCategory.CTYPE, "C.UTF-8");
    }

    Intl.textdomain (GETTEXT_PACKAGE);
    Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");

    return new Archives.Application (Archives.Job.parse (args)).run ({ args[0] });
}

[CCode (cname = "GETTEXT_PACKAGE")]
extern const string GETTEXT_PACKAGE;
