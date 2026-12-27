/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* An item of the archive as Marble's views show it */
public class Archives.FileEntry : Object, Marble.FileItem {
    public Item item { get; construct; }
    /* Its name, or while searching its path */
    public string shown { get; construct; }

    public FileEntry (Item item, bool with_path) {
        Object (item: item, shown: with_path ? item.path : item.name);
    }

    public static string content_type (Item item) {
        return item.is_folder ? "inode/directory" : ContentType.guess (item.name, null, null);
    }

    public string get_display_name () {
        return shown;
    }

    public string? get_tooltip () {
        return item.path;
    }

    public Icon get_icon () {
        return ContentType.get_icon (content_type (item));
    }

    public Marble.FileItemState get_state () {
        return item.is_folder ? Marble.FileItemState.FOLDER : Marble.FileItemState.NONE;
    }
}
