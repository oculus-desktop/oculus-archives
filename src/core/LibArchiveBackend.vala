/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* libarchive, in process: most formats */
public class Archives.LibArchiveBackend : Object, Backend {
    private const size_t BLOCK = 128 * 1024;

    internal static Archive.Read open (File archive, Operation operation) throws Error {
        var path = archive.get_path ();
        var lower = path.down ();
        var reader = new Archive.Read ();
        reader.support_filter_all ();

        // A single compressed file is read "raw". Only raw then: a text file would pass for an mtree listing.
        if (is_single_file (lower)) {
            reader.support_format_raw ();
        } else {
            // Not support_format_all: it includes mtree, which takes almost any text for a listing
            reader.support_format_7zip ();
            reader.support_format_ar ();
            reader.support_format_cab ();
            reader.support_format_cpio ();
            reader.support_format_empty ();
            reader.support_format_iso9660 ();
            reader.support_format_lha ();
            reader.support_format_rar ();
            ArchiveExtra.read_support_format_rar5 (reader);
            reader.support_format_tar ();
            reader.support_format_xar ();
            reader.support_format_zip ();
        }

        // Brotli has no magic number to be recognized by
        if (lower.has_suffix (".br") || lower.has_suffix (".tbr")) {
            ArchiveExtra.read_append_filter_program (reader, "brotli -dc");
        }

        if (operation.password != null) {
            ArchiveExtra.read_add_passphrase (reader, operation.password);
        }

        if (reader.open_filename (path, BLOCK) != Archive.Result.OK) {
            throw failure (reader);
        }

        return (owned) reader;
    }

    public static bool is_single_file (string lower) {
        if (".tar." in lower) {
            return false;
        }

        foreach (unowned var suffix in new string[] { ".gz", ".bz2", ".xz", ".zst", ".lz", ".lz4", ".lzma", ".lzo", ".z", ".br" }) {
            if (lower.has_suffix (suffix)) {
                return true;
            }
        }

        return false;
    }

    internal static Error failure (Archive.Archive archive) {
        var message = archive.error_string () ?? _("The archive is damaged or not supported");
        if ("passphrase" in message.down () || "password" in message.down ()) {
            return new ArchiveError.PASSWORD (message);
        }

        if ("unsupported" in message.down () || "unrecognized" in message.down () || "not supported" in message.down ()
            || "encrypt" in message.down ()) {
            return new ArchiveError.UNSUPPORTED (message);
        }

        return new ArchiveError.FAILED (message);
    }

    /* Steps to the next entry; false at the end */
    internal static bool next (Archive.Read reader, out unowned Archive.Entry entry) throws Error {
        while (true) {
            switch (reader.next_header (out entry)) {
                case Archive.Result.OK:
                case Archive.Result.WARN:
                    return true;
                case Archive.Result.EOF:
                    return false;
                case Archive.Result.RETRY:
                    continue;
                default:
                    throw failure (reader);
            }
        }
    }

    /* A raw stream has one entry, called "data": it is the file without its extension */
    private static string entry_path (Archive.Read reader, Archive.Entry entry, File archive) throws Error {
        unowned string? stored = entry.pathname ();
        if (stored == null) {
            throw new ArchiveError.FAILED (_("A file name in the archive cannot be read"));
        }

        if (stored == "data" && is_single_file (archive.get_path ().down ())) {
            var name = archive.get_basename ();
            return name.substring (0, name.last_index_of_char ('.'));
        }

        return stored;
    }

    public GenericArray<Item> list (File archive, Operation operation) throws Error {
        var reader = open (archive, operation);
        var items = new GenericArray<Item> ();
        unowned Archive.Entry entry;

        while (next (reader, out entry)) {
            operation.check_cancelled ();

            var path = Paths.clean (entry_path (reader, entry, archive));
            if (path == null) {
                continue;
            }

            items.add (new Item () {
                path = path,
                size = entry.size_is_set () ? (int64) entry.size () : 0,
                modified = entry.mtime_is_set () ? (int64) entry.mtime () : 0,
                is_folder = entry.filetype () == Archive.FileType.IFDIR,
                encrypted = ArchiveExtra.entry_is_encrypted (entry) > 0
            });
        }

        return items;
    }

    public void extract (File archive, File staging, Operation operation) throws Error {
        var reader = open (archive, operation);
        var total = (double) archive.query_info (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE).get_size ();
        // libarchive refuses to write through links, including ones above the destination such as /home
        var root = Posix.realpath (staging.get_path ());

        var writer = new Archive.WriteDisk ();
        writer.set_options (
            Archive.ExtractFlags.TIME | Archive.ExtractFlags.PERM |
            Archive.ExtractFlags.SECURE_SYMLINKS | Archive.ExtractFlags.SECURE_NODOTDOT
        );

        unowned Archive.Entry entry;
        while (next (reader, out entry)) {
            operation.check_cancelled ();

            var path = Paths.clean (entry_path (reader, entry, archive));
            unowned string? link = entry.filetype () == Archive.FileType.IFLNK ? entry.symlink () : null;
            unowned string? hard = entry.hardlink ();
            var type = entry.filetype ();
            var special = type == Archive.FileType.IFCHR || type == Archive.FileType.IFBLK ||
                          type == Archive.FileType.IFIFO || type == Archive.FileType.IFSOCK;

            if (path == null || special || (link != null && !Paths.link_stays_inside (path, link)) ||
                (hard != null && Paths.clean (hard) == null)) {
                operation.unsafe_entries++;
                continue;
            }

            var copy = entry.clone ();
            copy.set_pathname (Path.build_filename (root, path));
            if (hard != null) {
                copy.set_hardlink (Path.build_filename (root, Paths.clean (hard)));
            }

            // No setuid or setgid bits from an archive
            copy.set_perm ((Archive.FileMode) (entry.perm () & 0777));
            if (copy.filetype () == Archive.FileType.IFREG && entry.perm () == 0) {
                copy.set_perm ((Archive.FileMode) 0644);
            }

            var result = writer.write_header (copy);
            if (result == Archive.Result.FAILED) {
                // Refused: it would be written through a link
                debug ("Left out %s: %s", path, writer.error_string ());
                operation.unsafe_entries++;
                continue;
            }

            if (result != Archive.Result.OK && result != Archive.Result.WARN) {
                throw new IOError.FAILED (writer.error_string () ?? path);
            }

            var buffer = new uint8[BLOCK];
            // Links and folders have no data of their own, though some formats keep a link's target there
            var has_data = type == Archive.FileType.IFREG || (hard != null && entry.size () > 0);
            while (has_data) {
                operation.check_cancelled ();
                var read = reader.read_data (buffer);
                if (read == 0) {
                    break;
                }

                if (read < 0) {
                    throw failure (reader);
                }

                if (writer.write_data (buffer[0:read]) < 0) {
                    throw new IOError.FAILED (writer.error_string () ?? path);
                }

                var done = (double) ArchiveExtra.filter_bytes (reader, -1);
                operation.report (total > 0 ? double.min (done / total, 1.0) : -1, path);
            }

            writer.finish_entry ();
        }

        if (writer.close () == Archive.Result.FAILED) {
            throw new IOError.FAILED (writer.error_string () ?? _("Could not write the files"));
        }
    }
}
