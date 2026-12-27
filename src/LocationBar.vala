/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Files' location bar: the folders of the archive to here as breadcrumbs */
public class Archives.LocationBar : Gtk.Box {
    private Marble.NavigationBar bar;
    private Marble.Breadcrumbs crumbs;
    private string folder = "";

    /* A crumb was clicked */
    public signal void navigate (string folder);

    construct {
        hexpand = true;

        crumbs = new Marble.Breadcrumbs () { focus_crumbs = true };
        crumbs.activated.connect ((index) => navigate (path_to (index)));

        bar = new Marble.NavigationBar () {
            fill_header = true,
            flat = true,
            show_left_button = false,
            show_right_button = false,
            editable = false,
            content = crumbs
        };
        append (bar);
    }

    /* The header keeps the height it has without the bar, which the dark style draws taller */
    public override void css_changed (Gtk.CssStyleChange change) {
        base.css_changed (change);
        var text = get_color ();
        bar.header_height = text.red + text.green + text.blue > 1.5f ? 47 : 46;
    }

    /* The folder a crumb stands for: the first one is the archive itself */
    private string path_to (int index) {
        string[] parts = {};
        for (var i = 1; i <= index; i++) {
            parts += crumbs.get_crumb (i).label;
        }

        return string.joinv ("/", parts);
    }

    /* @archive is the open archive's name, or null when there is none */
    public void show_folder (string? archive, string to) {
        folder = to;

        Marble.Crumb[] path = {};
        if (archive != null) {
            path += new Marble.Crumb (archive, new ThemedIcon ("package-x-generic"));
            foreach (unowned var part in folder.split ("/")) {
                if (part != "") {
                    path += new Marble.Crumb (part);
                }
            }
        }
        crumbs.set_crumbs (path);
    }
}
