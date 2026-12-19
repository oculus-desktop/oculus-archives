/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Archives {
    public class WriteFormat : Object {
        public string id { get; construct; }
        public string label { get; construct; }
        public bool encrypts { get; construct; }

        public WriteFormat (string id, string label, bool encrypts = false) {
            Object (id: id, label: label, encrypts: encrypts);
        }

        public static GenericArray<WriteFormat> all () {
            var formats = new GenericArray<WriteFormat> ();
            formats.add (new WriteFormat ("zip", "Zip", true));
            formats.add (new WriteFormat ("7z", "7z", true));
            foreach (unowned var id in new string[] {
                "tar", "tar.gz", "tar.bz2", "tar.xz", "tar.zst", "tar.lz4", "tar.lzma", "cpio", "iso", "xar"
            }) {
                formats.add (new WriteFormat (id, id));
            }

            return formats;
        }

        public static WriteFormat? by_id (string id) {
            var formats = all ();
            for (int i = 0; i < formats.length; i++) {
                if (formats[i].id == id) {
                    return formats[i];
                }
            }

            return null;
        }

        /* The format files can be added to an archive of this name in, or null when it can only be read */
        public static string? for_adding (string basename) {
            var name = basename.down ();
            string[,] suffixes = {
                { ".zip", "zip" }, { ".jar", "zip" }, { ".war", "zip" }, { ".ear", "zip" }, { ".cbz", "zip" },
                { ".7z", "7z" }, { ".cb7", "7z" }, { ".tar", "tar" }, { ".cbt", "tar" },
                { ".tar.gz", "tar.gz" }, { ".tgz", "tar.gz" }, { ".tar.bz2", "tar.bz2" }, { ".tbz2", "tar.bz2" },
                { ".tar.xz", "tar.xz" }, { ".txz", "tar.xz" }, { ".tar.zst", "tar.zst" }, { ".tzst", "tar.zst" },
                { ".tar.lz4", "tar.lz4" }, { ".tar.lzma", "tar.lzma" }, { ".cpio", "cpio" }
            };

            string? id = null;
            for (int i = 0; i < suffixes.length[0]; i++) {
                if (name.has_suffix (suffixes[i, 0])) {
                    id = suffixes[i, 1];
                }
            }

            return id;
        }
    }

    public enum Level {
        FAST,
        NORMAL,
        MAXIMUM
    }
}

/* Makes archives, and adds to them */
public class Archives.Writer : Object {
    private const size_t BLOCK = 128 * 1024;

    private class Source {
        public File file;
        public string path;
        public FileInfo info;

        public Source (File file, string path, FileInfo info) {
            this.file = file;
            this.path = path;
            this.info = info;
        }
    }

    private class Sources {
        public GenericArray<Source> list = new GenericArray<Source> ();
        public int64 bytes = 0;
        public int64 done = 0;
    }

    private static void collect (File file, string path, File skip, Sources sources, Operation operation) throws Error {
        operation.check_cancelled ();
        if (file.equal (skip)) {
            return;
        }

        var info = file.query_info (
            "standard::type,standard::size,standard::symlink-target,time::modified,unix::mode",
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS
        );
        sources.list.add (new Source (file, path, info));

        if (info.get_file_type () == FileType.REGULAR) {
            sources.bytes += info.get_size ();
        } else if (info.get_file_type () == FileType.DIRECTORY) {
            var children = file.enumerate_children (FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
            FileInfo? child;
            while ((child = children.next_file ()) != null) {
                collect (file.get_child (child.get_name ()), path + "/" + child.get_name (), skip, sources, operation);
            }
        }
    }

    /* @inputs keep their own names, numbered when two from different folders share one */
    private static Sources gather (File[] inputs, string folder, File skip, Operation operation) throws Error {
        var sources = new Sources ();
        var taken = new GenericSet<string> (str_hash, str_equal);

        foreach (var input in inputs) {
            var name = input.get_basename ();
            for (int i = 2; taken.contains (name); i++) {
                name = Paths.numbered (input.get_basename (), i);
            }

            taken.add (name);
            collect (input, folder == "" ? name : folder + "/" + name, skip, sources, operation);
        }

        return sources;
    }

    /* A hidden file beside @target to write to, so that @target is only ever replaced by a whole archive */
    private static File part_of (File target) {
        return target.get_parent ().get_child (".archives-%s.part".printf (Uuid.string_random ().substring (0, 8)));
    }

    private static Archive.Write open (File target, string format, Level level, string? password) throws Error {
        var writer = new Archive.Write ();
        var number = level == Level.FAST ? 1 : 9;
        string? module = null;

        switch (format) {
            case "zip":
                writer.set_format_zip ();
                module = "zip";
                break;
            case "7z":
                writer.set_format_7zip ();
                module = "7zip";
                break;
            case "cpio":
                writer.set_format_cpio_newc ();
                break;
            case "iso":
                writer.set_format_iso9660 ();
                break;
            case "xar":
                writer.set_format_xar ();
                break;
            default:
                writer.set_format_pax_restricted ();
                break;
        }

        switch (format) {
            case "tar.gz":
                writer.add_filter_gzip ();
                module = "gzip";
                break;
            case "tar.bz2":
                writer.add_filter_bzip2 ();
                module = "bzip2";
                break;
            case "tar.xz":
                writer.add_filter_xz ();
                module = "xz";
                break;
            case "tar.lzma":
                writer.add_filter_lzma ();
                module = "lzma";
                break;
            case "tar.zst":
                ArchiveExtra.write_add_filter_zstd (writer);
                module = "zstd";
                number = level == Level.FAST ? 1 : 19;
                break;
            case "tar.lz4":
                ArchiveExtra.write_add_filter_lz4 (writer);
                module = "lz4";
                break;
            default:
                break;
        }

        if (module != null && level != Level.NORMAL) {
            ArchiveExtra.write_set_options (writer, "%s:compression-level=%d".printf (module, number));
        }

        if (password != null) {
            if (format != "zip" || ArchiveExtra.write_set_options (writer, "zip:encryption=aes256") != Archive.Result.OK ||
                ArchiveExtra.write_set_passphrase (writer, password) != Archive.Result.OK) {
                throw new ArchiveError.UNSUPPORTED (_("This format cannot be protected with a password"));
            }
        }

        if (writer.open_filename (target.get_path ()) != Archive.Result.OK) {
            throw new ArchiveError.FAILED (writer.error_string () ?? _("Could not create the archive"));
        }

        return (owned) writer;
    }

    private static void check (Archive.Write writer, Archive.Result result) throws Error {
        if (result != Archive.Result.OK && result != Archive.Result.WARN) {
            throw new ArchiveError.FAILED (writer.error_string () ?? _("Could not write the archive"));
        }
    }

    private static void write_sources (Archive.Write writer, Sources sources, Operation operation) throws Error {
        var buffer = new uint8[BLOCK];

        for (int i = 0; i < sources.list.length; i++) {
            operation.check_cancelled ();
            var source = sources.list[i];
            var type = source.info.get_file_type ();

            var entry = new Archive.Entry ();
            entry.set_pathname (source.path);
            var mode = source.info.get_attribute_uint32 (FileAttribute.UNIX_MODE) & 0777;
            // Through the document portal a read-only grant hides the owner's write bit, so put it back
            if (Paths.document_id (source.file.get_path ()) != null) {
                mode |= 0200;
            }

            entry.set_perm ((Archive.FileMode) mode);
            entry.set_mtime ((time_t) source.info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED), 0);

            if (type == FileType.DIRECTORY) {
                entry.set_filetype (Archive.FileType.IFDIR);
                entry.set_size (0);
            } else if (type == FileType.SYMBOLIC_LINK) {
                entry.set_filetype (Archive.FileType.IFLNK);
                entry.set_symlink (source.info.get_symlink_target ());
                entry.set_size (0);
            } else if (type == FileType.REGULAR) {
                entry.set_filetype (Archive.FileType.IFREG);
                entry.set_size ((Archive.int64_t) source.info.get_size ());
            } else {
                continue;
            }

            check (writer, writer.write_header (entry));

            if (type != FileType.REGULAR) {
                continue;
            }

            var stream = source.file.read (operation.cancellable);
            ssize_t read;
            while ((read = stream.read (buffer, operation.cancellable)) > 0) {
                if (writer.write_data (buffer[0:read]) < 0) {
                    throw new ArchiveError.FAILED (writer.error_string () ?? _("Could not write the archive"));
                }

                sources.done += read;
                operation.report (sources.bytes > 0 ? (double) sources.done / sources.bytes : -1, source.path);
            }
        }
    }

    public void create (File target, File[] inputs, string format, Level level, Operation operation) throws Error {
        var part = part_of (target);
        var write_to = part;

        // Some places, such as a single file granted by a save dialog, allow no file beside the target
        try {
            part.create (FileCreateFlags.NONE).close ();
            part.delete ();
        } catch (Error e) {
            write_to = target;
        }

        var sources = gather (inputs, "", target, operation);

        try {
            if (format == "7z" && operation.password != null) {
                create_encrypted_7z (write_to, inputs, level, operation);
            } else {
                var writer = open (write_to, format, level, operation.password);
                write_sources (writer, sources, operation);
                check (writer, writer.close ());
            }

            if (!write_to.equal (target)) {
                write_to.move (target, FileCopyFlags.OVERWRITE);
            }
        } catch (Error e) {
            Paths.remove_tree (write_to);
            throw e;
        }
    }

    /* libarchive cannot encrypt 7z; 7z can, and is given the password on stdin */
    private static void create_encrypted_7z (File target, File[] inputs, Level level, Operation operation)
        throws Error {
        // 7z would add to an existing file, such as the empty one a save dialog leaves
        if (target.query_exists ()) {
            target.delete ();
        }

        string[] argv = {
            SevenZipBackend.program (), "a", "-t7z", "-mhe=on", "-p", "-snl", "-bsp1",
            "-mx=%d".printf (level == Level.FAST ? 1 : level == Level.NORMAL ? 5 : 9), "--", target.get_path ()
        };
        foreach (var input in inputs) {
            argv += input.get_path ();
        }

        Regex percent = /^ *([0-9]+)%/;
        var input_text = operation.password + "\n" + operation.password + "\n";
        SevenZipBackend.run (argv, input_text, null, operation, (line) => {
            MatchInfo match;
            if (percent.match (line, 0, out match)) {
                operation.report (int.parse (match.fetch (1)) / 100.0, "");
            }
        });
    }

    /*
     * Adds @inputs to the folder @folder inside @archive, replacing what has the same path. The archive is
     * written anew beside the old one.
     */
    public void add (File archive, File[] inputs, string folder, Operation operation) throws Error {
        var format = WriteFormat.for_adding (archive.get_basename ());
        if (format == null) {
            throw new ArchiveError.UNSUPPORTED (_("Files cannot be added to this kind of archive"));
        }

        var sources = gather (inputs, folder, archive, operation);
        var replaced = new GenericSet<string> (str_hash, str_equal);
        for (int i = 0; i < sources.list.length; i++) {
            replaced.add (sources.list[i].path);
        }

        var encrypted = false;
        var items = new LibArchiveBackend ().list (archive, operation);
        for (int i = 0; i < items.length; i++) {
            encrypted = encrypted || items[i].encrypted;
        }

        if (encrypted && format != "zip") {
            throw new ArchiveError.UNSUPPORTED (_("Files cannot be added to this password-protected archive"));
        }

        if (encrypted && operation.password == null) {
            throw new ArchiveError.PASSWORD (_("A password is needed"));
        }

        var part = part_of (archive);
        try {
            var reader = LibArchiveBackend.open (archive, operation);
            var writer = open (part, format, Level.NORMAL, encrypted ? operation.password : null);
            var buffer = new uint8[BLOCK];
            unowned Archive.Entry entry;

            while (LibArchiveBackend.next (reader, out entry)) {
                operation.check_cancelled ();
                var path = Paths.clean (entry.pathname () ?? "");
                if (path != null && replaced.contains (path)) {
                    continue;
                }

                check (writer, writer.write_header (entry));
                ssize_t read;
                while ((read = reader.read_data (buffer)) > 0) {
                    if (writer.write_data (buffer[0:read]) < 0) {
                        throw new ArchiveError.FAILED (writer.error_string () ?? _("Could not write the archive"));
                    }

                    operation.report (-1, path ?? "");
                }

                if (read < 0) {
                    throw LibArchiveBackend.failure (reader);
                }
            }

            write_sources (writer, sources, operation);
            check (writer, writer.close ());
            part.move (archive, FileCopyFlags.OVERWRITE);
        } catch (Error e) {
            Paths.remove_tree (part);
            throw e;
        }
    }
}
