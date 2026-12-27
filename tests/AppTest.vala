/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The window and the job dialogs, driven the way a person would, on real archives */

using Archives;

private Gtk.Application application;

private delegate bool Condition ();

private void settle (uint ms = 50) {
    var loop = new MainLoop ();
    Timeout.add (ms, () => {
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
}

private void wait_for (Condition condition, string what) {
    var deadline = get_monotonic_time () + 20 * TimeSpan.SECOND;
    while (!condition ()) {
        if (get_monotonic_time () > deadline) {
            error ("Timed out waiting for %s", what);
        }

        settle (20);
    }
}

/* Each case's own folder, holding every folder it makes, and removed afterwards */
private string scratch;

private void scratch_up () {
    try {
        scratch = DirUtils.make_tmp ("archives-test-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
}

private void scratch_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (scratch == null) {
        return;
    }

    try {
        new Subprocess (SubprocessFlags.NONE, "rm", "-rf", scratch).wait_check ();
    } catch (Error e) {
        error (e.message);
    }
    scratch = null;
}

private File temporary () {
    var path = DirUtils.mkdtemp (Path.build_filename (scratch, "XXXXXX"));
    assert_nonnull (path);
    return File.new_for_path (path);
}

/* A window of the case's own, closed again afterwards */
private MainWindow window;

private void window_up () {
    scratch_up ();
    window = new MainWindow (application);
}

private void window_down () {
    // GLib also calls this for a case it frees without having run it (-p, a subprocess)
    if (window == null) {
        return;
    }

    window.destroy ();
    window = null;
    scratch_down ();
}

private void put (File file, string text) {
    try {
        file.replace_contents (text.data, null, false, FileCreateFlags.NONE, null);
    } catch (Error e) {
        error (e.message);
    }
}

private string contents (File file) {
    try {
        uint8[] data;
        file.load_contents (null, out data, null);
        return (string) data;
    } catch (Error e) {
        return "";
    }
}

/* An archive of Sample/a.txt and Sample/sub/b.txt */
private File make_archive (string format, string? password = null) {
    try {
        var work = temporary ();
        var folder = work.get_child ("Sample");
        folder.make_directory ();
        put (folder.get_child ("a.txt"), "hello\n");
        folder.get_child ("sub").make_directory ();
        put (folder.get_child ("sub").get_child ("b.txt"), "below\n");
        var archive = work.get_child ("out." + format);
        new Writer ().create (archive, { folder }, format, Level.NORMAL, new Operation () { password = password });
        return archive;
    } catch (Error e) {
        error (e.message);
    }
}

private void collect (Gtk.Widget widget, Type type, GenericArray<Gtk.Widget> into) {
    if (widget.get_type ().is_a (type)) {
        into.add (widget);
    }

    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect (child, type, into);
    }
}

private GenericArray<Gtk.Widget> all (Gtk.Widget root, Type type) {
    var found = new GenericArray<Gtk.Widget> ();
    collect (root, type, found);
    return found;
}

private bool has_label (Gtk.Widget root, string text) {
    foreach (var widget in all (root, typeof (Gtk.Label))) {
        if (((Gtk.Label) widget).label == text) {
            return true;
        }
    }

    return false;
}

/* The shown dialog that says @text, if there is one */
private Gtk.Dialog? dialog_saying (string text) {
    var windows = Gtk.Window.list_toplevels ();
    foreach (unowned var window in windows) {
        if (window is Gtk.Dialog && window.visible && has_label (window, text)) {
            return (Gtk.Dialog) window;
        }
    }

    return null;
}

private Gtk.Button? button_saying (Gtk.Widget root, string text) {
    foreach (var widget in all (root, typeof (Gtk.Button))) {
        if (((Gtk.Button) widget).label == text) {
            return (Gtk.Button) widget;
        }
    }

    return null;
}

private void press (string dialog, string button) {
    wait_for (() => dialog_saying (dialog) != null, dialog);
    button_saying (dialog_saying (dialog), button).clicked ();
}

private bool extract (File archive, File destination, string? password = null) {
    var loop = new MainLoop ();
    var succeeded = false;
    new JobRunner (application, null).extract.begin (archive, destination, null, password, (obj, res) => {
        succeeded = ((JobRunner) obj).extract.end (res);
        loop.quit ();
    });
    loop.run ();
    return succeeded;
}

private void command_line_says_what_to_do () {
    var job = Job.parse ({ "archives", "/tmp/a.zip" });
    assert_true (job.kind == Job.Kind.OPEN);
    assert_cmpint (job.files.length, CompareOperator.EQ, 1);
    assert_cmpstr (job.files[0].get_path (), CompareOperator.EQ, "/tmp/a.zip");

    assert_true (Job.parse ({ "archives", "--extract-here", "a" }).kind == Job.Kind.EXTRACT_HERE);
    assert_true (Job.parse ({ "archives", "--extract-to", "a" }).kind == Job.Kind.EXTRACT_TO);
    assert_null (Job.parse ({ "archives", "--compress", "a" }).format);
    job = Job.parse ({ "archives", "--compress=tar.xz", "a", "b" });
    assert_true (job.kind == Job.Kind.COMPRESS);
    assert_cmpstr (job.format, CompareOperator.EQ, "tar.xz");
    assert_cmpint (job.files.length, CompareOperator.EQ, 2);
}

private void extracting_asks_about_what_is_there () {
    var archive = make_archive ("zip");
    var destination = temporary ();
    assert_true (extract (archive, destination));
    var file = destination.get_child ("Sample").get_child ("a.txt");
    assert_cmpstr (contents (file), CompareOperator.EQ, "hello\n");

    /* Each answer, chosen for every clash of the run */
    foreach (unowned var answer in new string[] { "Skip", "Replace" }) {
        put (file, "mine\n");
        var done = false;
        var succeeded = false;
        new JobRunner (application, null).extract.begin (archive, destination, null, null, (obj, res) => {
            succeeded = ((JobRunner) obj).extract.end (res);
            done = true;
        });
        wait_for (() => {
            var windows = Gtk.Window.list_toplevels ();
            foreach (unowned var window in windows) {
                if (window is Granite.MessageDialog && window.visible) {
                    ((Gtk.CheckButton) all (window, typeof (Gtk.CheckButton))[0]).active = true;
                    button_saying (window, answer).clicked ();
                }
            }

            return done;
        }, "the clashes to be answered");
        assert_true (succeeded);
        assert_cmpstr (contents (file), CompareOperator.EQ, answer == "Skip" ? "mine\n" : "hello\n");
    }
}

private void a_password_is_asked_for_until_right () {
    var archive = make_archive ("zip", "sesame");
    var destination = temporary ();
    var done = false;
    var succeeded = false;
    new JobRunner (application, null).extract.begin (archive, destination, null, null, (obj, res) => {
        succeeded = ((JobRunner) obj).extract.end (res);
        done = true;
    });

    wait_for (() => dialog_saying ("Password required") != null, "the question");
    var dialog = dialog_saying ("Password required");
    ((Gtk.PasswordEntry) all (dialog, typeof (Gtk.PasswordEntry))[0]).text = "nonsense";
    button_saying (dialog, "Unlock").clicked ();

    wait_for (() => dialog_saying ("Wrong password") != null, "to be told it was wrong");
    dialog = dialog_saying ("Wrong password");
    ((Gtk.PasswordEntry) all (dialog, typeof (Gtk.PasswordEntry))[0]).text = "sesame";
    button_saying (dialog, "Unlock").clicked ();

    wait_for (() => done, "the extraction");
    assert_true (succeeded);
    assert_cmpstr (contents (destination.get_child ("Sample").get_child ("a.txt")), CompareOperator.EQ, "hello\n");

    /* Giving up leaves nothing behind */
    var untouched = temporary ();
    done = false;
    new JobRunner (application, null).extract.begin (archive, untouched, null, null, (obj, res) => {
        succeeded = ((JobRunner) obj).extract.end (res);
        done = true;
    });
    wait_for (() => dialog_saying ("Password required") != null, "the question");
    dialog_saying ("Password required").response (Gtk.ResponseType.CANCEL);
    wait_for (() => done, "the end of the job");
    assert_false (succeeded);
    assert_false (untouched.get_child ("Sample").query_exists ());
}

private void a_job_that_fails_says_why () {
    var done = false;
    var succeeded = true;
    new JobRunner (application, null).run.begin ("Extracting", (operation) => {
        operation.report (0.5, "half.txt");
        throw new IOError.NO_SPACE ("No space left");
    }, null, (obj, res) => {
        succeeded = ((JobRunner) obj).run.end (res);
        done = true;
    });
    wait_for (() => dialog_saying ("This could not be finished") != null, "a report");
    assert_true (has_label (dialog_saying ("This could not be finished"), "No space left"));
    press ("This could not be finished", "Close");
    wait_for (() => done, "the job to end");
    assert_false (succeeded);
}

private void a_damaged_archive_is_not_extracted () {
    var damaged = temporary ().get_child ("damaged.rar");
    try {
        damaged.replace_contents ("just some words\n".data, null, false, FileCreateFlags.NONE, null);
    } catch (Error e) {
        error (e.message);
    }

    var done = false;
    var succeeded = true;
    new JobRunner (application, null).extract.begin (damaged, temporary (), null, null, (obj, res) => {
        succeeded = ((JobRunner) obj).extract.end (res);
        done = true;
    });
    wait_for (() => dialog_saying ("This could not be finished") != null, "a report");
    press ("This could not be finished", "Close");
    wait_for (() => done, "the job to end");
    assert_false (succeeded);
}

private void open_in_window (File file) {
    window.open_archive (file);
    wait_for (() => names (window) != "", "the archive to be listed");
}

private Marble.FileList list_of (MainWindow window) {
    return (Marble.FileList) all (window, typeof (Marble.FileList))[0];
}

/* The selection of the view that is shown */
private Gtk.SelectionModel selection_of (MainWindow window) {
    if (new Settings ("com.oculusdesktop.archives").get_string ("view-mode") == "grid") {
        return ((Marble.FileGrid) all (window, typeof (Marble.FileGrid))[0]).model;
    }

    return list_of (window).model;
}

/* The names listed, in order */
private string names (MainWindow window) {
    string[] found = {};
    var model = list_of (window).model;
    for (uint i = 0; i < model.get_n_items (); i++) {
        var row = (Gtk.TreeListRow) model.get_item (i);
        found += ((FileEntry) row.item).item.name;
    }

    return string.joinv (" ", found);
}

private bool enabled (MainWindow window, string action) {
    return window.get_action_enabled (action);
}

private void a_window_browses_folders () {
    open_in_window (make_archive ("tar.gz"));
    assert_cmpstr (window.title, CompareOperator.EQ, "out.tar.gz");
    assert_cmpstr (names (window), CompareOperator.EQ, "Sample");
    assert_false (enabled (window, "back"));
    assert_false (enabled (window, "up"));
    assert_true (enabled (window, "extract"));
    assert_true (enabled (window, "add-files"));

    var selection = selection_of (window);
    selection.select_item (0, true);
    assert_true (enabled (window, "open-item"));
    ((ActionGroup) window).activate_action ("open-item", null);
    /* Folders come first */
    assert_cmpstr (names (window), CompareOperator.EQ, "sub a.txt");
    assert_true (enabled (window, "back"));
    assert_true (enabled (window, "up"));
    selection.select_all ();
    assert_false (enabled (window, "open-item"));

    ((ActionGroup) window).activate_action ("back", null);
    assert_cmpstr (names (window), CompareOperator.EQ, "Sample");
    assert_true (enabled (window, "forward"));
    ((ActionGroup) window).activate_action ("forward", null);
    assert_cmpstr (names (window), CompareOperator.EQ, "sub a.txt");
    ((ActionGroup) window).activate_action ("up", null);
    assert_cmpstr (names (window), CompareOperator.EQ, "Sample");

    /* Search covers the whole archive */
    ((ActionGroup) window).activate_action ("search", null);
    var search = (Gtk.SearchEntry) all (window, typeof (Gtk.SearchEntry))[0];
    search.text = "B.TX";
    wait_for (() => names (window) == "b.txt", "the search");
    search.text = "no such thing";
    wait_for (() => names (window) == "", "nothing to match");
    assert_true (has_label (window, "No matching items"));
    search.text = "";
    wait_for (() => names (window) == "Sample", "the folder again");

    /* The selection goes along to the other view */
    selection_of (window).select_item (0, true);
    ((ActionGroup) window).activate_action ("view-mode", "list");
    var settings = new Settings ("com.oculusdesktop.archives");
    assert_cmpstr (settings.get_string ("view-mode"), CompareOperator.EQ, "list");
    assert_true (selection_of (window).is_selected (0));
    assert_true (enabled (window, "open-item"));
    settings.reset ("view-mode");
}

private void files_dropped_on_a_window_are_added () {
    var archive = make_archive ("zip");
    window.present ();

    Gtk.DropTarget? drop = null;
    var controllers = window.observe_controllers ();
    for (uint i = 0; i < controllers.get_n_items (); i++) {
        var candidate = controllers.get_item (i) as Gtk.DropTarget;
        if (candidate != null) {
            drop = candidate;
        }
    }

    /* Dropped on an empty window, an archive is opened */
    var value = Value (typeof (Gdk.FileList));
    value.set_boxed (new Gdk.FileList.from_array ({ archive }));
    bool accepted = false;
    Signal.emit_by_name (drop, "drop", value, 0.0, 0.0, ref accepted);
    assert_true (accepted);
    wait_for (() => names (window) == "Sample", "the dropped archive");

    var extra = temporary ().get_child ("extra.txt");
    put (extra, "more\n");
    value.set_boxed (new Gdk.FileList.from_array ({ extra }));
    Signal.emit_by_name (drop, "drop", value, 0.0, 0.0, ref accepted);
    assert_true (accepted);
    wait_for (() => names (window) == "Sample extra.txt", "the added file");

    var destination = temporary ();
    assert_true (extract (archive, destination));
    assert_cmpstr (contents (destination.get_child ("extra.txt")), CompareOperator.EQ, "more\n");
}

private void an_archive_that_cannot_be_read_says_so () {
    var archive = temporary ().get_child ("broken.zip");
    put (archive, "this is not an archive");
    window.open_archive (archive);
    wait_for (() => dialog_saying ("Could not open “broken.zip”") != null, "the error");
    dialog_saying ("Could not open “broken.zip”").response (Gtk.ResponseType.CANCEL);
    assert_cmpstr (window.title, CompareOperator.EQ, "Archives");
    assert_false (enabled (window, "extract"));
}

private void the_compress_dialog_gives_the_choice () {
    CompressChoice? choice = null;
    var done = false;
    var dialog = new CompressDialog (application, null);
    dialog.ask.begin ((obj, res) => {
        choice = dialog.ask.end (res);
        done = true;
    });

    var drop_downs = all (dialog, typeof (Gtk.DropDown));
    var password = (Gtk.PasswordEntry) all (dialog, typeof (Gtk.PasswordEntry))[0];
    var format = (Gtk.DropDown) drop_downs[0];
    /* tar takes no password */
    format.selected = 2;
    assert_false (password.sensitive);
    format.selected = 1;
    assert_true (password.sensitive);
    password.text = "sesame";
    ((Gtk.DropDown) drop_downs[1]).selected = 2;
    dialog.response (Gtk.ResponseType.ACCEPT);
    wait_for (() => done, "the choice");
    assert_cmpstr (choice.format.id, CompareOperator.EQ, "7z");
    assert_true (choice.level == Level.MAXIMUM);
    assert_cmpstr (choice.password, CompareOperator.EQ, "sesame");
}

// Never released: it is stopped once the cases have run
private static TestDBus bus_daemon;

public static int main (string[] args) {
    if (Environment.find_program_in_path ("dbus-daemon") == null) {
        return 77;
    }

    string cache;
    try {
        cache = DirUtils.make_tmp ("archives-cache-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
    Environment.set_variable ("XDG_CACHE_HOME", cache, true);

    // A bus of the test's own, which the application registers on. Starting it forgets the display.
    string[] names = { "DISPLAY", "WAYLAND_DISPLAY", "XAUTHORITY", "XDG_RUNTIME_DIR" };
    string?[] values = {};
    foreach (unowned var name in names) {
        values += Environment.get_variable (name);
    }
    bus_daemon = new TestDBus (TestDBusFlags.NONE);
    bus_daemon.up ();
    for (var i = 0; i < names.length; i++) {
        if (values[i] != null) {
            Environment.set_variable (names[i], values[i], true);
        }
    }
    Environment.set_variable ("DBUS_SYSTEM_BUS_ADDRESS", bus_daemon.get_bus_address (), true);

    if (!Gtk.init_check ()) {
        bus_daemon.stop ();
        return 77;
    }

    Test.init (ref args);
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);

    application = new Gtk.Application ("com.oculusdesktop.archives.test", ApplicationFlags.NON_UNIQUE);
    try {
        application.register ();
    } catch (Error e) {
        error (e.message);
    }

    Test.add_func ("/app/command-line", command_line_says_what_to_do);
    Test.add_func ("/app/failure", a_job_that_fails_says_why);
    var files = new TestSuite ("app");
    files.add (new TestCase ("extract-clashes", scratch_up, extracting_asks_about_what_is_there, scratch_down));
    files.add (new TestCase ("password", scratch_up, a_password_is_asked_for_until_right, scratch_down));
    files.add (new TestCase ("extract-damaged", scratch_up, a_damaged_archive_is_not_extracted, scratch_down));
    TestSuite.get_root ().add_suite ((owned) files);
    var windows = new TestSuite ("app");
    windows.add (new TestCase ("browse", window_up, a_window_browses_folders, window_down));
    windows.add (new TestCase ("drop", window_up, files_dropped_on_a_window_are_added, window_down));
    windows.add (new TestCase ("open-damaged", window_up, an_archive_that_cannot_be_read_says_so, window_down));
    TestSuite.get_root ().add_suite ((owned) windows);
    Test.add_func ("/app/compress-dialog", the_compress_dialog_gives_the_choice);

    var status = Test.run ();
    bus_daemon.stop ();
    try {
        new Subprocess (SubprocessFlags.NONE, "rm", "-rf", cache).wait_check ();
    } catch (Error e) {
        error (e.message);
    }
    return status;
}
