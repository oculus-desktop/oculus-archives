/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Fedora's 7z, for what libarchive cannot read: encrypted 7z, wim, dmg. The password goes in on stdin. */
public class Archives.SevenZipBackend : Object, Backend {
    public static string program () {
        return Environment.find_program_in_path ("7z") ?? "7zz";
    }

    /* Runs it, handing each line of output (split at \r and \b too, as the progress display uses) to @line */
    internal static void run (string[] argv, string? input, string? cwd, Operation operation,
                              owned LineFunc line, int highest_success = 1) throws Error {
        var launcher = new SubprocessLauncher (
            SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_MERGE
        );
        launcher.setenv ("LANG", "C.UTF-8", true);
        launcher.setenv ("LC_ALL", "C.UTF-8", true);
        if (cwd != null) {
            launcher.set_cwd (cwd);
        }

        var process = launcher.spawnv (argv);
        var stop = operation.cancellable.connect (() => process.force_exit ());
        var everything = new StringBuilder ();

        try {
            var stdin_stream = process.get_stdin_pipe ();
            try {
                if (input != null) {
                    stdin_stream.write_all (input.data, null);
                }

                stdin_stream.close ();
            } catch (IOError.BROKEN_PIPE e) {
                // It did not ask for it
            }

            var output = process.get_stdout_pipe ();
            var current = new StringBuilder ();
            var buffer = new uint8[4096];
            ssize_t read;
            while ((read = output.read (buffer)) > 0) {
                for (int i = 0; i < read; i++) {
                    var c = (char) buffer[i];
                    if (c == '\n' || c == '\r' || c == '\b') {
                        line (current.str);
                        if (c == '\n') {
                            everything.append (current.str).append_c ('\n');
                        }

                        current.truncate ();
                    } else {
                        current.append_c (c);
                    }
                }
            }

            line (current.str);
            everything.append (current.str);
            process.wait ();
        } finally {
            operation.cancellable.disconnect (stop);
        }

        operation.check_cancelled ();

        // To 7z, 1 is "finished with warnings"
        if (!process.get_if_exited () || process.get_exit_status () > highest_success) {
            var text = everything.str;
            if ("Wrong password" in text || "Enter password" in text || "encrypted archive" in text) {
                throw new ArchiveError.PASSWORD (_("A password is needed"));
            }

            if ("Cannot open the file as archive" in text || "Unsupported Method" in text || "Can't open as archive" in text) {
                throw new ArchiveError.UNSUPPORTED (_("The archive is damaged or not supported"));
            }

            throw new ArchiveError.FAILED (last_error (text));
        }
    }

    private static string last_error (string text) {
        var lines = text.strip ().split ("\n");
        foreach (unowned var line in lines) {
            if (line.has_prefix ("ERROR")) {
                return line;
            }
        }

        return lines.length > 0 ? lines[lines.length - 1] : _("The archive is damaged or not supported");
    }

    internal delegate void LineFunc (string line);

    private static string password_input (Operation operation) {
        return operation.password != null ? operation.password + "\n" : "";
    }

    public GenericArray<Item> list (File archive, Operation operation) throws Error {
        var items = new GenericArray<Item> ();
        Item? item = null;
        var listing = false;

        run ({ program (), "l", "-slt", "-sccUTF-8", "--", archive.get_path () }, password_input (operation), null,
             operation, (line) => {
            if (line == "----------") {
                listing = true;
            } else if (!listing) {
                return;
            } else if (line.has_prefix ("Path = ")) {
                var path = Paths.clean (line.substring (7));
                item = null;
                if (path != null) {
                    item = new Item () { path = path };
                    items.add (item);
                }
            } else if (item == null) {
                return;
            } else if (line.has_prefix ("Size = ")) {
                item.size = int64.parse (line.substring (7));
            } else if (line.has_prefix ("Folder = ")) {
                item.is_folder = line == "Folder = +";
            } else if (line.has_prefix ("Attributes = ")) {
                if (line.substring (13).has_prefix ("D")) {
                    item.is_folder = true;
                }
            } else if (line.has_prefix ("Encrypted = ")) {
                item.encrypted = line == "Encrypted = +";
            } else if (line.has_prefix ("Modified = ") && line.length >= 30) {
                var time = new DateTime.from_iso8601 (line.substring (11, 19).replace (" ", "T"), new TimeZone.local ());
                if (time != null) {
                    item.modified = time.to_unix ();
                }
            }
        });

        return items;
    }

    public void extract (File archive, File staging, Operation operation) throws Error {
        Regex percent = /^ *([0-9]+)%(.*)$/;
        run ({ program (), "x", "-y", "-bsp1", "-sccUTF-8", "-o" + staging.get_path (), "--", archive.get_path () },
             password_input (operation), null, operation, (line) => {
            MatchInfo match;
            if (percent.match (line, 0, out match)) {
                var name = match.fetch (2).strip ();
                var dash = name.index_of ("- ");
                operation.report (int.parse (match.fetch (1)) / 100.0, dash >= 0 ? name.substring (dash + 2) : "");
            }
        });
    }
}

/*
 * Fedora's unar, for what neither of the others reads: newer rar, ace, alz, zoo, stuffit.
 *
 * unar takes a password on its command line, where other programs can read it, or asks for it on a terminal.
 * It is given a terminal of its own and asked nothing on the command line.
 */
public class Archives.UnarBackend : Object, Backend {
    private void run (string[] argv, Operation operation, out string output, owned SevenZipBackend.LineFunc line)
        throws Error {
        if (operation.password == null) {
            var text = new StringBuilder ();
            // unar exits with 1 when it fails. lsar does too, but what it did list is still worth showing
            var highest_success = argv[0] == "unar" ? 0 : 1;
            try {
                SevenZipBackend.run (argv, null, null, operation, (l) => {
                    text.append (l).append_c ('\n');
                    line (l);
                }, highest_success);
            } catch (ArchiveError e) {
                if ("requires a password" in text.str) {
                    throw new ArchiveError.PASSWORD (_("A password is needed"));
                }

                if (e is ArchiveError.FAILED) {
                    // unar's last line only names the folder being extracted to
                    throw new ArchiveError.UNSUPPORTED (_("The archive is damaged or not supported"));
                }

                throw e;
            }

            output = text.str;
            if ("requires a password" in output) {
                throw new ArchiveError.PASSWORD (_("A password is needed"));
            }

            return;
        }

        output = Terminal.run (argv, operation, operation.password, (owned) line);
    }

    public GenericArray<Item> list (File archive, Operation operation) throws Error {
        string output;
        run ({ "lsar", "-json", "--", archive.get_path () }, operation, out output, (line) => {});

        var start = output.index_of ("{");
        var end = output.last_index_of ("}");
        if (start < 0 || end < start) {
            throw new ArchiveError.UNSUPPORTED (_("The archive is damaged or not supported"));
        }

        var parser = new Json.Parser ();
        parser.load_from_data (output.substring (start, end - start + 1));
        var root = parser.get_root ().get_object ();
        if (!root.has_member ("lsarContents")) {
            throw new ArchiveError.UNSUPPORTED (_("The archive is damaged or not supported"));
        }

        var items = new GenericArray<Item> ();
        foreach (var node in root.get_array_member ("lsarContents").get_elements ()) {
            var entry = node.get_object ();
            var path = Paths.clean (entry.get_string_member_with_default ("XADFileName", ""));
            if (path == null) {
                continue;
            }

            var item = new Item () {
                path = path,
                size = entry.get_int_member_with_default ("XADFileSize", 0),
                is_folder = entry.get_int_member_with_default ("XADIsDirectory", 0) != 0,
                encrypted = entry.get_int_member_with_default ("XADIsEncrypted", 0) != 0
            };

            // "2026-12-19 08:40:40 +0000"
            var date = entry.get_string_member_with_default ("XADLastModificationDate", "");
            if (date.length >= 19) {
                var time = new DateTime.from_iso8601 (date.substring (0, 19).replace (" ", "T"), new TimeZone.utc ());
                if (time != null) {
                    item.modified = time.to_unix ();
                }
            }

            items.add (item);
        }

        return items;
    }

    public void extract (File archive, File staging, Operation operation) throws Error {
        string output;
        run ({ "unar", "-force-overwrite", "-no-directory", "-output-directory", staging.get_path (), "--",
               archive.get_path () }, operation, out output, (line) => {
            var name = line.strip ();
            var size = name.last_index_of ("  (");
            if (size > 0) {
                operation.report (-1, name.substring (0, size));
            }
        });
    }
}
