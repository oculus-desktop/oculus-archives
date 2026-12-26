/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

using Archives;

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

private void put (File file, string text) throws Error {
    file.replace_contents (text.data, null, false, FileCreateFlags.NONE, null);
}

private string contents (File file) throws Error {
    uint8[] data;
    file.load_contents (null, out data, null);
    return (string) data;
}

/* A folder with a file, a subfolder, a Unicode name, an executable and a link */
private File sample (File work) throws Error {
    var folder = work.get_child ("Sample");
    folder.make_directory ();
    put (folder.get_child ("a.txt"), "hello\n");
    folder.get_child ("sub").make_directory ();
    put (folder.get_child ("sub").get_child ("ünïcode ☃.txt"), "snow\n");
    put (folder.get_child ("run.sh"), "#!/bin/sh\n");
    FileUtils.chmod (folder.get_child ("run.sh").get_path (), 0755);
    folder.get_child ("link").make_symbolic_link ("a.txt");
    return folder;
}

private void check_sample (File extracted) throws Error {
    var folder = extracted.get_child ("Sample");
    assert_cmpstr (contents (folder.get_child ("a.txt")), CompareOperator.EQ, "hello\n");
    assert_cmpstr (contents (folder.get_child ("sub").get_child ("ünïcode ☃.txt")), CompareOperator.EQ, "snow\n");
}

private void round_trip (string format, string? password) {
    try {
        var work = temporary ();
        var folder = sample (work);
        var archive = work.get_child ("out." + format);

        var writing = new Operation () { password = password };
        new Writer ().create (archive, { folder }, format, Level.NORMAL, writing);

        var reading = new ArchiveFile (archive);
        if (password != null) {
            try {
                var destination = temporary ();
                reading.extract (destination, null, new Operation ());
                error ("%s was readable without the password", format);
            } catch (ArchiveError.PASSWORD e) {
                // As it should be
            }

            try {
                reading.extract (temporary (), null, new Operation () { password = "wrong" });
                error ("%s was readable with a wrong password", format);
            } catch (ArchiveError.PASSWORD e) {
                // As it should be
            }
        }

        var items = reading.list (new Operation () { password = password });
        var found = false;
        for (int i = 0; i < items.length; i++) {
            // ISO 9660 may shorten names
            found = found || items[i].path == "Sample/a.txt";
        }
        assert_true (found);

        var destination = temporary ();
        reading.extract (destination, null, new Operation () { password = password });
        check_sample (destination);
        if (format != "iso") {
            assert_true (FileUtils.test (destination.get_child ("Sample").get_child ("link").get_path (), FileTest.IS_SYMLINK));
            assert_true (FileUtils.test (destination.get_child ("Sample").get_child ("run.sh").get_path (), FileTest.IS_EXECUTABLE));
        }

        // Nothing but the result is left in the destination
        var children = destination.enumerate_children ("standard::name", FileQueryInfoFlags.NONE);
        assert_cmpstr (children.next_file ().get_name (), CompareOperator.EQ, "Sample");
        assert_null (children.next_file ());
    } catch (Error e) {
        error ("%s: %s", format, e.message);
    }
}

private void round_trips () {
    var formats = WriteFormat.all ();
    for (int i = 0; i < formats.length; i++) {
        round_trip (formats[i].id, null);
    }
}

private void encrypted () {
    round_trip ("zip", "s3cret pass");
    round_trip ("7z", "s3cret pass");
}

private void adding () {
    try {
        foreach (unowned var format in new string[] { "zip", "7z", "tar.gz" }) {
            var work = temporary ();
            var folder = sample (work);
            var archive = work.get_child ("out." + format);
            new Writer ().create (archive, { folder }, format, Level.NORMAL, new Operation ());

            put (work.get_child ("new.txt"), "new\n");
            new Writer ().add (archive, { work.get_child ("new.txt") }, "Sample/sub", new Operation ());
            put (work.get_child ("new.txt"), "newer\n");
            new Writer ().add (archive, { work.get_child ("new.txt") }, "Sample/sub", new Operation ());

            var destination = temporary ();
            new ArchiveFile (archive).extract (destination, null, new Operation ());
            check_sample (destination);
            var added = destination.get_child ("Sample").get_child ("sub").get_child ("new.txt");
            assert_cmpstr (contents (added), CompareOperator.EQ, "newer\n");
        }
    } catch (Error e) {
        error (e.message);
    }
}

private void selection_and_conflicts () {
    try {
        var work = temporary ();
        var archive = work.get_child ("out.zip");
        new Writer ().create (archive, { sample (work) }, "zip", Level.FAST, new Operation ());
        var reading = new ArchiveFile (archive);

        var destination = temporary ();
        reading.extract (destination, { "Sample/sub/ünïcode ☃.txt" }, new Operation ());
        assert_true (destination.get_child ("ünïcode ☃.txt").query_exists ());
        assert_false (destination.get_child ("Sample").query_exists ());

        var file = destination.get_child ("ünïcode ☃.txt");
        put (file, "mine");
        var skip = new Operation ();
        skip.set_conflict_func (() => Conflict.SKIP);
        reading.extract (destination, { "Sample/sub/ünïcode ☃.txt" }, skip);
        assert_cmpstr (contents (file), CompareOperator.EQ, "mine");

        // Without a question, both are kept
        reading.extract (destination, { "Sample/sub/ünïcode ☃.txt" }, new Operation ());
        assert_cmpstr (contents (file), CompareOperator.EQ, "mine");
        assert_true (destination.get_child ("ünïcode ☃ (2).txt").query_exists ());

        var replace = new Operation ();
        replace.set_conflict_func (() => Conflict.REPLACE);
        reading.extract (destination, { "Sample/sub/ünïcode ☃.txt" }, replace);
        assert_cmpstr (contents (file), CompareOperator.EQ, "snow\n");
    } catch (Error e) {
        error (e.message);
    }
}

private void hostile () {
    try {
        var work = temporary ();
        var archive = work.get_child ("evil.tar");
        var script = """
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w") as t:
    def add(name, data=b"x", **kw):
        i = tarfile.TarInfo(name)
        for k, v in kw.items():
            setattr(i, k, v)
        i.size = len(data) if i.isreg() else 0
        t.addfile(i, io.BytesIO(data) if i.isreg() else None)
    add("../escape")
    add("/abs")
    add("dir", type=tarfile.DIRTYPE, mode=0o755)
    add("out", type=tarfile.SYMTYPE, linkname="/etc")
    add("up", type=tarfile.SYMTYPE, linkname="../..")
    add("self", type=tarfile.SYMTYPE, linkname=".")
    add("chain", type=tarfile.SYMTYPE, linkname="self/..")
    add("through", type=tarfile.SYMTYPE, linkname="dir")
    add("through/written")
    add("fifo", type=tarfile.FIFOTYPE)
    add("setuid", mode=0o4755)
    add("ok")
""";
        var process = new Subprocess (SubprocessFlags.NONE, "python3", "-I", "-c", script, archive.get_path ());
        process.wait_check ();

        var destination = temporary ();
        var operation = new Operation ();
        try {
            new ArchiveFile (archive).extract (destination, null, operation);
        } catch (ArchiveError e) {
            // Refusing the whole archive is as good
            assert_false (work.get_child ("escape").query_exists ());
            return;
        }

        foreach (unowned var name in new string[] { "out", "up", "chain", "fifo" }) {
            assert_true (destination.get_child (name).query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.UNKNOWN);
        }
        assert_false (destination.get_parent ().get_child ("escape").query_exists ());
        assert_true (destination.get_child ("ok").query_exists ());
        Posix.Stat status;
        Posix.stat (destination.get_child ("setuid").get_path (), out status);
        assert_true ((status.st_mode & Posix.S_ISUID) == 0);
        assert_true (operation.unsafe_entries > 0);
    } catch (Error e) {
        error (e.message);
    }
}

private void cancelled () {
    try {
        var work = temporary ();
        var archive = work.get_child ("out.zip");
        new Writer ().create (archive, { sample (work) }, "zip", Level.NORMAL, new Operation ());
        var destination = temporary ();
        var operation = new Operation ();
        operation.cancellable.cancel ();
        try {
            new ArchiveFile (archive).extract (destination, null, operation);
            assert_not_reached ();
        } catch (IOError.CANCELLED e) {
            var children = destination.enumerate_children ("standard::name", FileQueryInfoFlags.NONE);
            assert_null (children.next_file ());
        }
    } catch (Error e) {
        error (e.message);
    }
}

/* What the other programs make, we open */
private void foreign () {
    try {
        var work = temporary ();
        var folder = sample (work);
        string[,] commands = {
            { "cd \"$0\" && zip -qr -P pw z.zip Sample", "z.zip", "pw" },
            { "cd \"$0\" && printf 'pw\\npw\\n' | 7z a -p enc.7z Sample >/dev/null", "enc.7z", "pw" },
            { "cd \"$0\" && arj a -r -y x.arj Sample >/dev/null", "x.arj", "" },
            { "cd \"$0\" && tar cf - Sample | brotli > x.tar.br", "x.tar.br", "" },
            { "cd \"$0\" && tar cf - Sample | lzop > x.tar.lzo", "x.tar.lzo", "" },
            { "cd \"$0\" && tar cf - Sample | compress > x.tar.Z", "x.tar.Z", "" }
        };

        for (int i = 0; i < commands.length[0]; i++) {
            if (commands[i, 1] == "x.arj" && Environment.find_program_in_path ("arj") == null) {
                continue;
            }

            new Subprocess (SubprocessFlags.NONE, "sh", "-c", commands[i, 0], work.get_path ()).wait_check ();
            var destination = temporary ();
            var operation = new Operation () { password = commands[i, 2] == "" ? null : commands[i, 2] };
            try {
                new ArchiveFile (work.get_child (commands[i, 1])).extract (destination, null, operation);
                check_sample (destination);
            } catch (Error e) {
                error ("%s: %s", commands[i, 1], e.message);
            }
        }

        put (work.get_child ("one.txt"), "single\n");
        new Subprocess (SubprocessFlags.NONE, "sh", "-c", "cd \"$0\" && gzip -k one.txt", work.get_path ()).wait_check ();
        var destination = temporary ();
        new ArchiveFile (work.get_child ("one.txt.gz")).extract (destination, null, new Operation ());
        assert_cmpstr (contents (destination.get_child ("one.txt")), CompareOperator.EQ, "single\n");
    } catch (Error e) {
        error (e.message);
    }
}

/* unar is the last resort: make sure it can be driven, with and without a password */
private void unar () {
    try {
        var work = temporary ();
        sample (work);
        new Subprocess (SubprocessFlags.NONE, "sh", "-c", "cd \"$0\" && zip -qr -P 'p w' z.zip Sample",
                        work.get_path ()).wait_check ();
        var backend = new UnarBackend ();
        var archive = work.get_child ("z.zip");

        var items = backend.list (archive, new Operation ());
        assert_true (items.length >= 4);

        try {
            backend.extract (archive, temporary (), new Operation ());
            assert_not_reached ();
        } catch (ArchiveError.PASSWORD e) {
            // As it should be
        }

        try {
            backend.extract (archive, temporary (), new Operation () { password = "no" });
            assert_not_reached ();
        } catch (ArchiveError.PASSWORD e) {
            // As it should be
        }

        var destination = temporary ();
        backend.extract (archive, destination, new Operation () { password = "p w" });
        check_sample (destination);
    } catch (Error e) {
        error (e.message);
    }
}

/* unar exits with 1 when it fails, which for 7z is only a warning */
private void unar_failure () {
    try {
        var work = temporary ();
        var destination = temporary ();
        foreach (unowned var name in new string[] { "text.sit", "text.rar" }) {
            put (work.get_child (name), "just some words\n");
            try {
                new ArchiveFile (work.get_child (name)).extract (destination, null, new Operation ());
                Test.message ("%s was extracted", name);
                Test.fail ();
            } catch (ArchiveError e) {
                Test.message ("%s: %s", name, e.message);
            }
        }

        // Nothing is left behind
        assert_null (destination.enumerate_children ("standard::name", FileQueryInfoFlags.NONE).next_file ());
    } catch (Error e) {
        error (e.message);
    }
}

/* A read-only folder in an archive must still extract, into something its owner can change */
private void read_only () {
    try {
        var work = temporary ();
        var folder = work.get_child ("locked");
        folder.make_directory ();
        put (folder.get_child ("a.txt"), "a");
        FileUtils.chmod (folder.get_child ("a.txt").get_path (), 0400);
        FileUtils.chmod (folder.get_path (), 0500);

        var archive = work.get_child ("locked.zip");
        new Writer ().create (archive, { folder }, "zip", Level.NORMAL, new Operation ());
        FileUtils.chmod (folder.get_path (), 0700);

        var destination = temporary ();
        new ArchiveFile (archive).extract (destination, null, new Operation ());
        var extracted = destination.get_child ("locked");
        assert_cmpint (Posix.access (extracted.get_path (), Posix.W_OK), CompareOperator.EQ, 0);
        assert_cmpint (Posix.access (extracted.get_child ("a.txt").get_path (), Posix.W_OK), CompareOperator.EQ, 0);
    } catch (Error e) {
        Test.fail_printf ("%s", e.message);
    }
}

private void document_paths () {
    assert_cmpstr (Paths.document_id ("/run/flatpak/doc/aB1_-/t"), CompareOperator.EQ, "aB1_-");
    assert_cmpstr (Paths.document_id (Environment.get_user_runtime_dir () + "/doc/x/a/b"), CompareOperator.EQ, "x");
    assert_null (Paths.document_id ("/home/me/doc/x"));
}

private void not_an_archive () {
    try {
        var work = temporary ();
        foreach (unowned var name in new string[] { "text.zip", "text.tar", "text.7z" }) {
            var file = work.get_child (name);
            file.replace_contents ("just some words\n".data, null, false, FileCreateFlags.NONE, null);
            try {
                new ArchiveFile (file).list (new Operation ());
                Test.message ("%s was listed", name);
                Test.fail ();
            } catch (ArchiveError e) {
                Test.message ("%s: %s", name, e.message);
            }
        }
    } catch (Error e) {
        Test.message (e.message);
        Test.fail ();
    }
}

int main (string[] args) {
    // As in a session: libarchive converts file names to and from the locale's encoding
    Intl.setlocale (LocaleCategory.ALL, "C.UTF-8");
    Test.init (ref args);
    Test.add_func ("/document-paths", document_paths);
    unowned var root = TestSuite.get_root ();
    root.add (new TestCase ("round-trips", scratch_up, round_trips, scratch_down));
    root.add (new TestCase ("read-only", scratch_up, read_only, scratch_down));
    root.add (new TestCase ("encrypted", scratch_up, encrypted, scratch_down));
    root.add (new TestCase ("add", scratch_up, adding, scratch_down));
    root.add (new TestCase ("selection-and-conflicts", scratch_up, selection_and_conflicts, scratch_down));
    root.add (new TestCase ("hostile", scratch_up, hostile, scratch_down));
    root.add (new TestCase ("cancelled", scratch_up, cancelled, scratch_down));
    root.add (new TestCase ("foreign", scratch_up, foreign, scratch_down));
    root.add (new TestCase ("unar", scratch_up, unar, scratch_down));
    root.add (new TestCase ("unar-failure", scratch_up, unar_failure, scratch_down));
    root.add (new TestCase ("not-an-archive", scratch_up, not_an_archive, scratch_down));
    return Test.run ();
}
