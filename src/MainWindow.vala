/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* Browsing one archive, like a folder in Files */
public class Archives.MainWindow : Gtk.ApplicationWindow {
    /* What Files' GTK 3 list and location bar look like, which GTK 4's widgets do not by themselves */
    private const string STYLE = """
        columnview.file-list > header > button {
            border-radius: 0;
            border-right: 1px solid alpha(currentColor, 0.15);
            border-bottom: 1px solid alpha(currentColor, 0.2);
            background-image: linear-gradient(to bottom, alpha(currentColor, 0), alpha(currentColor, 0.05));
            padding: 3px 9px;
            font-weight: 600;
        }

        columnview.file-list > header > button:last-child {
            border-right: none;
        }

        columnview.file-list > listview > row > cell {
            padding: 3px 3px;
        }

        columnview.file-list > listview > row:selected {
            background: alpha(currentColor, 0.14);
        }

        gridview.file-grid {
            padding: 12px;
        }

        gridview.file-grid > child {
            border-radius: 6px;
            padding: 6px;
        }

        gridview.file-grid > child:selected {
            background: alpha(currentColor, 0.14);
        }

        .location-bar button {
            background: none;
            border: none;
            box-shadow: none;
            min-height: 0;
            padding: 0 6px;
            margin: 0;
            font-weight: normal;
        }

        .location-bar button:hover {
            background: alpha(currentColor, 0.08);
        }
    """;

    private File? archive = null;
    /* Folder path → what is directly in it. "" is the top. */
    private HashTable<string, GenericArray<Item>> folders = new HashTable<string, GenericArray<Item>> (str_hash, str_equal);
    private string current = "";
    private string[] back_stack = {};
    private string[] forward_stack = {};
    /* The password of this archive, once it has been asked for */
    private string? password = null;
    private int busy = 0;

    private GLib.ListStore store = new GLib.ListStore (typeof (Item));
    private Gtk.CustomFilter filter;
    private Gtk.MultiSelection selection;
    private Gtk.ColumnView view;
    private Gtk.GridView grid;
    private Gtk.Stack views;
    private Settings settings = new Settings ("com.oculusdesktop.archives");
    private Gtk.Stack stack;
    private Gtk.Box path_bar;
    private Gtk.SearchBar search_bar;
    private Gtk.SearchEntry search_entry;
    private Gtk.ToggleButton search_button;
    private Gtk.Button extract_button;
    private Gtk.MenuButton add_button;
    private Gtk.PopoverMenu context_menu;
    private Gtk.Label empty_label;
    private Granite.OverlayBar status_bar;

    public MainWindow (Gtk.Application application) {
        Object (application: application, default_width: 800, default_height: 540, title: _("Archives"));
    }

    static construct {
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (STYLE);
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        );
    }

    construct {
        var back_button = header_button ("go-previous-symbolic", "win.back", { "<Alt>Left" }, _("Back"));
        var forward_button = header_button ("go-next-symbolic", "win.forward", { "<Alt>Right" }, _("Forward"));

        path_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { halign = Gtk.Align.START };
        var path_scroll = new Gtk.ScrolledWindow () {
            child = path_bar,
            vscrollbar_policy = Gtk.PolicyType.NEVER,
            hscrollbar_policy = Gtk.PolicyType.EXTERNAL,
            margin_start = 4,
            margin_end = 4
        };

        // A large natural width, so that the bar takes all the room the header has, as in Files
        var frame = new Gtk.Entry () { can_focus = false, can_target = false, max_width_chars = 1000 };
        var location_bar = new Gtk.Overlay () {
            child = frame,
            hexpand = true,
            valign = Gtk.Align.CENTER,
            margin_start = 6,
            margin_end = 6
        };
        location_bar.add_css_class ("location-bar");
        location_bar.add_overlay (path_scroll);

        var view_switcher = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            valign = Gtk.Align.CENTER,
            margin_start = 6,
            margin_end = 12
        };
        view_switcher.add_css_class ("linked");
        view_switcher.append (view_button ("view-grid-symbolic", "grid", "<Control>1", _("View as Grid")));
        view_switcher.append (view_button ("view-list-symbolic", "list", "<Control>2", _("View as List")));

        search_button = new Gtk.ToggleButton () {
            child = new Gtk.Image.from_icon_name ("edit-find") { icon_size = Gtk.IconSize.LARGE },
            tooltip_markup = Granite.markup_accel_tooltip ({ "<Control>f" }, _("Search")),
            valign = Gtk.Align.CENTER
        };

        var add_menu = new GLib.Menu ();
        add_menu.append (_("Add Files…"), "win.add-files");
        add_menu.append (_("Add Folder…"), "win.add-folder");
        add_button = new Gtk.MenuButton () {
            child = new Gtk.Image.from_icon_name ("list-add") { icon_size = Gtk.IconSize.LARGE },
            menu_model = add_menu,
            has_frame = false,
            tooltip_text = _("Add to archive"),
            valign = Gtk.Align.CENTER
        };

        extract_button = new Gtk.Button.with_label (_("Extract All")) {
            action_name = "win.extract",
            valign = Gtk.Align.CENTER
        };
        extract_button.add_css_class (Granite.CssClass.SUGGESTED);

        var header = new Gtk.HeaderBar ();
        header.pack_start (back_button);
        header.pack_start (forward_button);
        header.pack_start (view_switcher);
        header.title_widget = location_bar;
        header.pack_end (extract_button);
        header.pack_end (add_button);
        header.pack_end (search_button);
        titlebar = header;

        search_entry = new Gtk.SearchEntry () { placeholder_text = _("Search this archive"), width_chars = 32 };
        search_bar = new Gtk.SearchBar () { child = search_entry };
        search_bar.connect_entry (search_entry);
        search_button.bind_property ("active", search_bar, "search-mode-enabled",
                                     BindingFlags.BIDIRECTIONAL | BindingFlags.SYNC_CREATE);
        search_entry.search_changed.connect (show_folder);

        var welcome = new Granite.Placeholder (_("No Archive Open")) {
            description = _("Open an archive to look inside it, or make a new one.")
        };
        welcome.append_button (new ThemedIcon ("document-open"), _("Open Archive"),
                               _("Browse and extract an archive.")).clicked.connect (() => open_chooser.begin ());
        welcome.append_button (new ThemedIcon ("document-new"), _("New Archive"),
                               _("Compress files into a new archive.")).clicked.connect (() => new_archive.begin ());

        build_view ();
        empty_label = new Gtk.Label ("") { valign = Gtk.Align.CENTER, halign = Gtk.Align.CENTER, can_target = false };
        empty_label.add_css_class (Granite.CssClass.DIM);
        views = new Gtk.Stack ();
        views.add_named (new Gtk.ScrolledWindow () { child = grid, hscrollbar_policy = Gtk.PolicyType.NEVER }, "grid");
        views.add_named (new Gtk.ScrolledWindow () { child = view }, "list");
        views.vexpand = true;
        views.hexpand = true;
        var overlay = new Gtk.Overlay () { child = views };
        overlay.add_overlay (empty_label);
        status_bar = new Granite.OverlayBar (overlay) { visible = false };

        var list_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        list_box.append (search_bar);
        list_box.append (overlay);

        var spinner = new Gtk.Spinner () {
            spinning = true,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            width_request = 32,
            height_request = 32
        };

        stack = new Gtk.Stack () { vhomogeneous = false, hhomogeneous = false };
        stack.add_named (welcome, "welcome");
        stack.add_named (spinner, "loading");
        stack.add_named (list_box, "list");
        child = stack;

        add_actions ();
        add_action (settings.create_action ("view-mode"));
        settings.changed["view-mode"].connect (() => views.visible_child_name = settings.get_string ("view-mode"));
        views.visible_child_name = settings.get_string ("view-mode");
        add_drop_target ();
        update_actions ();

        close_request.connect (() => {
            if (busy > 0) {
                // The job's dialog stays, and the window goes when it is done
                visible = false;
                return true;
            }

            return false;
        });
    }

    private Gtk.Button header_button (string icon, string action, string[] accels, string label) {
        var button = new Gtk.Button () {
            child = new Gtk.Image.from_icon_name (icon) { icon_size = Gtk.IconSize.LARGE },
            action_name = action,
            tooltip_markup = Granite.markup_accel_tooltip (accels, label),
            valign = Gtk.Align.CENTER
        };
        return button;
    }

    private Gtk.ToggleButton view_button (string icon, string mode, string accel, string label) {
        return new Gtk.ToggleButton () {
            icon_name = icon,
            action_name = "win.view-mode",
            action_target = mode,
            tooltip_markup = Granite.markup_accel_tooltip ({ accel }, label)
        };
    }

    /* Dragging out and the context menu, the same for a row and a grid cell */
    private void add_item_controllers (Gtk.Widget widget, Gtk.ListItem cell) {
        var drag = new Gtk.DragSource () { actions = Gdk.DragAction.COPY };
        drag.prepare.connect (() => drag_content (cell.position));
        widget.add_controller (drag);

        var click = new Gtk.GestureClick () { button = Gdk.BUTTON_SECONDARY };
        click.pressed.connect ((n, x, y) => {
            if (!selection.is_selected (cell.position)) {
                selection.select_item (cell.position, true);
            }

            Graphene.Point point;
            widget.compute_point (stack, { (float) x, (float) y }, out point);
            context_menu.pointing_to = { (int) point.x, (int) point.y, 1, 1 };
            context_menu.popup ();
        });
        widget.add_controller (click);
    }

    private void build_grid () {
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect ((object) => {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { width_request = 96 };
            box.append (new Gtk.Image () { pixel_size = 64 });
            box.append (new Gtk.Label ("") {
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                lines = 2,
                ellipsize = Pango.EllipsizeMode.END,
                justify = Gtk.Justification.CENTER,
                width_chars = 12,
                max_width_chars = 12,
                valign = Gtk.Align.START
            });
            var cell = (Gtk.ListItem) object;
            cell.child = box;
            add_item_controllers (box, cell);
        });
        factory.bind.connect ((object) => {
            var cell = (Gtk.ListItem) object;
            var item = (Item) cell.item;
            var box = (Gtk.Box) cell.child;
            ((Gtk.Image) box.get_first_child ()).gicon = icon_for (item);
            var label = (Gtk.Label) box.get_last_child ();
            label.label = search_entry.text == "" ? item.name : item.path;
            label.tooltip_text = item.path;
        });

        grid = new Gtk.GridView (selection, factory) {
            max_columns = 64,
            enable_rubberband = true
        };
        grid.add_css_class ("file-grid");
        grid.activate.connect ((position) => activate_item ((Item) selection.get_item (position)));
    }

    private delegate string CellText (Item item);

    private Gtk.ColumnViewColumn text_column (string title, int width, float xalign, owned CellText text, owned CompareDataFunc<Item> compare) {
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect ((object) => {
            var label = new Gtk.Label ("") {
                xalign = xalign,
                ellipsize = Pango.EllipsizeMode.END,
                margin_start = 6,
                margin_end = 6
            };
            ((Gtk.ListItem) object).child = label;
        });
        factory.bind.connect ((object) => {
            var cell = (Gtk.ListItem) object;
            ((Gtk.Label) cell.child).label = text ((Item) cell.item);
        });

        return new Gtk.ColumnViewColumn (title, factory) {
            fixed_width = width,
            sorter = new Gtk.CustomSorter ((a, b) => compare ((Item) a, (Item) b)),
            resizable = true
        };
    }

    private void build_view () {
        var name_factory = new Gtk.SignalListItemFactory ();
        name_factory.setup.connect ((object) => {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) { margin_start = 12, margin_end = 6 };
            box.append (new Gtk.Image () { pixel_size = 32 });
            box.append (new Gtk.Label ("") { xalign = 0, ellipsize = Pango.EllipsizeMode.MIDDLE, hexpand = true });
            var cell = (Gtk.ListItem) object;
            cell.child = box;
            add_item_controllers (box, cell);
        });
        name_factory.bind.connect ((object) => {
            var cell = (Gtk.ListItem) object;
            var item = (Item) cell.item;
            var box = (Gtk.Box) cell.child;
            ((Gtk.Image) box.get_first_child ()).gicon = icon_for (item);
            var label = (Gtk.Label) box.get_last_child ();
            // While searching, show where each match is
            label.label = search_entry.text == "" ? item.name : item.path;
            label.tooltip_text = item.path;
        });

        var name_column = new Gtk.ColumnViewColumn (_("Name"), name_factory) {
            expand = true,
            resizable = true,
            sorter = new Gtk.CustomSorter ((a, b) => compare_names ((Item) a, (Item) b))
        };

        view = new Gtk.ColumnView (null);
        view.add_css_class ("file-list");
        view.append_column (name_column);
        view.append_column (text_column (_("Size"), 90, 1, (item) => size_text (item), (a, b) => {
            return a.size < b.size ? -1 : a.size > b.size ? 1 : compare_names (a, b);
        }));
        view.append_column (text_column (_("Type"), 170, 0, (item) => type_text (item), (a, b) => {
            return type_text (a).collate (type_text (b));
        }));
        view.append_column (text_column (_("Modified"), 130, 0, (item) => {
            return item.modified > 0 ? date_text (new DateTime.from_unix_local (item.modified)) : "";
        }, (a, b) => a.modified < b.modified ? -1 : a.modified > b.modified ? 1 : 0));

        // Folders first whatever the column, as in Files
        var sorter = new Gtk.MultiSorter ();
        sorter.append (new Gtk.CustomSorter ((a, b) => (int) ((Item) b).is_folder - (int) ((Item) a).is_folder));
        sorter.append (view.sorter);
        filter = new Gtk.CustomFilter ((object) => {
            var query = search_entry.text.casefold ();
            return query == "" || ((Item) object).name.casefold ().contains (query);
        });
        var filtered = new Gtk.FilterListModel (store, filter);
        selection = new Gtk.MultiSelection (new Gtk.SortListModel (filtered, sorter));
        view.model = selection;
        view.enable_rubberband = true;
        view.sort_by_column (name_column, Gtk.SortType.ASCENDING);
        view.activate.connect ((position) => activate_item ((Item) selection.get_item (position)));
        selection.selection_changed.connect (update_actions);
        build_grid ();

        var menu = new GLib.Menu ();
        menu.append (_("Open"), "win.open-item");
        menu.append (_("Extract…"), "win.extract");
        context_menu = new Gtk.PopoverMenu.from_model (menu) { has_arrow = false, halign = Gtk.Align.START };
        ((Gtk.Widget) this).realize.connect (() => {
            if (context_menu.get_parent () == null) {
                context_menu.set_parent (stack);
            }
        });
    }

    /* As Files words it */
    private static string date_text (DateTime when) {
        var now = new DateTime.now_local ();
        var time = when.format (Granite.DateTime.get_default_time_format ());
        int year, month, day;
        when.get_ymd (out year, out month, out day);

        int y, m, d;
        now.get_ymd (out y, out m, out d);
        if (year == y && month == m && day == d) {
            return _("Today at %s").printf (time);
        }

        now.add_days (-1).get_ymd (out y, out m, out d);
        if (year == y && month == m && day == d) {
            return _("Yesterday at %s").printf (time);
        }

        return when.format (Granite.DateTime.get_default_date_format (false, true, true));
    }

    private static int compare_names (Item a, Item b) {
        return a.name.collate_key_for_filename ().ascii_casecmp (b.name.collate_key_for_filename ());
    }

    private static string content_type (Item item) {
        return item.is_folder ? "inode/directory" : ContentType.guess (item.name, null, null);
    }

    private static Icon icon_for (Item item) {
        return ContentType.get_icon (content_type (item));
    }

    private static string type_text (Item item) {
        return ContentType.get_description (content_type (item));
    }

    private string size_text (Item item) {
        if (!item.is_folder) {
            return format_size (item.size);
        }

        var children = folders[item.path];
        var count = children != null ? children.length : 0;
        return ngettext ("%d item", "%d items", count).printf (count);
    }

    private void add_actions () {
        add_simple ("open", () => open_chooser.begin ());
        add_simple ("new", () => new_archive.begin ());
        add_simple ("search", () => search_button.active = !search_button.active);
        add_simple ("back", () => {
            forward_stack += current;
            current = back_stack[back_stack.length - 1];
            back_stack.resize (back_stack.length - 1);
            show_folder ();
        });
        add_simple ("forward", () => {
            back_stack += current;
            current = forward_stack[forward_stack.length - 1];
            forward_stack.resize (forward_stack.length - 1);
            show_folder ();
        });
        add_simple ("up", () => go_to (parent_of (current)));
        add_simple ("extract", () => extract.begin ());
        add_simple ("open-item", () => {
            var selected = selected_items ();
            if (selected.length == 1) {
                activate_item (selected[0]);
            }
        });
        add_simple ("add-files", () => add_chooser.begin (false));
        add_simple ("add-folder", () => add_chooser.begin (true));
    }

    private delegate void Activated ();

    private void add_simple (string name, owned Activated activated) {
        var action = new SimpleAction (name, null);
        action.activate.connect (() => activated ());
        add_action (action);
    }

    private void set_enabled (string name, bool enabled) {
        ((SimpleAction) lookup_action (name)).set_enabled (enabled);
    }

    private void update_actions () {
        var loaded = archive != null && stack.visible_child_name == "list";
        var writable = loaded && WriteFormat.for_adding (archive.get_basename ()) != null;
        var selected = loaded ? selected_items ().length : 0;

        set_enabled ("back", back_stack.length > 0);
        set_enabled ("forward", forward_stack.length > 0);
        set_enabled ("up", loaded && current != "");
        set_enabled ("search", loaded);
        set_enabled ("extract", loaded);
        set_enabled ("open-item", selected == 1);
        set_enabled ("add-files", writable);
        set_enabled ("add-folder", writable);

        extract_button.label = selected > 0 ? _("Extract") : _("Extract All");
        status_bar.visible = selected > 0;
        if (selected == 1) {
            var item = selected_items ()[0];
            status_bar.label = "%s - %s (%s)".printf (item.name, type_text (item), size_text (item));
        } else if (selected > 1) {
            status_bar.label = ngettext ("%d item selected", "%d items selected", selected).printf (selected);
        }
        add_button.sensitive = writable;
        add_button.tooltip_text = loaded && !writable
            ? _("Files cannot be added to this kind of archive") : _("Add to archive");
        search_button.sensitive = loaded;
    }

    public void open_archive (File file) {
        archive = file;
        password = null;
        current = "";
        back_stack = {};
        forward_stack = {};
        title = file.get_basename ();
        present ();
        load.begin ();
    }

    private async void load () {
        stack.visible_child_name = "loading";
        update_actions ();

        var file = archive;
        var operation = new Operation () { password = password };
        GenericArray<Item>? items = null;
        Error? failure = null;
        SourceFunc resume = load.callback;
        var thread = new Thread<void> ("list", () => {
            try {
                items = new ArchiveFile (file).list (operation);
            } catch (Error e) {
                failure = e;
            }

            Idle.add ((owned) resume);
        });
        yield;
        thread.join ();

        if (file != archive) {
            return;
        }

        if (failure is ArchiveError.PASSWORD) {
            // The names themselves are encrypted: the job dialog asks and retries
            var runner = new JobRunner (application, this);
            var ok = yield runner.run (_("Opening “%s”").printf (file.get_basename ()), (op) => {
                items = new ArchiveFile (file).list (op);
                password = op.password;
            }, password);
            if (!ok) {
                items = null;
            }
        }

        if (items == null) {
            archive = null;
            title = _("Archives");
            stack.visible_child_name = "welcome";
            update_actions ();
            show_folder ();
            if (failure != null && !(failure is ArchiveError.PASSWORD)) {
                var dialog = new Granite.MessageDialog (
                    _("Could not open “%s”").printf (file.get_basename ()), failure.message,
                    new ThemedIcon ("dialog-error")
                ) {
                    transient_for = this,
                    modal = true
                };
                dialog.response.connect (() => dialog.destroy ());
                dialog.present ();
            }

            return;
        }

        build_tree (items);
        stack.visible_child_name = "list";
        show_folder ();
    }

    private static string parent_of (string path) {
        var slash = path.last_index_of_char ('/');
        return slash < 0 ? "" : path.substring (0, slash);
    }

    /* Archives need not list their folders, so they are made from the paths */
    private void build_tree (GenericArray<Item> items) {
        folders.remove_all ();
        folders[""] = new GenericArray<Item> ();
        var seen = new HashTable<string, Item> (str_hash, str_equal);

        for (int i = 0; i < items.length; i++) {
            var item = items[i];
            var existing = seen[item.path];
            if (existing != null) {
                existing.modified = item.modified;
                continue;
            }

            add_to_tree (seen, item);
        }
    }

    private void add_to_tree (HashTable<string, Item> seen, Item item) {
        seen[item.path] = item;
        if (item.is_folder && folders[item.path] == null) {
            folders[item.path] = new GenericArray<Item> ();
        }

        var parent = parent_of (item.path);
        if (parent != "" && seen[parent] == null) {
            add_to_tree (seen, new Item () { path = parent, is_folder = true });
        }

        if (folders[parent] == null) {
            folders[parent] = new GenericArray<Item> ();
        }

        folders[parent].add (item);
    }

    private void show_folder () {
        var items = new GenericArray<Object> ();
        if (archive != null) {
            while (current != "" && folders[current] == null) {
                current = parent_of (current);
            }

            if (search_entry.text != "") {
                // Search covers the whole archive
                folders.foreach ((path, children) => {
                    for (int i = 0; i < children.length; i++) {
                        items.add (children[i]);
                    }
                });
            } else if (folders[current] != null) {
                var children = folders[current];
                for (int i = 0; i < children.length; i++) {
                    items.add (children[i]);
                }
            }
        }

        Object[] additions = {};
        for (int i = 0; i < items.length; i++) {
            additions += items[i];
        }

        store.splice (0, store.get_n_items (), additions);
        filter.changed (Gtk.FilterChange.DIFFERENT);
        selection.unselect_all ();

        empty_label.label = selection.get_n_items () > 0 ? ""
            : search_entry.text != "" ? _("No matching items") : _("This folder is empty");
        build_path_bar ();
        update_actions ();
    }

    private void build_path_bar () {
        Gtk.Widget? child;
        while ((child = path_bar.get_first_child ()) != null) {
            path_bar.remove (child);
        }

        if (archive == null) {
            return;
        }

        add_crumb (archive.get_basename (), "", "package-x-generic");
        var path = "";
        foreach (unowned var part in current.split ("/")) {
            if (part == "") {
                continue;
            }

            path = path == "" ? part : path + "/" + part;
            add_crumb (part, path, null);
        }
    }

    private void add_crumb (string label, string path, string? icon) {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        if (icon != null) {
            box.append (new Gtk.Image.from_icon_name (icon));
        }

        box.append (new Gtk.Label (label) { ellipsize = Pango.EllipsizeMode.MIDDLE, max_width_chars = 20 });
        var button = new Gtk.Button () { child = box, valign = Gtk.Align.CENTER };
        button.clicked.connect (() => go_to (path));
        path_bar.append (button);
        path_bar.append (chevron ());
    }

    private static Gtk.Widget chevron () {
        var area = new Gtk.DrawingArea () { content_width = 12 };
        area.set_draw_func ((widget, cr, width, height) => {
            var color = widget.get_color ();
            cr.set_source_rgba (color.red, color.green, color.blue, 0.3);
            cr.set_line_width (1);
            cr.move_to (2, 0);
            cr.line_to (width - 2, height / 2.0);
            cr.line_to (2, height);
            cr.stroke ();
        });
        return area;
    }

    private void go_to (string path) {
        search_button.active = false;
        search_entry.text = "";
        if (path != current) {
            back_stack += current;
            forward_stack = {};
            current = path;
        }

        show_folder ();
    }

    private Item[] selected_items () {
        Item[] items = {};
        for (uint i = 0; i < selection.get_n_items (); i++) {
            if (selection.is_selected (i)) {
                items += (Item) selection.get_item (i);
            }
        }

        return items;
    }

    private void activate_item (Item item) {
        if (item.is_folder) {
            go_to (item.path);
        } else {
            open_item.begin (item);
        }
    }

    private File temporary_folder () throws Error {
        var cache = File.new_for_path (Path.build_filename (Environment.get_user_cache_dir (), "open"));
        var folder = cache.get_child (Uuid.string_random ().substring (0, 8));
        folder.make_directory_with_parents ();
        return folder;
    }

    /* Opens a copy: changes to it do not go back into the archive */
    private async void open_item (Item item) {
        try {
            var folder = temporary_folder ();
            busy++;
            var ok = yield new JobRunner (application, this).extract (archive, folder, { item.path }, password);
            finished ();
            if (ok) {
                var file = folder.get_child (item.name);
                FileUtils.chmod (file.get_path (), 0400);
                var launcher = new Gtk.FileLauncher (file);
                yield launcher.launch (this, null);
            }
        } catch (Error e) {
            warning (e.message);
        }
    }

    private async void extract () {
        string[]? paths = null;
        var selected = selected_items ();
        if (selected.length > 0) {
            paths = {};
            foreach (var item in selected) {
                paths += item.path;
            }
        }

        var folder = yield JobRunner.choose_folder (this, archive);
        if (folder != null) {
            busy++;
            yield new JobRunner (application, this).extract (archive, folder, paths, password);
            finished ();
        }
    }

    private void finished () {
        busy--;
        if (busy == 0 && !visible) {
            destroy ();
        }
    }

    private async void open_chooser () {
        var filter = new Gtk.FileFilter () { name = _("Archives") };
        foreach (unowned var type in MimeTypes.ALL) {
            filter.add_mime_type (type);
        }

        var filters = new GLib.ListStore (typeof (Gtk.FileFilter));
        filters.append (filter);
        var chooser = new Gtk.FileDialog () { title = _("Open Archive"), filters = filters };

        try {
            open_archive (yield chooser.open (this, null));
        } catch (Error e) {
            debug (e.message);
        }
    }

    private async File[] choose (bool folder, string title) {
        var chooser = new Gtk.FileDialog () { title = title, accept_label = _("Add") };
        File[] files = {};

        try {
            var chosen = folder
                ? yield chooser.select_multiple_folders (this, null)
                : yield chooser.open_multiple (this, null);
            for (uint i = 0; i < chosen.get_n_items (); i++) {
                files += (File) chosen.get_item (i);
            }
        } catch (Error e) {
            debug (e.message);
        }

        return files;
    }

    private async void new_archive () {
        var files = yield choose (false, _("Choose Files to Compress"));
        if (files.length == 0) {
            return;
        }

        busy++;
        var created = yield new JobRunner (application, this).compress (files, null);
        finished ();
        if (created != null) {
            open_archive (created);
        }
    }

    private async void add_chooser (bool folder) {
        var files = yield choose (folder, folder ? _("Add Folders") : _("Add Files"));
        if (files.length > 0) {
            yield add_files (files);
        }
    }

    private async void add_files (owned File[] files) {
        var target = archive;
        var into = current;
        busy++;
        var ok = yield new JobRunner (application, this).run (
            _("Adding to “%s”").printf (target.get_basename ()),
            (operation) => {
                new Writer ().add (target, files, into, operation);
                password = operation.password ?? password;
            }, password
        );
        finished ();

        if (ok && archive == target) {
            yield load ();
        }
    }

    private void add_drop_target () {
        var drop = new Gtk.DropTarget (typeof (Gdk.FileList), Gdk.DragAction.COPY);
        drop.accept.connect (() => true);
        drop.drop.connect ((value) => {
            File[] files = {};
            foreach (unowned var file in ((Gdk.FileList) value.get_boxed ()).get_files ()) {
                files += file;
            }

            if (files.length == 0 || dragging) {
                return false;
            }

            if (archive == null) {
                open_archive (files[0]);
            } else if (WriteFormat.for_adding (archive.get_basename ()) != null) {
                add_files.begin (files);
            } else {
                return false;
            }

            return true;
        });
        ((Gtk.Widget) this).add_controller (drop);
    }

    private bool dragging = false;

    /* Dragging out has to hand over files at once, so the selection is extracted before the drag starts */
    private Gdk.ContentProvider? drag_content (uint position) {
        if (!selection.is_selected (position)) {
            selection.select_item (position, true);
        }

        try {
            var folder = temporary_folder ();
            string[] paths = {};
            foreach (var item in selected_items ()) {
                paths += item.path;
            }

            var operation = new Operation () { password = password };
            new ArchiveFile (archive).extract (folder, paths, operation);

            var files = new SList<File> ();
            foreach (var item in selected_items ()) {
                files.append (folder.get_child (item.name));
            }

            dragging = true;
            Timeout.add_seconds (1, () => {
                dragging = false;
                return Source.REMOVE;
            });
            var value = Value (typeof (Gdk.FileList));
            value.set_boxed (new Gdk.FileList.from_list (files));
            return new Gdk.ContentProvider.for_value (value);
        } catch (Error e) {
            debug ("Cannot drag: %s", e.message);
            return null;
        }
    }
}
