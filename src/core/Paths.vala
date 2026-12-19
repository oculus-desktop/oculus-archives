/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Archives.Paths {
    /* The entry's path made relative and tidy, or null when it would climb out of the destination */
    public string? clean (string path) {
        string[] parts = {};
        foreach (unowned var part in path.split ("/")) {
            if (part == "..") {
                return null;
            }

            if (part != "" && part != ".") {
                parts += part;
            }
        }

        return parts.length == 0 ? null : string.joinv ("/", parts);
    }

    /* Whether a link at @path pointing to @target stays inside the archive, judged by the text alone */
    public bool link_stays_inside (string path, string target) {
        if (target.has_prefix ("/")) {
            return false;
        }

        var depth = path.split ("/").length - 1;
        foreach (unowned var part in target.split ("/")) {
            if (part == "..") {
                if (--depth < 0) {
                    return false;
                }
            } else if (part != "" && part != ".") {
                depth++;
            }
        }

        return true;
    }

    /* An archive's name without its whole extension, as for the folder "Extract All" makes */
    public string base_name (string basename) {
        var name = basename;
        try {
            name = new Regex ("\\.[0-9]{3}$").replace (name, -1, 0, "");
            name = new Regex ("(\\.tar\\.[^.]+|\\.[^.]+)$", RegexCompileFlags.CASELESS).replace (name, -1, 0, "");
            name = new Regex ("\\.part[0-9]+$", RegexCompileFlags.CASELESS).replace (name, -1, 0, "");
        } catch (RegexError e) {
            critical (e.message);
        }

        return name == "" || name == "." || name == ".." ? basename : name;
    }

    /* "name (2).ext", keeping compound tar extensions together */
    public string numbered (string name, int number) {
        var dot = name.last_index_of_char ('.');
        if (dot > 4 && name.substring (0, dot).down ().has_suffix (".tar")) {
            dot -= 4;
        }

        if (dot <= 0) {
            return "%s (%d)".printf (name, number);
        }

        return "%s (%d)%s".printf (name.substring (0, dot), number, name.substring (dot));
    }

    public File unused (File folder, string name) {
        var file = folder.get_child (name);
        for (int i = 2; file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) != FileType.UNKNOWN; i++) {
            file = folder.get_child (numbered (name, i));
        }

        return file;
    }

    /*
     * The document a sandbox path belongs to, or null outside the document portal. Contractor passes paths under the
     * runtime directory; file choosers answer with ones under /run/flatpak.
     */
    public string? document_id (string path) {
        string[] mounts = { Path.build_filename (Environment.get_user_runtime_dir (), "doc"), "/run/flatpak/doc" };
        foreach (unowned var mount in mounts) {
            if (path.has_prefix (mount + "/")) {
                return path.substring (mount.length + 1).split ("/")[0];
            }
        }

        return null;
    }

    /* Deletes without following links */
    public void remove_tree (File file) {
        try {
            if (file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
                // An archive can hold folders nobody may write to
                FileUtils.chmod (file.get_path (), 0700);
                var children = file.enumerate_children (FileAttribute.STANDARD_NAME, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                FileInfo? info;
                while ((info = children.next_file ()) != null) {
                    remove_tree (file.get_child (info.get_name ()));
                }
            }

            file.delete ();
        } catch (IOError.NOT_FOUND e) {
            return;
        } catch (Error e) {
            warning ("Could not remove '%s': %s", file.get_path (), e.message);
        }
    }
}
