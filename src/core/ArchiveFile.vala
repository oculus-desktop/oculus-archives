/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* One archive on disk: which backends can read it, and safe extraction from it */
public class Archives.ArchiveFile : Object {
    public File file { get; construct; }

    public ArchiveFile (File file) {
        Object (file: file);
    }

    private Backend[] backends () {
        var name = file.get_basename ().down ();
        Backend libarchive = new LibArchiveBackend ();
        Backend seven_zip = new SevenZipBackend ();
        Backend unar = new UnarBackend ();

        if (has_suffix (name, { ".wim", ".swm", ".esd", ".dmg" })) {
            return { seven_zip };
        }

        if (has_suffix (name, { ".ace", ".alz", ".zoo", ".sit", ".sitx" })) {
            return { unar };
        }

        if (has_suffix (name, { ".rar", ".cbr" })) {
            return { libarchive, unar };
        }

        return { libarchive, seven_zip, unar };
    }

    private static bool has_suffix (string name, string[] suffixes) {
        foreach (unowned var suffix in suffixes) {
            if (name.has_suffix (suffix)) {
                return true;
            }
        }

        return false;
    }

    public GenericArray<Item> list (Operation operation) throws Error {
        if (!file.query_exists ()) {
            throw new ArchiveError.FAILED (_("The file is no longer there"));
        }

        Error? first = null;
        foreach (var backend in backends ()) {
            try {
                return backend.list (file, operation);
            } catch (ArchiveError.PASSWORD e) {
                throw e;
            } catch (IOError.CANCELLED e) {
                throw e;
            } catch (Error e) {
                debug ("%s cannot list: %s", backend.get_type ().name (), e.message);
                first = first ?? e;
            }
        }

        throw first;
    }

    /*
     * Extracts into @destination. With @selection (paths inside the archive), only those, each put directly in
     * @destination under its own name.
     *
     * Files first go to a hidden folder inside the destination and are moved into place once checked, so a
     * cancelled or failed extraction leaves nothing behind.
     */
    public void extract (File destination, string[]? selection, Operation operation) throws Error {
        var staging = destination.get_child (".archives-%s".printf (Uuid.string_random ().substring (0, 8)));
        staging.make_directory ();

        try {
            Error? first = null;
            var extracted = false;
            foreach (var backend in backends ()) {
                try {
                    backend.extract (file, staging, operation);
                    extracted = true;
                    break;
                } catch (ArchiveError.PASSWORD e) {
                    throw e;
                } catch (ArchiveError e) {
                    // Only a fault in reading is worth another reader; a full disk, say, is not
                    debug ("%s cannot extract: %s", backend.get_type ().name (), e.message);
                    first = first ?? e;
                    Paths.remove_tree (staging);
                    staging.make_directory ();
                    operation.unsafe_entries = 0;
                }
            }

            if (!extracted) {
                throw first;
            }

            remove_escaping_links (staging, Posix.realpath (staging.get_path ()), staging, operation);

            if (selection == null) {
                merge (staging, destination, operation);
            } else {
                foreach (unowned var path in selection) {
                    var source = staging.resolve_relative_path (path);
                    if (source.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) != FileType.UNKNOWN) {
                        place (source, destination, operation);
                    }
                }
            }
        } finally {
            Paths.remove_tree (staging);
        }
    }

    private static void remove_escaping_links (File folder, string root, File top, Operation operation) throws Error {
        var children = folder.enumerate_children (
            "standard::name,standard::type,unix::mode", FileQueryInfoFlags.NOFOLLOW_SYMLINKS
        );
        FileInfo? info;
        while ((info = children.next_file ()) != null) {
            var child = folder.get_child (info.get_name ());
            var mode = info.get_attribute_uint32 (FileAttribute.UNIX_MODE) & 0777;
            if (info.get_file_type () == FileType.DIRECTORY) {
                // A read-only folder could not be moved into place, nor tidied away by its owner
                FileUtils.chmod (child.get_path (), (int) (mode | 0700));
                remove_escaping_links (child, root, top, operation);
            } else if (info.get_file_type () == FileType.REGULAR) {
                FileUtils.chmod (child.get_path (), (int) (mode | 0600));
            } else if (info.get_file_type () == FileType.SPECIAL) {
                child.delete ();
                operation.unsafe_entries++;
            } else if (info.get_file_type () == FileType.SYMBOLIC_LINK) {
                var target = FileUtils.read_link (child.get_path ());
                var real = Posix.realpath (child.get_path ());
                if (!Paths.link_stays_inside (top.get_relative_path (child), target) ||
                    (real != null && real != root && !real.has_prefix (root + "/"))) {
                    child.delete ();
                    operation.unsafe_entries++;
                }
            }
        }
    }

    private static void merge (File source, File destination, Operation operation) throws Error {
        var children = source.enumerate_children (FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        string[] names = {};
        FileInfo? info;
        while ((info = children.next_file ()) != null) {
            names += info.get_name ();
        }

        foreach (unowned var name in names) {
            place (source.get_child (name), destination, operation);
        }
    }

    /* Moves @source into @folder, asking about anything already there */
    private static void place (File source, File folder, Operation operation) throws Error {
        operation.check_cancelled ();

        var target = folder.get_child (source.get_basename ());
        var existing = target.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        if (existing != FileType.UNKNOWN) {
            if (existing == FileType.DIRECTORY &&
                source.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
                merge (source, target, operation);
                return;
            }

            switch (operation.resolve (target.get_basename ())) {
                case Conflict.SKIP:
                    return;
                case Conflict.REPLACE:
                    Paths.remove_tree (target);
                    break;
                default:
                    target = Paths.unused (folder, source.get_basename ());
                    break;
            }
        }

        source.move (target, FileCopyFlags.NOFOLLOW_SYMLINKS, operation.cancellable);
    }
}
