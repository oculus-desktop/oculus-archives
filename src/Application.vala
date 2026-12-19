/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* What the command line asks for. A job runs in a process of its own, which ends with it. */
public class Archives.Job : Object {
    public enum Kind {
        OPEN,
        EXTRACT_HERE,
        EXTRACT_TO,
        COMPRESS
    }

    public Kind kind = Kind.OPEN;
    public string? format = null;
    public File[] files = {};

    public static Job parse (string[] args) {
        var job = new Job ();
        File[] files = {};

        for (int i = 1; i < args.length; i++) {
            unowned var argument = args[i];
            if (argument == "--extract-here") {
                job.kind = Kind.EXTRACT_HERE;
            } else if (argument == "--extract-to") {
                job.kind = Kind.EXTRACT_TO;
            } else if (argument == "--compress") {
                job.kind = Kind.COMPRESS;
            } else if (argument.has_prefix ("--compress=")) {
                job.kind = Kind.COMPRESS;
                job.format = argument.substring ("--compress=".length);
            } else {
                files += File.new_for_commandline_arg (argument);
            }
        }

        job.files = files;
        return job;
    }
}

public class Archives.Application : Gtk.Application {
    public const string ID = "com.oculusdesktop.archives";

    private Job job;

    public Application (Job job) {
        // A job must not be handed to a window that is already open: its process ending is what ends its access
        Object (
            application_id: ID,
            flags: job.kind == Job.Kind.OPEN ? ApplicationFlags.HANDLES_OPEN : ApplicationFlags.NON_UNIQUE
        );
        this.job = job;
    }

    protected override void startup () {
        base.startup ();
        Granite.init ();
        Gtk.Window.set_default_icon_name (ID);

        var quit_action = new SimpleAction ("quit", null);
        quit_action.activate.connect (() => {
            // Each window decides: one with a job running stays until it is done
            foreach (var window in get_windows ().copy ()) {
                window.close ();
            }
        });
        add_action (quit_action);
        set_accels_for_action ("app.quit", { "<Control>q" });
        set_accels_for_action ("window.close", { "<Control>w" });
        set_accels_for_action ("win.open", { "<Control>o" });
        set_accels_for_action ("win.new", { "<Control>n" });
        set_accels_for_action ("win.search", { "<Control>f" });
        set_accels_for_action ("win.back", { "<Alt>Left" });
        set_accels_for_action ("win.forward", { "<Alt>Right" });
        set_accels_for_action ("win.up", { "<Alt>Up" });
        set_accels_for_action ("win.view-mode::grid", { "<Control>1" });
        set_accels_for_action ("win.view-mode::list", { "<Control>2" });
    }

    protected override void activate () {
        if (job.kind == Job.Kind.OPEN) {
            if (job.files.length > 0) {
                foreach (var file in job.files) {
                    new MainWindow (this).open_archive (file);
                }

                job.files = {};
            } else if (active_window != null) {
                active_window.present ();
            } else {
                new MainWindow (this).present ();
            }

            return;
        }

        hold ();
        run_job.begin ((obj, res) => {
            run_job.end (res);
            release ();
        });
    }

    protected override void open (File[] files, string hint) {
        foreach (var file in files) {
            new MainWindow (this).open_archive (file);
        }
    }

    private async void run_job () {
        if (job.files.length == 0) {
            return;
        }

        var runner = new JobRunner (this, null);
        switch (job.kind) {
            case Job.Kind.EXTRACT_HERE:
                // The folder Contractor made beside the archive is the last argument. Without one, ask.
                if (job.files.length == 2 && job.files[1].query_file_type (FileQueryInfoFlags.NONE) == FileType.DIRECTORY) {
                    yield runner.extract (job.files[0], job.files[1], null);
                } else {
                    yield runner.extract_to (job.files);
                }
                break;
            case Job.Kind.EXTRACT_TO:
                yield runner.extract_to (job.files);
                break;
            default:
                yield runner.compress (job.files, job.format);
                break;
        }
    }
}
