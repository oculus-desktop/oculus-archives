/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

public class Archives.CompressChoice : Object {
    public WriteFormat format;
    public Level level;
    public string? password;

    public CompressChoice (WriteFormat format, Level level, string? password) {
        this.format = format;
        this.level = level;
        this.password = password;
    }
}

/* "Compress To → Other…": every format, how hard to try, and a password where the format takes one */
public class Archives.CompressDialog : Granite.Dialog {
    private GenericArray<WriteFormat> formats = WriteFormat.all ();
    private Gtk.DropDown format_choice;
    private Gtk.DropDown level_choice;
    private Gtk.PasswordEntry password_entry;

    public CompressDialog (Gtk.Application application, Gtk.Window? parent) {
        Object (application: application, transient_for: parent, modal: parent != null);
    }

    construct {
        title = _("Compress");
        resizable = false;

        string[] labels = {};
        for (int i = 0; i < formats.length; i++) {
            labels += formats[i].label;
        }

        format_choice = new Gtk.DropDown.from_strings (labels);
        level_choice = new Gtk.DropDown.from_strings ({ _("Fast"), _("Normal"), _("Smallest") }) { selected = 1 };
        password_entry = new Gtk.PasswordEntry () {
            show_peek_icon = true,
            activates_default = true,
            hexpand = true
        };
        password_entry.placeholder_text = _("Optional");

        var grid = new Gtk.Grid () {
            row_spacing = 6,
            column_spacing = 12,
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 12,
            width_request = 340
        };
        add_row (grid, 0, _("Format:"), format_choice);
        add_row (grid, 1, _("Compression:"), level_choice);
        add_row (grid, 2, _("Password:"), password_entry);
        get_content_area ().append (grid);

        add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        add_button (_("Choose Location…"), Gtk.ResponseType.ACCEPT).add_css_class (Granite.CssClass.SUGGESTED);
        set_default_response (Gtk.ResponseType.ACCEPT);

        format_choice.notify["selected"].connect (() => {
            password_entry.sensitive = formats[(int) format_choice.selected].encrypts;
        });
    }

    private void add_row (Gtk.Grid grid, int row, string label, Gtk.Widget widget) {
        grid.attach (new Gtk.Label (label) { xalign = 1, mnemonic_widget = widget }, 0, row);
        widget.hexpand = true;
        grid.attach (widget, 1, row);
    }

    public async CompressChoice? ask () {
        CompressChoice? choice = null;
        SourceFunc resume = ask.callback;
        response.connect ((id) => {
            if (id == Gtk.ResponseType.ACCEPT) {
                var format = formats[(int) format_choice.selected];
                var password = format.encrypts && password_entry.text != "" ? password_entry.text : null;
                choice = new CompressChoice (format, (Level) level_choice.selected, password);
            }

            destroy ();
            Idle.add ((owned) resume);
        });
        present ();
        yield;
        return choice;
    }
}
