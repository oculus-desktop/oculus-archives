/*
 * Copyright 2026 Oculus Desktop
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

namespace Archives {
    public errordomain ArchiveError {
        /* None was given, or the one given is wrong */
        PASSWORD,
        /* No backend can do this with this file */
        UNSUPPORTED,
        FAILED
    }

    public class Item : Object {
        /* Inside the archive, "/" separated, without a leading or trailing "/" */
        public string path { get; set; default = ""; }
        public int64 size { get; set; default = 0; }
        public int64 modified { get; set; default = 0; }
        public bool is_folder { get; set; default = false; }
        public bool encrypted { get; set; default = false; }

        public string name {
            owned get { return Path.get_basename (path); }
        }
    }

    public enum Conflict {
        REPLACE,
        SKIP,
        KEEP_BOTH
    }

    /* Called from the worker thread */
    public delegate void ProgressFunc (double fraction, string current);
    public delegate Conflict ConflictFunc (string name) throws Error;

    public class Operation : Object {
        public Cancellable cancellable { get; default = new Cancellable (); }
        public string? password { get; set; default = null; }
        /* Entries left out because they would have written outside the destination */
        public int unsafe_entries { get; set; default = 0; }

        private ProgressFunc? progress = null;
        private ConflictFunc? conflict = null;
        private int64 last_report = 0;

        public void set_progress_func (owned ProgressFunc func) {
            progress = (owned) func;
        }

        public void set_conflict_func (owned ConflictFunc func) {
            conflict = (owned) func;
        }

        /* @fraction is below zero when the total is not known */
        public void report (double fraction, string current) {
            var now = get_monotonic_time ();
            if (progress != null && (now - last_report > 50000 || fraction >= 1.0)) {
                last_report = now;
                progress (fraction, current);
            }
        }

        public Conflict resolve (string name) throws Error {
            return conflict != null ? conflict (name) : Conflict.KEEP_BOTH;
        }

        public void check_cancelled () throws IOError {
            cancellable.set_error_if_cancelled ();
        }
    }

    public interface Backend : Object {
        public abstract GenericArray<Item> list (File archive, Operation operation) throws Error;
        /* Everything, into the empty folder @staging. Nothing may be written outside it. */
        public abstract void extract (File archive, File staging, Operation operation) throws Error;
    }
}
