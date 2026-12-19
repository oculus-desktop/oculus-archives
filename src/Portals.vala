/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

/* The sandbox sees files it was given under the document portal; these look behind that */
namespace Archives.Portals {
    /* The folder that really holds @file, for a chooser to start in. The app cannot read it. */
    public File? host_folder (File file) {
        try {
            var info = file.query_info ("xattr::document-portal.host-path", FileQueryInfoFlags.NONE);
            var path = info.get_attribute_string ("xattr::document-portal.host-path");
            if (path != null) {
                return File.new_for_path (path).get_parent ();
            }
        } catch (Error e) {
            debug (e.message);
        }

        return file.get_parent ();
    }

    /*
     * Asks Contractor, which started this job, to take back what a file chooser gave for it once the job ends. An app
     * cannot do that itself.
     */
    public void release (File file) {
        var id = Paths.document_id (file.get_path () ?? "");
        if (id != null) {
            stdout.printf ("X-Oculus-Release=%s\n", id);
            stdout.flush ();
        }
    }
}
