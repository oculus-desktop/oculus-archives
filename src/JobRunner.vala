/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Runs extracting and compressing on another thread, with a progress dialog and the questions that come up */
public class Archives.JobRunner : Object {
    public delegate void Work (Operation operation) throws Error;

    private Gtk.Application application;
    private Gtk.Window? parent;

    public JobRunner (Gtk.Application application, Gtk.Window? parent) {
        this.application = application;
        this.parent = parent;
    }

    private class Progress : Granite.Dialog {
        public Gtk.ProgressBar bar = new Gtk.ProgressBar ();
        public Gtk.Label heading = new Gtk.Label ("") { xalign = 0, wrap = true, max_width_chars = 40 };
        public Gtk.Label detail = new Gtk.Label ("") {
            xalign = 0, ellipsize = Pango.EllipsizeMode.MIDDLE, width_chars = 40, max_width_chars = 40
        };
        public Gtk.Button button;

        construct {
            title = _("Archives");
            resizable = false;
            heading.add_css_class ("title-4");
            detail.add_css_class (Granite.CssClass.DIM);
            detail.add_css_class (Granite.CssClass.SMALL);

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                margin_start = 12,
                margin_end = 12,
                margin_bottom = 12,
                valign = Gtk.Align.CENTER
            };
            box.append (heading);
            box.append (bar);
            box.append (detail);

            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            row.append (new Gtk.Image.from_icon_name (Application.ID) { pixel_size = 48, margin_start = 12 });
            row.append (box);
            get_content_area ().append (row);

            button = (Gtk.Button) add_button (_("Cancel"), Gtk.ResponseType.CANCEL);
        }
    }

    /*
     * What a file chooser goes over. A job of its own has no window then, and the desktop warns about an app running
     * in the background with nothing to show, so it gets one that says what it is waiting for.
     */
    private Gtk.Window show_waiting (string heading, string detail) {
        if (parent != null) {
            return parent;
        }

        var dialog = new Progress () { application = application };
        dialog.heading.label = heading;
        dialog.detail.label = detail;
        dialog.bar.visible = false;
        dialog.button.visible = false;
        dialog.close_request.connect (() => true);
        dialog.present ();
        return dialog;
    }

    private void done_waiting (Gtk.Window window) {
        if (window != parent) {
            window.destroy ();
        }
    }

    /*
     * False when it was cancelled or failed. A wrong or missing password is asked for and the work run again,
     * so @work must leave nothing behind when it throws.
     */
    public async bool run (string heading, owned Work work, string? password = null) {
        var dialog = new Progress () {
            application = application,
            transient_for = parent,
            modal = parent != null
        };
        dialog.heading.label = heading;

        var operation = new Operation () { password = password };
        operation.set_progress_func ((fraction, current) => {
            var name = current.make_valid ();
            Idle.add (() => {
                if (fraction < 0) {
                    dialog.bar.pulse ();
                } else {
                    dialog.bar.fraction = fraction;
                }

                dialog.detail.label = name;
                return Source.REMOVE;
            });
        });
        operation.set_conflict_func (conflict_func (dialog, operation.cancellable));

        var responded = dialog.response.connect (() => operation.cancellable.cancel ());
        var closing = dialog.close_request.connect (() => {
            operation.cancellable.cancel ();
            return true;
        });
        dialog.present ();
        application.hold ();

        // Being told to stop (a logout) cancels, so that partial output is removed
        var signal_id = Unix.signal_add (Posix.Signal.TERM, () => {
            operation.cancellable.cancel ();
            return Source.CONTINUE;
        });

        var succeeded = false;
        var wrong = false;
        while (true) {
            Error? failure = null;
            SourceFunc resume = run.callback;
            var thread = new Thread<void> ("archive", () => {
                try {
                    work (operation);
                } catch (Error e) {
                    failure = e;
                }

                Idle.add ((owned) resume);
            });
            yield;
            thread.join ();

            if (failure is ArchiveError.PASSWORD && !operation.cancellable.is_cancelled ()) {
                var answer = yield ask_password (dialog, heading, wrong || operation.password != null);
                if (answer != null) {
                    operation.password = answer;
                    wrong = true;
                    continue;
                }
            } else if (failure != null && !(failure is IOError.CANCELLED)) {
                dialog.disconnect (responded);
                yield show_message (dialog, _("This could not be finished"), failure.message);
                responded = 0;
            } else if (failure == null) {
                succeeded = true;
                if (operation.unsafe_entries > 0) {
                    dialog.disconnect (responded);
                    responded = 0;
                    yield show_message (dialog, _("Some items were left out"), ngettext (
                        "%d item would have been written outside the chosen folder.",
                        "%d items would have been written outside the chosen folder.",
                        operation.unsafe_entries
                    ).printf (operation.unsafe_entries));
                }
            }

            break;
        }

        if (responded != 0) {
            dialog.disconnect (responded);
        }

        Source.remove (signal_id);
        dialog.disconnect (closing);
        dialog.destroy ();
        application.release ();
        return succeeded;
    }

    private async void show_message (Progress dialog, string heading, string text) {
        dialog.heading.label = heading;
        dialog.detail.label = text;
        dialog.detail.ellipsize = Pango.EllipsizeMode.NONE;
        dialog.detail.wrap = true;
        dialog.detail.selectable = true;
        dialog.bar.visible = false;
        dialog.button.label = _("Close");

        SourceFunc resume = show_message.callback;
        var id = dialog.response.connect (() => Idle.add ((owned) resume));
        yield;
        dialog.disconnect (id);
    }

    private async string? ask_password (Gtk.Window over, string heading, bool wrong) {
        var dialog = new Granite.MessageDialog (
            wrong ? _("Wrong password") : _("Password required"), heading,
            new ThemedIcon ("dialog-password"), Gtk.ButtonsType.CANCEL
        ) {
            transient_for = over,
            modal = true
        };
        var entry = new Gtk.PasswordEntry () { show_peek_icon = true, activates_default = true };
        dialog.custom_bin.append (entry);
        dialog.add_button (_("Unlock"), Gtk.ResponseType.ACCEPT).add_css_class (Granite.CssClass.SUGGESTED);
        dialog.set_default_response (Gtk.ResponseType.ACCEPT);

        string? answer = null;
        SourceFunc resume = ask_password.callback;
        dialog.response.connect ((response) => {
            if (response == Gtk.ResponseType.ACCEPT) {
                answer = entry.text;
            }

            dialog.destroy ();
            Idle.add ((owned) resume);
        });
        dialog.present ();
        entry.grab_focus ();
        yield;
        return answer;
    }

    /* Asked on the worker thread, answered on the main one */
    private ConflictFunc conflict_func (Gtk.Window over, Cancellable cancellable) {
        Conflict? always = null;

        return (name) => {
            if (always != null) {
                return always;
            }

            var answers = new AsyncQueue<int> ();
            var every = false;
            Idle.add (() => {
                var dialog = new Granite.MessageDialog (
                    _("Replace “%s”?").printf (name),
                    _("There is already an item with this name in the folder."),
                    new ThemedIcon ("dialog-warning"), Gtk.ButtonsType.NONE
                ) {
                    transient_for = over,
                    modal = true
                };
                var all = new Gtk.CheckButton.with_label (_("Do this for all items"));
                dialog.custom_bin.append (all);
                dialog.add_button (_("Skip"), 1);
                dialog.add_button (_("Keep Both"), 2);
                dialog.add_button (_("Replace"), 3).add_css_class (Granite.CssClass.DESTRUCTIVE);
                dialog.response.connect ((response) => {
                    every = all.active;
                    dialog.destroy ();
                    answers.push (response > 0 ? response : -1);
                });
                dialog.present ();
                return Source.REMOVE;
            });

            var answer = answers.pop ();
            if (answer < 0) {
                cancellable.cancel ();
                cancellable.set_error_if_cancelled ();
            }

            var conflict = answer == 1 ? Conflict.SKIP : answer == 3 ? Conflict.REPLACE : Conflict.KEEP_BOTH;
            if (every) {
                always = conflict;
            }

            return conflict;
        };
    }

    public async bool extract (File archive, File destination, owned string[]? selection, string? password = null) {
        return yield run (_("Extracting “%s”").printf (archive.get_basename ()), (operation) => {
            new ArchiveFile (archive).extract (destination, selection, operation);
        }, password);
    }

    public static async File? choose_folder (Gtk.Window? parent, File beside) {
        var chooser = new Gtk.FileDialog () {
            title = _("Extract To"),
            accept_label = _("Extract"),
            initial_folder = Portals.host_folder (beside)
        };

        try {
            return yield chooser.select_folder (parent, null);
        } catch (Error e) {
            debug (e.message);
            return null;
        }
    }

    /* Several archives each get a folder of their own in the chosen one */
    public async void extract_to (owned File[] archives) {
        application.hold ();
        var waiting = show_waiting (_("Extract To"), _("Choose a folder"));
        var folder = yield choose_folder (waiting, archives[0]);
        done_waiting (waiting);
        if (folder != null) {
            // Without a window this is a job of its own, and the folder is only needed until it ends
            if (parent == null) {
                Portals.release (folder);
            }

            foreach (var archive in archives) {
                var destination = folder;
                if (archives.length > 1) {
                    destination = Paths.unused (folder, Paths.base_name (archive.get_basename ()));
                    try {
                        destination.make_directory ();
                    } catch (Error e) {
                        warning (e.message);
                        continue;
                    }
                }

                yield extract (archive, destination, null);
            }
        }

        application.release ();
    }

    /*
     * With @format_id the Save dialog comes straight up; without it, the format and password are asked for first.
     * Returns the new archive, or null.
     */
    public async File? compress (owned File[] inputs, string? format_id) {
        application.hold ();
        var choice = format_id != null && WriteFormat.by_id (format_id) != null
            ? new CompressChoice (WriteFormat.by_id (format_id), Level.NORMAL, null)
            : yield new CompressDialog (application, parent).ask ();

        File? target = null;
        if (choice != null) {
            var name = _("Archive");
            if (inputs.length == 1) {
                name = inputs[0].query_file_type (FileQueryInfoFlags.NONE) == FileType.DIRECTORY
                    ? inputs[0].get_basename () : Paths.base_name (inputs[0].get_basename ());
            }

            var chooser = new Gtk.FileDialog () {
                title = _("Save Archive"),
                initial_name = "%s.%s".printf (name, choice.format.id),
                initial_folder = Portals.host_folder (inputs[0])
            };

            var waiting = show_waiting (_("Save Archive"), _("Choose a name and a folder"));
            try {
                target = yield chooser.save (waiting, null);
            } catch (Error e) {
                debug (e.message);
            }

            done_waiting (waiting);
        }

        if (target != null) {
            if (parent == null) {
                Portals.release (target);
            }

            var done = yield run (_("Compressing to “%s”").printf (target.get_basename ()), (operation) => {
                new Writer ().create (target, inputs, choice.format.id, choice.level, operation);
            }, choice.password);

            if (!done) {
                target = null;
            }
        }

        application.release ();
        return target;
    }
}
